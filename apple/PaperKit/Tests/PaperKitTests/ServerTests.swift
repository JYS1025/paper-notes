import Foundation
import Testing
@testable import PaperKit

/// 시험용 Supabase(tests/server/supabase.ts)가 켜져 있을 때만 돈다: PAPER_SERVER=http://localhost:54321 swift test
private let address = ProcessInfo.processInfo.environment["PAPER_SERVER"] ?? ""

@Suite(.enabled(if: !address.isEmpty), .serialized) @MainActor struct ServerTests {
  private func device() async throws -> (Store, Sync, MemoryVault) {
    let s = try Store(folder: .temporaryDirectory.appending(path: UUID().uuidString)), v = MemoryVault(), y = Sync(store: s, vault: v)
    #expect(await y.signIn(url: address + "/", key: " k ", email: "me@example.test", password: "test-password-1") == nil)
    return (s, y, v)
  }
  @Test func badInputExplainsItself() async throws {
    let y = Sync(store: try Store(folder: .temporaryDirectory.appending(path: UUID().uuidString)), vault: MemoryVault())
    #expect(await y.signIn(url: address, key: "k", email: "me@example.test", password: "x") == ServerError.credentials.text)
    #expect(await y.signIn(url: "supabase", key: "k", email: "a", password: "x") == ServerError.address.text)
    #expect(await y.signIn(url: "http://example.com", key: "k", email: "a", password: "x") == ServerError.address.text)
    #expect(await y.signIn(url: "http://localhost:1", key: "k", email: "a", password: "x") == ServerError.offline.text)
    #expect(y.phase == .out)
  }
  @Test func summariesWaitForTheNewSchema() async throws {
    func old(_ on: Bool) async throws { _ = try await URLSession.shared.data(from: URL(string: address + "/test/old?v=\(on ? 1 : 0)")!) }
    try await old(true); let (a, sa, _) = try await device(), p = UUID().uuidString.lowercased(), t = now()
    try await a.db.write { try Store.put($0, .paper, p, ["title": "요약 있는 논문", "folderIds": [], "lang": "en", "createdAt": .number(t), "updatedAt": .number(t)]) }
    try a.setTalk(Talk(turns: [Turn(who: .me, text: "물음")], lang: .en), of: p)
    // 예전 서버에서도 다른 기록은 그대로 맞춘다
    await sa.round(force: true); #expect(!sa.opened && sa.error.isEmpty && sa.pending == 0)
    try await old(false); let (b, sb, _) = try await device(), (c, sc, _) = try await device(); #expect(sb.opened && sc.opened)
    try a.open(); await sa.round(force: true); #expect(sa.opened && sa.error.isEmpty)
    var heard: [String] = []; sb.heard = { heard += $0.map { "\($0.kind.rawValue):\($0.id)" } }; await sb.round(force: true); await sc.round(force: true)
    #expect(try heard.contains("talk:\(p)") && b.talk(of: p)?.turns.first?.text == "물음" && c.talk(of: p) != nil)
    // 이 기기에만 보관하면 다른 기기의 대화도 사라진다
    try a.setKept(p, true); await sa.round(force: true); await sb.round(force: true); #expect(try b.talk(of: p) == nil && a.talk(of: p) != nil)
  }
  @Test func anExpiredLoginIsRenewedOnce() async throws {
    let (_, _, v) = try await device()
    var old = try #require(v.load()); let first = old.refresh; old.expires = 0
    let s = Server(session: old, vault: v)
    // 갱신 표는 한 번만 쓸 수 있으므로, 겹친 요청이 따로 갱신하면 실패한다
    try await withThrowingTaskGroup(of: Void.self) { g in for _ in 0..<6 { g.addTask { _ = try await s.pull(since: 0) } }; try await g.waitForAll() }
    #expect(v.load()?.refresh != first)
    var dead = old; dead.refresh = "없는 표"
    await #expect(throws: ServerError.signedOut) { _ = try await Server(session: dead, vault: MemoryVault()).pull(since: 0) }
  }
  @Test func twoDevicesAgreeEvenAfterOfflineEdits() async throws {
    let (a, sa, _) = try await device(), (b, sb, _) = try await device(), id = UUID().uuidString.lowercased(), t = now()
    try a.receive([]); try await a.db.write { try Store.put($0, .paper, id, ["title": "처음", "status": "todo", "folderIds": [], "lang": "en", "createdAt": .number(t), "updatedAt": .number(t)]) }
    await sa.round(force: true); await sb.round(force: true)
    func p(_ s: Store) throws -> Paper { try #require(try s.library().papers.first { $0.id == id }) }
    #expect(try p(b).title == "처음")
    // 서로 모르는 사이에 다른 항목과 같은 항목을 고친다
    try a.patch(.paper, id, ["title": "A의 제목"]); try await Task.sleep(for: .milliseconds(5)); try b.patch(.paper, id, ["title": "B의 제목", "year": "2026"]); try a.patch(.paper, id, ["authors": "저자"], touch: false)
    await sb.round(force: true); await sa.round(force: true); await sb.round(force: true)
    #expect(try p(a).title == "B의 제목" && p(b).title == "B의 제목" && p(a).year == "2026" && p(b).authors == "저자")
    #expect(try a.collect().isEmpty && b.collect().isEmpty && sa.pending == 0)
    // 이 기기에만 보관하면 다른 기기에서 사라지고, 끄면 돌아온다
    try a.setKept(id, true); await sa.round(force: true); await sb.round(force: true)
    #expect(try !b.library().papers.contains { $0.id == id } && p(a).keptHere)
    try a.setKept(id, false); await sa.round(force: true); await sb.round(force: true); await sa.round(force: true)
    #expect(try p(b).title == "B의 제목" && p(a).title == "B의 제목")
  }
}

/// 진짜 키체인에 시험용 항목을 잠깐 만들었다가 지운다: PAPER_KEYCHAIN=1 swift test
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PAPER_KEYCHAIN"] != nil)) struct KeychainTests {
  @Test func aLoginSurvivesAndCanBeRemoved() throws {
    let k = Keychain(service: "io.github.jys1025.papernotes.test"); defer { k.save(nil) }
    var s = Session(url: try #require(URL(string: "https://a.supabase.co")), key: "k", access: "a", refresh: "r", expires: 1, user: "u", email: "e")
    k.save(s); #expect(k.load() == s)
    s.refresh = "새 표"; k.save(s); #expect(k.load() == s)
    k.save(nil); #expect(k.load() == nil)
  }
}
