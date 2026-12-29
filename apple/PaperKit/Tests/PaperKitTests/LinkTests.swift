import CoreGraphics
import Foundation
import Testing
@testable import PaperKit

@Suite struct LinkTests {
  private func store() throws -> Store {
    let s = try Store(folder: .temporaryDirectory.appending(path: UUID().uuidString))
    try s.receive(["A", "B", "C", "D"].enumerated().flatMap { i, p in [Row(kind: .paper, id: p, data: ["title": .string(p), "createdAt": 1, "updatedAt": 1], rev: Double(i)), Row(kind: .file, id: "f\(p)", data: ["paperId": .string(p), "lang": p == "D" ? "ko" : "en", "name": "x.pdf", "sha256": .string(p), "pages": 1, "updatedAt": 1], rev: Double(10 + i))] })
    return s
  }
  @Test func linksAreSentAndNeverDoubled() throws {
    let s = try store(), l = PaperLink(from: "A", to: "B", relation: .extend, reason: " 까닭 ", marks: ["m1"]); try s.put(l)
    #expect(try s.library().links(of: "B").map(\.reason) == ["까닭"] && s.library().links(of: "C").isEmpty)
    let c = try #require(try s.collect().first { $0.kind == .link }); #expect(c.id == l.id && c.fields["by"] == "me" && c.fields["marks"] == ["m1"] && c.fields["relation"] == "extend")
    #expect(throws: Store.LinkError.self) { try s.put(PaperLink(from: "A", to: "B", relation: .extend)) }; #expect(throws: Store.LinkError.self) { try s.put(PaperLink(from: "A", to: "A", relation: .cite)) }
    try s.put(PaperLink(from: "B", to: "A", relation: .extend)); var e = l; e.relation = .contrast; try s.put(e); #expect(try s.library().links.count == 2 && s.library().links.first { $0.id == l.id }?.relation == .contrast)
    try s.patch(.paper, "B", ["deletedAt": 5]); #expect(try s.library().links.isEmpty)
  }
  @Test func linksOfOtherAppsKeepTheirFields() throws {
    let s = try store(); try s.receive([Row(kind: .link, id: "x", data: ["from": "A", "to": "C", "relation": "cite", "reason": "", "by": "ai", "score": .number(0.7), "updatedAt": 2], rev: 30)])
    var l = try #require(try s.library().links.first); l.reason = "고침"; try s.put(l)
    let sent = try #require(try s.collect().first { $0.kind == .link }); #expect(sent.fields["by"] == nil && sent.fields["score"] == nil && sent.fields["reason"] == "고침")
  }
  @Test func bundlingCarriesLinks() throws {
    let s = try store(); try s.put(PaperLink(id: "1", from: "D", to: "B", relation: .support)); try s.put(PaperLink(id: "2", from: "A", to: "D", relation: .same)); let u = try s.bundle("D", into: "A")
    #expect(try s.library().links.map { "\($0.from)\($0.to)" } == ["AB"]); try s.undo(u); #expect(try Set(s.library().links.map { "\($0.from)\($0.to)" }) == ["DB", "AD"])
  }
  @Test func notesCanBeAttachedAnywhere() throws {
    let s = try store(), f = try #require(try s.library().files.first), id = try s.addNote(to: f, page: 0, object: 7, at: CGPoint(x: 50, y: 60)); try s.setMemo(id, "그림을 다시 보기")
    let m = try #require(try s.marks(file: f.id).first); #expect(m.shape == .text && m.bounds == CGRect(x: 40, y: 50, width: 20, height: 20) && m.memo == "그림을 다시 보기" && m.pen == nil && id.contains(":named:7:"))
  }
}

@Suite struct GraphTests {
  private func overlaps(_ p: [String: CGPoint]) -> Int { let l = Array(p.values); return l.indices.reduce(0) { n, i in n + l[(i + 1)...].count { abs($0.x - l[i].x) < GraphLayout.cell.width - 2 && abs($0.y - l[i].y) < GraphLayout.cell.height - 2 } } }
  @Test func namesNeverOverlapAndTheShapeIsSteady() {
    let nodes = (0..<60).map { GraphLayout.Node(id: "n\($0)", group: "g\($0 % 5)") }, edges = (0..<50).map { ("n\($0)", "n\(($0 * 7 + 3) % 60)") }
    let p = GraphLayout.place(nodes, edges); #expect(p.count == 60 && overlaps(p) == 0 && p == GraphLayout.place(nodes, edges))
    // 한 편을 더해도 나머지는 거의 그대로다
    let q = GraphLayout.place(nodes + [.init(id: "new", group: "g1")], edges + [("new", "n1")], near: p), far = p.map { hypot($0.value.x - q[$0.key]!.x, $0.value.y - q[$0.key]!.y) }.sorted()
    #expect(overlaps(q) == 0 && far[30] < 60, "가운데 값 \(far[30])")
  }
  @Test func linkedPapersComeCloserAndDraggedOnesStay() {
    let nodes = (0..<12).map { GraphLayout.Node(id: "\($0)", group: "") }, p = GraphLayout.place(nodes, [("0", "11")]); func d(_ a: String, _ b: String) -> Double { hypot(p[a]!.x - p[b]!.x, p[a]!.y - p[b]!.y) }
    #expect(d("0", "11") < (1...10).map { d("0", "\($0)") }.reduce(0, +) / 10)
    var moved = p; moved["3"] = CGPoint(x: 900, y: -400); #expect(GraphLayout.place(nodes, [("0", "11")], near: moved, fixed: ["3"])["3"] == CGPoint(x: 900, y: -400))
    #expect(GraphLayout.place([], []).isEmpty && GraphLayout.place([.init(id: "a", group: "")], []).count == 1 && GraphLayout.around("a", ["b", "c"], in: CGSize(width: 800, height: 600))["a"] == CGPoint(x: 400, y: 300))
  }
}
