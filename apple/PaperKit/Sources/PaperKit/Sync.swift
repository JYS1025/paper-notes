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
  /// 서버가 요약과 대화, iPad의 부탁을 주고받을 수 있는지. schema.sql을 새로 실행해야 켜진다.
  public private(set) var opened = false
  /// iPad의 부탁에 답하는 중이면 창이 가려져 있어도 서버를 살핀다
  @ObservationIgnored public var listens = false
  /// 요약, 대화, 부탁이 왔을 때
  @ObservationIgnored public var heard: ([(kind: Kind, id: String)]) -> Void = { _ in }
  /// 마지막으로 부탁을 받은 때. 그 뒤 얼마 동안은 더 자주 살핀다.
  @ObservationIgnored private var lately = Date.distantPast
  @ObservationIgnored private var checked = Date.distantPast
  @ObservationIgnored private var awake: (any NSObjectProtocol)?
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
    last = store.lastSync(); opened = store.isOpened()
    if let s = vault.load() { server = Server(session: s, vault: vault); phase = .on; email = s.email }
  }

  public func start() {
    guard loops.isEmpty else { return }
    let region = DatabaseRegionObservation(tracking: Table("record"), Table("kept")).values(in: store.db)
    loops.append(Task { [weak self] in do { for try await _ in region { self?.later() } } catch {} })
    loops.append(Task { [weak self] in while !Task.isCancelled { self?.stayAwake(); try? await Task.sleep(for: .seconds(self?.pace ?? 8)); if let s = self, s.isActive || s.listens { await s.round(force: true) } } })
    monitor.pathUpdateHandler = { [weak self] p in let ok = p.status == .satisfied; Task { @MainActor in if ok { await self?.round(force: true) } else { self?.offline = true } } }
    monitor.start(queue: .global(qos: .utility))
    Task { await round(force: true) }
  }
  private var pace: Double { listens && opened ? Date().timeIntervalSince(lately) < 300 ? 2.5 : 6 : 8 }
  /// 창이 가려져 있으면 macOS가 앱을 재운다. iPad의 부탁을 기다리는 동안은 깨어 있는다. Mac이 잠드는 것은 막지 않는다.
  private func stayAwake() {
    let on = listens && opened && phase == .on
    if on, awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "iPad의 부탁 기다리기") } else if !on, let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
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
    var last = try store.cursor(for: user), rows: [Row] = []; opened = store.isOpened()
    if !opened, Date().timeIntervalSince(checked) > 60 { checked = .now; if try await server.kinds().contains("ask") { try store.open(); opened = true; last = 0 } }
    while true { let p = try await server.pull(since: last); rows += p.rows; last = p.last; if p.rows.count < 500 { break } }
    let (all, rev) = (rows, last)
    try await Task.detached { try store.receive(all, cursor: (user, rev)) }.value; notify(all)
    for _ in 0..<200 {
      let changes = try await Task.detached { try store.collect() }.value
      pending = changes.filter { $0.kind != .anno }.count
      if changes.isEmpty { return }
      var batch: [Change] = [], size = 0
      for c in changes { size += c.json.data.count; if !batch.isEmpty && (batch.count >= 200 || size > 900_000) { break }; batch.append(c) }
      if let t = batch.first(where: { $0.forget != nil })?.forget { try store.remember(forgets: t) }
      let sent = batch, back = try await server.push(sent)
      try await Task.detached { try store.receive(back, sent: Dictionary(uniqueKeysWithValues: sent.map { ("\($0.kind.rawValue):\($0.id)", $0) })); try store.release(sent.filter { $0.forget != nil }) }.value; notify(back)
    }
  }
  private func notify(_ rows: [Row]) {
    let new = rows.filter { Kind.extra.contains($0.kind) }.map { (kind: $0.kind, id: $0.id) }; if new.isEmpty { return }
    if new.contains(where: { $0.kind == .ask }) { lately = .now }; heard(new)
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
  func values(in db: any DatabaseWriter) -> AsyncThrowingStream<Void, Error> {
    AsyncThrowingStream { c in
      let k = start(in: db) { c.finish(throwing: $0) } onChange: { _ in c.yield() }
      c.onTermination = { _ in k.cancel() }
    }
  }
}
