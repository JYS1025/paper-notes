import CoreText
import Foundation
import PDFKit
import Testing
@testable import PaperKit

private let environment = ProcessInfo.processInfo.environment
/// 자리를 모르는 글로 문장을 나눈다. 웹 앱의 시험과 같은 글이다.
private func split(_ pages: String...) -> [Sentence] {
  readDocument(pages.map { p in
    var at = 0, lines: [PageText.Line] = []
    for l in p.split(separator: "\n", omittingEmptySubsequences: false) { let n = l.utf16.count; if !l.trimmingCharacters(in: .whitespaces).isEmpty { lines.append(.init(start: at, end: at + n, x: 0, y: 0, w: 0, h: 0, tail: .init(x: 0, y: 0, w: 0))) }; at += n + 1 }
    return PageText(text: p, width: 0, height: 0, lines: lines)
  }).sentences
}
private func mark(_ id: String = "m", _ shape: String = "highlight", _ pen: Pen? = .key, page: Int = 0, y: Double = 0, quote: String = "", memo: String = "") -> Mark {
  Mark(id: id, page: page, quote: quote, created: 0, kind: pen, ["subtype": .string(shape), "color": .string(pen?.color ?? "#000000"), "contents": .string(memo), "rect": ["x": 0, "y": .number(y), "width": 1, "height": 1]])!
}
private let EN = """
4.1 Low-rank update matrices
Over-parametrized models live on a low intrinsic
dimension (Li et al., 2018). We assume the change has rank r. On GPT-3 175B, it cuts trainable parameters by 10,000 times, e.g. for NLG.
After training, BA can be merged into W0.
4.2 Applying it
We adapt only the attention weights.
""", KO = """
4.1 저랭크 갱신 행렬
파라미터가 많은 모델은 낮은 내재 차원 위에 있다(Li et al., 2018). 변화의 랭크가 r이라고 가정한다. GPT-3 175B에서는 학습 파라미터를 10,000배 줄인다. NLG가 그 예다.
학습이 끝나면 BA를 W0에 합칠 수 있다.
4.2 적용하기
어텐션 가중치만 바꾼다.
"""

@Suite struct SentenceTests {
  @Test func sentencesKeepTheirSectionAndPlace() {
    let s = split(EN)
    #expect(s.map(\.text) == ["Over-parametrized models live on a low intrinsic dimension (Li et al., 2018).", "We assume the change has rank r.", "On GPT-3 175B, it cuts trainable parameters by 10,000 times, e.g. for NLG.", "After training, BA can be merged into W0.", "We adapt only the attention weights."])
    #expect(s[0].section == "4.1 Low-rank update matrices" && s[4].section == "4.2 Applying it")
    for x in s { #expect(squeeze(EN.cut(x.pieces[0].start, x.pieces[0].end)) == x.text) }
  }
  @Test func brokenWordsAreJoined() {
    #expect(split("3.1 Update matrices\nWe learn a small low-rank up\u{2010}\ndate instead. We use zero for\nB. The update BA is therefore zero at the beginning of\ntraining.\n3.2 Next\nDone here.")[0].text == "We learn a small low-rank update instead.")
    #expect(split("모든 가중\n치를 갱신해야 한다. 우리는 원래 가중치를 고정하고 작\n은 변화량만 학습하는 방법을 쓴다. 이 변화\n량은 여러 후속\n작업에 쓰며, 원래 가중치에 더한다. 지연이\n늘지 않는다.").map(\.text) == ["모든 가중치를 갱신해야 한다.", "우리는 원래 가중치를 고정하고 작은 변화량만 학습하는 방법을 쓴다.", "이 변화량은 여러 후속 작업에 쓰며, 원래 가중치에 더한다.", "지연이 늘지 않는다."])
  }
  @Test func headingsAreToldFromSentences() { #expect(isHeading("3 Experiments") && isHeading("Abstract") && isHeading("5.2 실험 결과") && !isHeading("3 of the models failed") && !isHeading("2018 was the first year.")) }
}

@Suite struct PairTests {
  @Test func numbersAndNamesAnchorThePairs() {
    #expect(anchors("On GPT-3 175B, LoRA cuts 10,000") == ["10000", "175b", "gpt-3", "lora"])
    let ko = split(KO), p = align(split(EN), ko)
    func of(_ n: Int) -> [String] { counterpart(p, .en, n)!.ids.map { ko[$0].text } }
    #expect(of(0)[0].contains("내재 차원") && of(1)[0].contains("랭크가 r") && of(2).count == 2 && of(3)[0].contains("합칠 수 있다") && of(4)[0].contains("어텐션"))
  }
  @Test func pairFilesIgnoreSpacing() throws {
    let json: JSON = ["pairs": [["en": ["On GPT-3 175B,  it cuts trainable parameters by 10,000 times, e.g. for NLG"], "ko": ["GPT-3 175B에서는 학습 파라미터를 10,000배 줄인다. NLG가 그 예다."]], ["en": ["A sentence that is not there."], "ko": ["없는 문장이다."]]]]
    let r = locate(try #require(PairFile(json)), split(EN), split(KO))
    #expect(r.pairs == [Pair(en: [2], ko: [2, 3], sure: true)] && r.missing == 1)
    #expect(PairFile(["pairs": "?"]) == nil && PairFile([:]) == nil)
  }
  @Test func followingKeepsBothSidesTogether() {
    func doc(_ step: Double, _ pages: Int) -> Document { Document(sentences: (0..<20).map { n in Sentence(n: n, text: "s\(n)", section: "", pieces: [Piece(page: n / (20 / pages), start: 0, end: 1, x: 50, y: 100 + Double(n % (20 / pages)) * step)]) }, headings: [], title: "", arxiv: nil) }
    let t = Track(doc(30, 2), doc(60, 4), (0..<20).map { Pair(en: [$0], ko: [$0], sure: true) }, from: .en)
    #expect(t.follow(page: 0, y: 100) == .init(page: 0, x: 50, y: 100)); #expect(t.follow(page: 0, y: 115) == .init(page: 0, x: 50, y: 130)); #expect(t.follow(page: 0, y: 40) == .init(page: 0, x: 50, y: 40))
    #expect(t.follow(page: 0, y: 250) == .init(page: 1, x: 50, y: 100)); #expect(t.follow(page: 1, y: 370) == .init(page: 3, x: 50, y: 340)); #expect(t.follow(page: 9, y: 0)?.page == 3)
  }
}

@Suite struct NoteTests {
  @Test func onlyThePaintedPartStandsOut() {
    #expect(cut("We assume the change has rank r.", "change  has\nrank") == [.init("We assume the ", false), .init("change has rank", true), .init(" r.", false)])
    #expect(cut("짧은 문장", "짧은 문장") == [.init("짧은 문장", true)]); #expect(cut("A b", "없는 글") == [.init("A b", true)])
  }
  @Test func aMarkOnTheTranslationShowsTheOriginal() {
    let en = split(EN), ko = split(KO), r = noteRows([Spot(mark: mark(quote: ko[1].text, memo: "왜?"), lang: .ko, sentences: [1])], [.en: en, .ko: ko], align(en, ko))[0]
    #expect(r.parts[0].text == "We assume the change has rank r." && r.before.hasPrefix("Over-parametrized") && r.after.hasPrefix("On GPT-3") && r.section == "4.1 Low-rank update matrices" && r.other == ko[1].text && !r.missing)
    let alone = noteRows([Spot(mark: mark(quote: ko[1].text), lang: .ko, sentences: [1])], [.ko: ko], [])[0]
    #expect(alone.missing && alone.parts[0].text == ko[1].text)
  }
  @Test func paintedSentencesAreNotRepeatedAsContext() {
    let en = split(EN), l = noteRows([Spot(mark: mark("a", quote: en[0].text), lang: .en, sentences: [0]), Spot(mark: mark("b", quote: en[1].text), lang: .en, sentences: [1])], [.en: en], [])
    #expect(l[1].before.isEmpty && l[0].after.isEmpty && markdown("T", l).contains("## 4.1 Low-rank update matrices\n\n> ==Over"))
  }
}

@Suite struct BundleTests {
  private func put(_ s: Store, _ paper: String, _ title: String, _ lang: String, file: String) throws {
    try s.receive([Row(kind: .paper, id: paper, data: ["title": .string(title), "status": "reading", "folderIds": [], "lang": .string(lang), "createdAt": 1, "updatedAt": 1], rev: 1), Row(kind: .file, id: file, data: ["paperId": .string(paper), "lang": .string(lang), "name": "x.pdf", "sha256": .string(file), "pages": 1, "createdAt": 1, "updatedAt": 1], rev: 2), Row(kind: .mark, id: "\(file):named:1:a", data: ["paperId": .string(paper), "fileId": .string(file), "page": 0, "memo": "메모", "updatedAt": 1], rev: 3)])
  }
  private let a = "aaaaaaaa-0000-4000-8000-000000000001", b = "bbbbbbbb-0000-4000-8000-000000000002"
  private func store() throws -> Store { let s = try Store(folder: .temporaryDirectory.appending(path: UUID().uuidString)); try put(s, "E", "Paper", "en", file: a); try put(s, "K", "논문", "ko", file: b); return s }

  @Test func bundlingMovesFilesAndMarksAndCanBeUndone() throws {
    let s = try store(), u = try s.bundle("K", into: "E")
    #expect(try s.library().papers.map(\.id) == ["E"] && s.library().papers[0].langs == [.en, .ko] && s.library().papers[0].marks == 2)
    #expect(Set(try s.collect().map { "\($0.kind) \($0.id.prefix(1))" }) == ["paper K", "file b", "mark b"])
    try s.undo(u); #expect(try Set(s.library().papers.map { "\($0.id)\($0.marks)" }) == ["E1", "K1"])
    #expect(throws: Store.BundleError.self) { try s.bundle("E", into: "E") }
  }
  @Test func bundlingOnAnotherDeviceBringsUnsentMarks() throws {
    let s = try store(); try s.receive([Row(kind: .file, id: b, data: ["paperId": "E", "lang": "ko", "name": "x.pdf", "sha256": .string(b), "pages": 1, "createdAt": 1, "updatedAt": 5], rev: 9), Row(kind: .paper, id: "K", data: ["title": "논문", "deletedAt": 5, "updatedAt": 5], rev: 10)])
    #expect(try s.library().papers.map { "\($0.id)\($0.marks)" } == ["E2"])
  }
  @Test func separatingKeepsMarksWithTheirFile() throws {
    let s = try store(); _ = try s.bundle("K", into: "E"); let id = try #require(try s.separate("E")), l = try s.library()
    #expect(l.papers.first { $0.id == id }?.title == "Paper (번역)" && l.files.first { $0.id == b }?.paperId == id && l.papers.allSatisfy { $0.marks == 1 }); #expect(try s.separate("E") == nil)
  }
  @Test func papersKeptHereNeverLeakByBundling() throws {
    let s = try store(); try s.setKept("K", true); #expect(throws: Store.BundleError.self) { try s.bundle("K", into: "E") }
    try s.setKept("E", true); _ = try s.bundle("K", into: "E"); _ = try s.separate("E")
    #expect(try s.collect().allSatisfy { $0.forget != nil })
  }
  @Test func pairFilesAndReplacedMemosAreStored() throws {
    let s = try store(); #expect(try s.setPairs("E", Data(#"{"pairs":[{"en":["A b c"],"ko":["가 나 다"]}]}"#.utf8))?.pairs.count == 1); #expect(try s.setPairs("E", Data("{}".utf8)) == nil)
    #expect(try s.source(of: "E").pairs?.pairs[0].ko == ["가 나 다"]); #expect(try s.collect().contains { $0.kind == .pairs && $0.id == "E" })
  }
}

/// 실제 논문으로 웹 앱과 견준다. 기준 파일이 있을 때만 돈다.
@Suite(.enabled(if: environment["PAPER_REF"] != nil)) struct WebRuleTests {
  @Test func pairsAndNotesMatchTheWebApp() throws {
    for c in try JSON(data: Data(contentsOf: URL(fileURLWithPath: environment["PAPER_REF"]!))).array {
      let name = c["name"].string!
      func read(_ j: JSON) -> [Sentence] { j.array.map { s in Sentence(n: s["n"].int!, text: s["text"].string!, section: s["section"].string!, pieces: [Piece(page: s["page"].int!, start: s["start"].int!, end: s["end"].int!)], aside: s["aside"].string.flatMap(Sentence.Aside.init)) } }
      func list(_ j: JSON) -> [Pair] { j.array.map { Pair(en: $0["en"].array.map { $0.int! }, ko: $0["ko"].array.map { $0.int! }, sure: $0["sure"] == true) } }
      let en = read(c["en"]), ko = read(c["ko"]), t = Date(), p = align(en, ko); print(name, en.count, ko.count, "\(Int(Date().timeIntervalSince(t) * 1000))ms")
      #expect(p == list(c["pairs"]), "\(name) 짝")
      let own = locate(PairFile(c["file"])!, en, ko); #expect(own.pairs == list(c["own"]["pairs"]) && Double(own.missing) == c["own"]["missing"].double, "\(name) 짝 파일")
      let spots = c["marks"].array.map { m in Spot(mark: mark(m["id"].string!, m["subtype"].string!, m["kind"].string.flatMap(Pen.init(rawValue:)), page: m["page"].int!, y: m["y"].double!, quote: m["quote"].string!, memo: m["memo"].string!), lang: Lang(rawValue: m["lang"].string!)!, sentences: m["sentences"].array.map { $0.int! }) }
      let rows = noteRows(spots, [.en: en, .ko: ko], p)
      for (r, w) in zip(rows, c["rows"].array) {
        #expect(r.id == w["mark"].string! && r.section == w["section"].string! && r.page == w["page"].int && r.before == w["before"].string! && r.after == w["after"].string! && r.missing == (w["missing"] == true) && r.unsure == (w["unsure"] == true) && r.other == w["other"].string! && r.parts == w["parts"].array.map { .init($0["text"].string!, $0["on"] == true) }, "\(name) 노트 \(r.id)")
      }
      #expect(rows.count == c["rows"].array.count); #expect(markdown("제목 \"\(name.split(separator: "-")[0])\"/\(name.split(separator: "-")[1])", rows, links: [NoteLink(relation: "확장함", title: "다른 논문", reason: "이유"), NoteLink(relation: "인용함", title: "B", reason: "")]) == c["md"].string!, "\(name) Markdown")
    }
  }
}

/// 3단계 완료 기준: PDFKit으로 읽어도 절 제목과 참고문헌은 웹 앱과 모두 같고, 본문 문장은 95% 이상 같다.
@Suite(.enabled(if: environment["PAPER_TEXT"] != nil)) struct ReadingTests {
  @Test func papersReadLikeTheWebApp() throws {
    for c in try JSON(data: Data(contentsOf: URL(fileURLWithPath: environment["PAPER_TEXT"]!))).array {
      let name = c["name"].string!, d = Document.read(try #require(PDFDocument(url: URL(fileURLWithPath: c["path"].string!)))).document
      func plain(_ s: String) -> String { String(norm(s).unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }) }
      #expect(d.headings.map { "\(plain($0.title)) \($0.depth) \($0.page)" } == c["sections"].array.map { "\(plain($0.array[0].string!)) \($0.array[1].int!) \($0.array[2].int!)" }, "\(name) 절 제목")
      #expect(d.sentences.filter { $0.aside == .ref }.map { plain($0.text) } == c["refs"].array.map { plain($0.string!) }, "\(name) 참고문헌")
      let mine = Set(d.sentences.filter { $0.aside == nil }.map { plain($0.text) }), want = c["body"].array.map { plain($0.string!) }, same = want.count { mine.contains($0) }
      print(name, "본문 \(same)/\(want.count)"); #expect(Double(same) >= 0.95 * Double(want.count), "\(name) 본문")
    }
  }
}
