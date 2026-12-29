import Foundation
import PDFKit
import Testing
@testable import PaperKit

private func temp() throws -> Store { try Store(folder: .temporaryDirectory.appending(path: UUID().uuidString)) }
private func paper(_ title: String, _ at: Double, _ more: Fields = [:]) -> Fields { (["title": .string(title), "status": "todo", "folderIds": [], "lang": "en", "createdAt": 1, "updatedAt": .number(at)] as Fields).merging(more) { $1 } }
private func row(_ id: String, _ data: Fields, _ rev: Double, _ kind: Kind = .paper) -> PaperKit.Row { .init(kind: kind, id: id, data: data, rev: rev) }

@Suite struct MergeTests {
  @Test func onlyChangedFieldsAreSent() {
    let base: Fields = ["title": "A", "folderIds": ["x"], "updatedAt": 1], local: Fields = ["title": "A", "folderIds": ["x", "y"], "updatedAt": 9]
    #expect(Merge.diff(local, base) == ["folderIds": ["x", "y"], "updatedAt": 9])
    #expect(Merge.diff(base.merging(["updatedAt": 50]) { $1 }, base) == nil)
    #expect(Merge.merge(local: local, base: base, server: ["title": "B", "folderIds": ["x"], "updatedAt": 5]) == ["title": "B", "folderIds": ["x", "y"], "updatedAt": 9])
    // 실행 취소로 사라진 값은 null로 보낸다
    #expect(Merge.diff(["title": "A"], ["title": "A", "deletedAt": 3]) == ["deletedAt": .null])
    #expect(Merge.same(["a": .null], [:]))
  }
  @Test func readingPlacesHaveTheirOwnTime() {
    #expect(Merge.stamps(["title": "T", "updatedAt": 5, "place:mac": ["page": 3, "at": 70], "openedAt": 60], now: 99) == ["title": 5, "updatedAt": 5, "place:mac": 70, "openedAt": 60])
  }
  @Test func timesStayWholeNumbers() throws {
    let t: JSON = ["at": .number(1_798_463_983_188), "half": .number(0.5), "on": true]
    #expect(t.text == #"{"at":1798463983188,"half":0.5,"on":true}"#)
    #expect(try JSON(text: t.text) == t)
  }
}

@Suite struct StoreTests {
  @Test func unknownFieldsSurviveAnEdit() throws {
    let s = try temp()
    try s.receive([row("p", paper("A", 1, ["later": ["x": 1]]), 1)], cursor: ("me", 1))
    #expect(try s.collect().isEmpty)
    try s.patch(.paper, "p", ["title": "B"])
    let c = try s.collect()
    #expect(c.count == 1 && Set(c[0].fields.keys) == ["title", "updatedAt"])
    #expect(try s.db.read { try Store.fields($0, .paper, "p") }?["later"] == ["x": 1])
  }
  @Test func serverDecidesWhatWasSentButKeepsNewerEdits() throws {
    let s = try temp()
    try s.receive([row("p", paper("A", 1), 1)])
    try s.patch(.paper, "p", ["title": "내 제목"])
    let sent = try s.collect()
    try s.patch(.paper, "p", ["status": "reading"])
    // 다른 기기의 제목이 더 나중이라 서버가 그것을 남겼다
    try s.receive([row("p", paper("다른 제목", 99), 2)], sent: ["paper:p": sent[0]])
    let p = try #require(try s.library().papers.first)
    #expect(p.title == "다른 제목" && p.status == .reading)
    #expect(try s.collect().map { Set($0.fields.keys) } == [["status", "updatedAt"]])
  }
  @Test func deletedPapersDisappearAndComeBack() throws {
    let s = try temp()
    try s.receive([row("p", paper("A", 1), 1)])
    try s.patch(.paper, "p", ["deletedAt": .number(now())])
    #expect(try s.library().papers.isEmpty)
    try s.patch(.paper, "p", ["deletedAt": .null])
    #expect(try s.library().papers.count == 1)
    // 한 번도 보내지 않고 지운 것은 보내지 않는다
    let f = try s.addFolder(name: "잠깐", parent: nil); try s.patch(.folder, f, ["deletedAt": 5])
    #expect(try !s.collect().contains { $0.id == f })
  }
  @Test func keepingAPaperHereForgetsItOnTheServer() throws {
    let s = try temp(), anno: Fields = ["record": ["rev": ["n": 1, "session": "a"]]]
    let file = UUID().uuidString.lowercased(), mark = "\(file):named:2:x"
    try s.receive([row("p", paper("심사 중", 1), 1), row(file, ["paperId": "p", "sha256": "abc", "updatedAt": 1], 2, .file), row(mark, ["paperId": "p", "memo": "비밀", "updatedAt": 1], 3, .mark), row(mark, anno, 4, .anno)])
    try s.setKept("p", true)
    let c = try s.collect()
    #expect(c.count == 4 && c.allSatisfy { $0.forget != nil })
    try s.receive([row("p", ["gone": 7], 9)], sent: [:]); try s.release(c)
    #expect(try s.collect().isEmpty)
    #expect(try s.library().papers.first?.keptHere == true)
    try s.setKept("p", false)
    #expect(try Set(s.collect().map(\.kind)) == [.paper, .file, .mark, .anno])
  }
  @Test func aPaperWithUnsentMarksIsNotDropped() throws {
    let s = try temp()
    try s.receive([row("p", paper("A", 1), 1), row("q", paper("B", 1), 2), row("m", ["paperId": "p", "memo": "처음", "updatedAt": 1], 3, .mark)])
    try s.patch(.mark, "m", ["memo": "보내지 못함"])
    try s.receive([row("p", ["gone": 5], 4), row("q", ["gone": 5], 5), row("m", ["gone": 5], 6, .mark)])
    let p = try s.library().papers
    #expect(p.map(\.id) == ["p"] && p[0].keptHere && p[0].marks == 1)
  }
  @Test func foldersCountTheirChildren() throws {
    let s = try temp(), a = try s.addFolder(name: "파인튜닝", parent: nil), b = try s.addFolder(name: "양자화", parent: a)
    try s.receive([row("p", paper("A", 1), 1), row("q", paper("B", 1), 2)])
    try s.setFolder(b, on: true, papers: ["p", "q"]); try s.setFolder(b, on: false, papers: ["q"])
    let l = try s.library()
    #expect(l.papers(in: a).map(\.id) == ["p"] && l.children(of: nil).map(\.name) == ["파인튜닝"] && l.children(of: a).map(\.name) == ["양자화"])
  }
  @Test func changesReachTheScreen() async throws {
    let s = try temp(); var seen = s.observe().makeAsyncIterator()
    #expect(try await seen.next()?.papers.isEmpty == true)
    try s.receive([row("p", paper("A", 1), 1)])
    #expect(try await seen.next()?.papers.map(\.title) == ["A"])
    try s.patch(.paper, "p", ["title": "B"])
    #expect(try await seen.next()?.papers.map(\.title) == ["B"])
  }
  @Test func searchFindsMemosAndEscapesWildcards() throws {
    let s = try temp()
    try s.receive([row("p", paper("A", 1), 1), row("m", ["paperId": "p", "memo": "100% 정확", "quote": "low_rank", "updatedAt": 1], 2, .mark)])
    #expect(try s.papersMentioning("0% 정") == ["p"]); #expect(try s.papersMentioning("w_r") == ["p"]); #expect(try s.papersMentioning("w%r").isEmpty)
  }
}

@Suite struct ImportTests {
  @Test func titlesFollowThePaper() {
    #expect(Reading.recase("LORA: LOW-RANK ADAPTATION OF GPT-3", "We call it LoRA. LoRA is a low rank adaptation of GPT-3.") == "LoRA: Low-Rank Adaptation of GPT-3")
    #expect(Reading.recase("Attention Is All You Need", "") == "Attention Is All You Need")
    #expect(Reading.language("이 논문은 저랭크 적응을 다룬다 LoRA") == .ko && Reading.language("We study LoRA") == .en)
  }
  @Test func brokenFilesAreRefused() throws { #expect(throws: AddError.self) { try temp().add(Data("PDF가 아님".utf8), name: "a.pdf") } }
}

@Suite struct LoginTests {
  @Test func theLoginFileIsPrivateAndRemovable() throws {
    let s = try temp(), v = LoginFile(folder: s.folder)
    var x = Session(url: try #require(URL(string: "https://a.supabase.co")), key: "k", access: "a", refresh: "r", expires: 1, user: "u", email: "e")
    v.save(x); x.refresh = "새 표"; v.save(x)
    #expect(v.load() == x)
    let file = s.folder.appending(path: "login.json").path
    #expect(try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int == 0o600)
    v.save(nil); #expect(v.load() == nil && !FileManager.default.fileExists(atPath: file))
  }
}
