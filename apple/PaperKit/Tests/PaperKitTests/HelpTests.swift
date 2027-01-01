import Foundation
import GRDB
import Testing
@testable import PaperKit

/// 요약과 대화를 다른 기기와 맞추고, iPad의 부탁을 적는 규칙
@Suite struct HelpTests {
  private func store() throws -> Store { try Store(folder: .temporaryDirectory.appending(path: UUID().uuidString)) }
  private func sample() -> Summary {
    var s = Summary(parts: [.init(title: "한눈에", lines: [.init(text: "첫 줄", proofs: [.init(n: 3, text: "s3")]), .init(text: "둘째 줄")]), .init(title: "내 의문", lines: [.init(text: "답이다", kind: .answer, mark: "m1", about: "왜?")])], lang: .en, model: "m", at: 5, cut: true, noted: true).numbered()
    s.write(s.parts[0].lines[1].id, "내가 고친 줄"); return s
  }

  @Test func whatIsSavedComesBackUnchanged() throws {
    let s = try store(), x = sample(); try s.setSummary(x, of: "p"); #expect(try s.summary(of: "p") == x)
    let t = Talk(turns: [Turn(who: .me, text: "q", quote: "대목"), Turn(who: .ai, text: "a [[1]]", proofs: [.init(n: 1, text: "s")], stopped: true, by: "m")], lang: .ko)
    try s.setTalk(t, of: "p"); #expect(try s.talk(of: "p") == t)
    try s.setSummary(nil, of: "p"); try s.setTalk(nil, of: "p"); #expect(try s.summary(of: "p") == nil && s.talk(of: "p") == nil)
    // 서버에 간 적 없는 것은 지우면 흔적이 없다
    #expect(try s.db.read { try Int.fetchOne($0, sql: "select count(*) from record") } == 0)
  }
  @Test func oldLibrariesKeepTheirSummaries() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString), x = sample(), t = Talk(turns: [Turn(who: .me, text: "q")], lang: .en)
    do {
      let s = try Store(folder: dir)
      try s.db.write { db in
        try db.execute(sql: "delete from grdb_migrations where identifier = '6'")
        try db.execute(sql: "insert into summary values ('p', ?)", arguments: [String(decoding: try JSONEncoder().encode(x), as: UTF8.self)])
        try db.execute(sql: "insert into talk values ('p', ?)", arguments: [String(decoding: try JSONEncoder().encode(t), as: UTF8.self)])
      }
      try s.db.close()
    }
    let s = try Store(folder: dir); #expect(try s.summary(of: "p") == x && s.talk(of: "p") == t)
    #expect(try s.db.read { try Int.fetchOne($0, sql: "select count(*) from summary") } == 1)
  }
  @Test func nothingIsSentUntilTheServerAccepts() throws {
    let s = try store(); try s.setSummary(sample(), of: "p"); #expect(try s.collect().isEmpty && !s.isOpened())
    try s.open(); #expect(s.isOpened()); let c = try s.collect(); #expect(c.count == 1 && c[0].kind == .summary && c[0].fields["paperId"] == "p")
    // 이 기기에만 보관한 논문은 보내지 않는다
    try s.setKept("p", true); #expect(try s.collect().isEmpty)
  }
  @Test func editsToDifferentLinesMeet() throws {
    let s = try store(); try s.open(); let x = sample(), a = x.parts[0].lines[0].id; try s.setSummary(x, of: "p")
    let c = try s.collect()[0]; try s.receive([PaperKit.Row(kind: .summary, id: "p", data: c.fields, rev: 1)], sent: ["summary:p": c]); #expect(try s.collect().isEmpty)
    // Mac에서는 줄을 더하고, 그사이 iPad에서는 첫 줄을 고쳤다
    var mine = x; mine.add("Mac에서 더한 줄", to: x.parts[0].id); try s.setSummary(mine, of: "p")
    var theirs = c.fields; theirs["line:\(a)"] = ["part": .string(x.parts[0].id), "text": "iPad에서 고침", "proofs": [], "mine": true]; theirs["updatedAt"] = .number(now() + 50)
    try s.receive([PaperKit.Row(kind: .summary, id: "p", data: theirs, rev: 2)])
    let got = try #require(try s.summary(of: "p")).parts[0].lines; #expect(got.map(\.text) == ["iPad에서 고침", "내가 고친 줄", "Mac에서 더한 줄"] && got[0].mine)
    // 지운 줄은 보낼 때 null이 된다
    var less = try #require(try s.summary(of: "p")); less.remove(line: a); try s.setSummary(less, of: "p"); #expect(try s.collect()[0].fields["line:\(a)"] == .null)
  }
  @Test func linesMissingFromTheOrderStayInTheirPart() throws {
    let f: Fields = ["paperId": "p", "lang": "en", "order": [["id": "A", "title": "가", "lines": ["1", "없음"]], ["id": "B", "title": "나", "lines": []]], "line:1": ["part": "A", "text": "하나"], "line:2": ["part": "A", "text": "둘"], "line:3": ["part": "사라진 묶음", "text": "셋"], "line:4": .null]
    #expect(Summary(f)?.parts.map { $0.lines.map(\.text) } == [["하나", "둘"], ["셋"]])
  }
  @Test func aCancelledOrRenewedRequestIsLeftAlone() throws {
    let s = try store(), id = try s.place(.ask, "p"), a = try #require(try s.ask(id)); #expect(a.state == .wait && a.what == .ask && !a.noted)
    #expect(try s.report(a, .work, by: "mac", text: "받는 중")); #expect(try s.ask(id)?.state == .work && s.ask(id)?.by == "mac")
    try s.patch(.ask, id, ["state": "stop"]); #expect(try !s.report(a, .done, by: "mac") && s.ask(id)?.state == .stop)
    try s.patch(.ask, id, ["state": "wait", "at": .number(a.at + 10)]); #expect(try !s.report(a, .work, by: "mac") && s.ask(id)?.state == .wait)
  }
  @Test func picturesAreReadApartFromTheText() {
    let r = "먼저 글 [[1]]\n\n```visual 흐름\n<p>a</p>\n<script>const m=[[1,2],[3]]</script>\n```\n뒤의 글 [[2]]", b = Inquiry.blocks(r)
    #expect(b.map(\.kind) == [.text, .visual, .text] && b[1].name == "흐름" && !b[1].open && b[1].text.hasSuffix("[3]]</script>") && b.map(\.ids) == [[1], [], [2]])
    let half = Inquiry.blocks("```visual\n", done: false); #expect(half.count == 1 && half[0].open && half[0].name == "그림")
    #expect(Inquiry.blocks("```python\nx=1\n```")[0].kind == .code && !Visual.has("```python\nx=1\n```") && Visual.has(r))
    #expect(Inquiry.plain(r) == "먼저 글\n\n[그림: 흐름]\n뒤의 글"); #expect(Visual.page("<p>x</p>").contains("default-src 'none'"))
  }
  @Test func onlyTheLastPictureIsSentAgain() {
    func say(_ who: Turn.Who, _ t: String) -> Turn { Turn(who: who, text: t) }
    let m = Inquiry.messages("논문", [say(.me, "1"), say(.ai, "```visual 가\n<p>A</p>\n```"), say(.me, "2"), say(.ai, "```visual 나\n<p>B</p>\n```"), say(.me, "고쳐 줘")]).map(\.text).joined(separator: "|")
    #expect(m.contains("[그림: 가]") && !m.contains("<p>A</p>") && m.contains("<p>B</p>"))
  }
}
