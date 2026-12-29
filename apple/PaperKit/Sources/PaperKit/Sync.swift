import Foundation
import GRDB
import Network
import Observation

/// 언제 무엇을 주고받을지 정한다. 한 번에 하나만 돈다.
@MainActor @Observable public final class Sync {
  public enum Phase: Sendable { case out, on }
  public private(set) var phase = Phase.out
  public private(set) var email = ""
  public private(set) var busy = false
  public private(set) var offline = false
  public private(set) var error = ""
  /// 아직 보내지 못한 변경의 수
  public private(set) var pending = 0
  public private(set) var last: Date?
  /// 받지 못한 PDF가 도착할 때마다 바뀐다
  public private(set) var arrived = 0
  public let store: Store
  private let vault: Vault
  @ObservationIgnored private var server: Server?
  @ObservationIgnored private var running: Task<Void, Never>?
  @ObservationIgnored private var again = false
  @ObservationIgnored private var soon: Task<Void, Never>?
  @ObservationIgnored private var loops: [Task<Void, Never>] = []
  @ObservationIgnored private var wanted: [String] = []
  private let monitor = NWPathMonitor()
  @ObservationIgnored public var isActive = true { didSet { if isActive != oldValue { Task { await round(force: isActive) } } } }

  public init(store: Store, vault: Vault) {
    (self.store, self.vault) = (store, vault)
    last = store.lastSync()
    if let s = vault.load() { server = Server(session: s, vault: vault); phase = .on; email = s.email }
  }

  public func start() {
    guard loops.isEmpty else { return }
    let region = DatabaseRegionObservation(tracking: Table("record"), Table("kept")).values(in: store.db)
    loops.append(Task { [weak self] in do { for try await _ in region { self?.later() } } catch {} })
    loops.append(Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .seconds(8)); if self?.isActive == true { await self?.round(force: true) } } })
    monitor.pathUpdateHandler = { [weak self] p in let ok = p.status == .satisfied; Task { @MainActor in if ok { await self?.round(force: true) } else { self?.offline = true } } }
    monitor.start(queue: .global(qos: .utility))
    Task { await round(force: true) }
  }
  private func later() { soon?.cancel(); soon = Task { [weak self] in try? await Task.sleep(for: .seconds(1.2)); if !Task.isCancelled { await self?.round() } } }

  public func signIn(url: String, key: String, email: String, password: String) async -> String? {
    do {
      let s = try await Server.signIn(url: url, key: key, email: email, password: password, vault: vault)
      server = s; phase = .on; self.email = await s.session.email; error = ""; offline = false
      await round(force: true)
      return nil
    } catch let e as ServerError { return e.text } catch { return ServerError.other(error.localizedDescription).text }
  }
  /// 로그아웃해도 이 기기의 자료는 남는다.
  public func signOut() async { let s = server; server = nil; phase = .out; email = ""; error = ""; await s?.signOut() }

  /// 지금 열려는 PDF를 먼저 받는다.
  public func want(_ file: PaperFile) { if !wanted.contains(file.id) { wanted.append(file.id) }; Task { await round(force: true) } }

  /// force가 아니면 보낼 것이 있을 때만 서버에 묻는다.
  public func round(force: Bool = false) async {
    if let running { again = again || force; return await running.value }
    let t = Task { await once(force) }
    running = t; await t.value; running = nil
    if again { again = false; await round(force: true) }
  }
  private func once(_ force: Bool) async {
    let store = store
    pending = await Task.detached { (try? store.collect().filter { $0.kind != .anno }.count) ?? 0 }.value
    guard let server, force || pending > 0 else { return }
    busy = true; defer { busy = false }
    do {
      try await exchange(server); try await files(server)
      offline = false; error = ""; last = Date()
    } catch let e as ServerError {
      offline = e == .offline
      if e == .signedOut { self.server = nil; phase = .out; vault.save(nil) }
      error = e == .offline ? "" : e.text
    } catch is CancellationError {} catch { self.error = ServerError.other(error.localizedDescription).text }
  }

  private func exchange(_ server: Server) async throws {
    let store = store, user = await server.session.user
    var last = try store.cursor(for: user), rows: [Row] = []
    while true { let p = try await server.pull(since: last); rows += p.rows; last = p.last; if p.rows.count < 500 { break } }
    let (all, rev) = (rows, last)
    try await Task.detached { try store.receive(all, cursor: (user, rev)) }.value
    for _ in 0..<200 {
      let changes = try await Task.detached { try store.collect() }.value
      pending = changes.filter { $0.kind != .anno }.count
      if changes.isEmpty { return }
      var batch: [Change] = [], size = 0
      for c in changes { size += c.json.data.count; if !batch.isEmpty && (batch.count >= 200 || size > 900_000) { break }; batch.append(c) }
      if let t = batch.first(where: { $0.forget != nil })?.forget { try store.remember(forgets: t) }
      let sent = batch, back = try await server.push(sent)
      try await Task.detached { try store.receive(back, sent: Dictionary(uniqueKeysWithValues: sent.map { ("\($0.kind.rawValue):\($0.id)", $0) })); try store.release(sent.filter { $0.forget != nil }) }.value
    }
  }

  /// PDF를 올리고, 최근 논문부터 없는 것을 받는다.
  private func files(_ server: Server) async throws {
    let doomed = try store.marked("rm:")
    if !doomed.isEmpty { try await server.remove(doomed); try store.unmark(doomed.map { "rm:\($0)" }) }
    let lib = try store.library(), papers = lib.papers.filter { !$0.keptHere }.sorted { max($0.openedAt, $0.createdAt) > max($1.openedAt, $1.createdAt) }, order = Dictionary(uniqueKeysWithValues: papers.enumerated().map { ($1.id, $0) }), done = Set(try store.marked("up:"))
    let mine = lib.files.filter { order[$0.paperId] != nil }
    for f in mine where store.has(f) && !done.contains(f.sha256) {
      let size = (try? FileManager.default.attributesOfItem(atPath: store.url(of: f).path)[.size] as? Int) ?? 0
      if size > 50 << 20 { error = "‘\(f.name)’은 50MB가 넘어 다른 기기로 보내지 못했습니다."; try store.mark("up:\(f.sha256)"); continue }
      try await server.upload(f.sha256, store.url(of: f)); try store.mark("up:\(f.sha256)")
    }
    let missing = mine.filter { !store.has($0) }.sorted { (wanted.contains($0.id) ? -1 : order[$0.paperId]!) < (wanted.contains($1.id) ? -1 : order[$1.paperId]!) }
    for f in missing {
      guard let d = try await server.download(f.sha256) else { continue }
      guard sha256(d) == f.sha256 else { continue }
      try d.write(to: store.url(of: f), options: .atomic); try store.mark("up:\(f.sha256)")
      wanted.removeAll { $0 == f.id }; arrived += 1
    }
  }
}

extension Store {
  func marked(_ prefix: String) throws -> [String] { try db.read { try String.fetchAll($0, sql: "select substr(key, ?) from meta where key like ?", arguments: [prefix.count + 1, prefix + "%"]) } }
  func mark(_ key: String) throws { try db.write { try Self.setMeta($0, key, true) } }
  func unmark(_ keys: [String]) throws { try db.write { db in for k in keys { try Self.setMeta(db, k, nil) } } }
  /// 서버에 없던 것을 지우라고 하면 돌아오는 것이 없으므로 여기서 매듭짓는다.
  func release(_ forgotten: [Change]) throws { try db.write { db in for c in forgotten { try db.execute(sql: "update record set base = null where kind = ? and id = ?", arguments: [c.kind.rawValue, c.id]) } } }
}
extension DatabaseRegionObservation {
  func values(in db: DatabaseQueue) -> AsyncThrowingStream<Void, Error> {
    AsyncThrowingStream { c in
      let k = start(in: db) { c.finish(throwing: $0) } onChange: { _ in c.yield() }
      c.onTermination = { _ in k.cancel() }
    }
  }
}
