import Foundation
import GRDB
import Testing
@testable import PaperKit

private func store() throws -> Store { try Store(folder: .temporaryDirectory.appending(path: UUID().uuidString)) }
private let file = PaperFile(id: "0a0a0a0a-0000-4000-8000-000000000001", ["paperId": "p", "lang": "en", "sha256": "abc", "pages": 3])
private func anno(_ n: Double, _ s: String, _ text: String?, _ at: String = "2026-12-28T10:00:00Z") -> JSON { ["rev": ["n": .number(n), "session": .string(s)], "data": text.map { ["contents": .string($0), "color": "#ffe066", "modifiedAt": .string(at)] } ?? .null] }

@Suite struct MarkTests {
  @Test func aHighlightCanBeEditedErasedAndUndone() throws {
    let s = try store(), id = try s.addMark(.key, to: file, page: 1, object: 44, rects: [CGRect(x: 54, y: 276, width: 241, height: 11), CGRect(x: 54, y: 289, width: 143, height: 11)], quote: "문장")
    #expect(id.hasPrefix("\(file.id):named:44:"))
    var m = try #require(try s.marks(file: file.id).first)
    #expect(m.pen == .key && m.page == 1 && m.quote == "문장" && m.bounds == CGRect(x: 54, y: 276, width: 241, height: 24) && m.rects.count == 2)
    let blank = try s.setMemo(id, "  메모 "); try s.setPen(id, .question); m = try s.marks(file: file.id)[0]
    #expect(m.memo == "메모" && m.pen == .question)
    let full = try s.setContent(id) { _ in nil }
    #expect(try s.marks(file: file.id).isEmpty)
    try s.setContent(id) { _ in full }; #expect(try s.marks(file: file.id)[0].memo == "메모")
    try s.setContent(id) { _ in blank }; m = try s.marks(file: file.id)[0]; #expect(m.memo == "" && m.pen == .key)
    // 지운 것을 되돌리고 다시 지워도 빈 주석이 남지 않는다
    let kept = try s.setContent(id) { _ in nil }, none = try s.setContent(id) { _ in kept }
    #expect(none == nil && kept?["subtype"] == "highlight")
    try s.setContent(id) { _ in none }; #expect(try s.db.read { try Store.fields($0, .anno, id) }?["record"]?["data"] == .null)
    try s.setContent(id) { _ in kept }; #expect(throws: MarkError.self) { try s.setContent(id) { _ in ["contents": "모양이 틀림"] } }
    // 고칠 때마다 판 번호가 늘고, 같은 값이면 늘지 않는다
    let rev = { try s.db.read { try Store.fields($0, .anno, id) }?["record"]?["rev"]["n"].int }
    let n = try rev(); try s.setMemo(id, ""); #expect(try rev() == n && n == 10)
    #expect(try Set(s.collect().map(\.kind)) == [.anno, .mark])
  }
  @Test func theSamePenHasTheSameColorAsTheWebApp() { #expect(Pen.highlights.map(\.color) == ["#ffe066", "#a8e6a1", "#a7d3ff", "#ffb3cc"]) }

  @Test func theLaterMemoStaysAndTheOtherIsKept() {
    let base = anno(1, "a", "처음"), early = anno(3, "mac", "Mac에서"), late = anno(2, "pad", "iPad에서", "2026-12-28T11:00:00Z")
    for (l, r) in [(early, late), (late, early)] {
      let s = Merge.settle(local: l, base: base, server: r)
      #expect(s.record["data"]["contents"] == "iPad에서" && s.lost == "Mac에서" && s.record["rev"]["n"] == 4 && s.clash)
    }
  }
  @Test func anEditBeatsADeletion() {
    let base = anno(1, "a", "처음"), gone = anno(2, "z", nil), edited = anno(2, "b", "고침")
    #expect(Merge.settle(local: gone, base: base, server: edited).record["data"]["contents"] == "고침")
    #expect(Merge.settle(local: edited, base: base, server: gone).record["data"]["contents"] == "고침")
    #expect(Merge.settle(local: base, base: base, server: gone).record["data"] == .null)
  }
  @Test func anEditMadeWhileSendingIsNotAConflict() throws {
    let s = try store(), id = try s.addMark(.key, to: file, page: 0, object: 2, rects: [CGRect(x: 1, y: 1, width: 9, height: 9)], quote: "q")
    try s.setMemo(id, "처음"); let sent = Dictionary(uniqueKeysWithValues: try s.collect().map { ("\($0.kind.rawValue):\($0.id)", $0) })
    try s.setMemo(id, "보내는 동안 고침")
    try s.receive(sent.values.map { .init(kind: $0.kind, id: $0.id, data: $0.record ?? $0.fields, rev: 1) }, sent: sent)
    #expect(try s.marks(file: file.id)[0].memo == "보내는 동안 고침")
    #expect(try s.db.read { try String.fetchAll($0, sql: "select id from record where kind = 'past'") }.isEmpty)
    #expect(try s.collect().count == 2)
  }
  @Test func brokenFilesNeverCrashTheReader() {
    let plain = Array("%PDF-1.5\n1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n2 0 obj\n<</Type/Pages/Kids[3 0 R]/Count 1>>\nendobj\n3 0 obj\n<</Type/Page/A (x) /B <00> /W [1 2 1]/Index[0 9]/Length 5 0 R>>\nstream\nabc\nendstream\nendobj\nxref\n0 4\n0000000000 65535 f \n0000000009 00000 n \n0000000056 00000 n \n0000000111 00000 n \ntrailer <</Root 1 0 R/Size 4/Prev 9>>\nstartxref\n240\n%%EOF".utf8)
    var seed: UInt64 = 7
    func next() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
    for _ in 0..<4000 { var b = plain; for _ in 0..<(1 + next() % 6) { let k = next() % b.count; switch next() % 3 { case 0: b[k] = UInt8(next() % 256); case 1: b.remove(at: k); default: b.insert(contentsOf: b[k..<min(b.count, k + next() % 20)], at: k) } }; _ = PageObjects.numbers(Data(b), count: 1) }
  }
}
