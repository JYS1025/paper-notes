import Foundation
import GRDB
import Testing
@testable import PaperKit

private func paper(_ id: String, _ title: String, _ body: [String], refs: [String] = [], section: String = "1 Introduction") -> Relate.Source {
  let s = body.enumerated().map { Sentence(n: $0, text: $1, section: section) } + refs.enumerated().map { Sentence(n: body.count + $0, text: $1, section: "References", aside: .ref) }
  return .init(id: id, title: title, about: "", lang: .en, doc: Document(sentences: s, headings: [], title: title, arxiv: nil))
}
private let lora = paper("a", "LoRA: Low-Rank Adaptation of Large Language Models", ["We propose low-rank adaptation.", "The base weights stay frozen."])
private let qlora = paper("b", "QLoRA: Efficient Finetuning of Quantized LLMs", ["We finetune a quantized model.", "QLoRA backpropagates into LoRA adapters."], refs: ["E. Hu et al. LoRA: Low-rank adaptation of large language models. 2021.", "Someone else. Another title."])
private let cot = paper("c", "Chain-of-Thought Prompting Elicits Reasoning in Large Language Models", ["Prompts with reasoning steps help."])

@Suite struct RelateTests {
  @Test func sendsNamesNumbersAndCheckedCitations() {
    let s = Relate.input([lora, qlora, cot], focus: "b", links: [PaperLink(from: "b", to: "c", relation: .same)])
    #expect(s.sources.map(\.id) == ["b", "a", "c"] && s.left == 0); #expect(s.text.hasPrefix("P1과 다른 논문 사이의 관계만") && s.text.contains("- P1 > P2: P1의 참고문헌 [2]") && s.text.contains("- P1 > P3 | 같은 문제"))
    #expect(s.text.contains("# P1: QLoRA") && s.text.contains("[1] QLoRA backpropagates into LoRA adapters.") && s.text.contains("## 참고문헌\n[2] E. Hu") && !s.text.contains("Someone else")); #expect(s.lines[0] == [0, 1, 2])
  }
  @Test func acceptsOnlyWhatIsBackedByBothPapers() {
    let s = Relate.input([lora, qlora, cot], focus: nil, links: [])
    func r(_ t: String, focus: String? = nil, links: [PaperLink] = [], passed: [Hint] = []) -> [Hint] { Relate.read(t, s, focus: focus, links: links, passed: passed, model: "m") }
    let good = "- P2 > P1 | 확장함 | QLoRA는 양자화한 모델 위에서 LoRA를 학습한다. | P2[1] P1[0, 1]", h = r("먼저 살펴보면\n" + good + "\n끝")
    #expect(h.count == 1 && h[0].from == "b" && h[0].to == "a" && h[0].relation == .extend && h[0].reason == "QLoRA는 양자화한 모델 위에서 LoRA를 학습한다."); #expect(h[0].proofs.map { "\($0.paper)\($0.n)" } == ["b1", "a0", "a1"] && h[0].proofs[0].text == "QLoRA backpropagates into LoRA adapters.")
    // 한쪽 근거뿐, 없는 번호, 보내지 않은 참고문헌, 없는 논문, 모르는 관계, 자기 자신, 다른 논문의 번호
    for bad in ["- P2 > P1 | 확장함 | x | P2[1]", "- P2 > P1 | 확장함 | x | P2[1] P1[99]", "- P2 > P1 | 확장함 | x | P2[3] P1[0]", "- P2 > P9 | 확장함 | x | P2[1] P9[0]", "- P2 > P1 | 비슷함 | x | P2[1] P1[0]", "- P1 > P1 | 확장함 | x | P1[0]", "- P2 > P1 | 확장함 | x | P2[1] P3[0]", "없음", ""] { #expect(r(bad).isEmpty, "\(bad)") }
    #expect(r("- P2 > P1 | 인용함 | 인용한다. | P2[2]").first?.proofs.map(\.n) == [2]); #expect(r("- P1 > P2 | 인용함 | x | P2[2]").isEmpty && r("- P1 > P2 | 인용함 | x | P1[0]").isEmpty && r("- P2 > P3 | 인용함 | x | P2[0]").isEmpty && r("- P2 > P1 | 인용함 | x | P2[1]").count == 1)
    let two = r("- P2 > P3 | 같은 문제 | x | P2[0] P3[0]\n" + good); #expect(two.map(\.to) == ["c", "a"] && two[0].at < two[1].at)
    #expect(r(good + "\n- P1 > P2 | 같은 문제 | x | P1[0] P2[0]").count == 1); #expect(r(good, focus: "c").isEmpty && r(good, focus: "a").count == 1)
  }
  @Test func doesNotRepeatLinksOrPassedHints() {
    let s = Relate.input([lora, qlora], focus: nil, links: []), extend = "- P2 > P1 | 확장함 | x | P2[1] P1[0]", cite = "- P2 > P1 | 인용함 | x | P2[2]", same = "- P1 > P2 | 같은 문제 | x | P1[0] P2[0]"
    func r(_ t: String, _ links: [PaperLink] = [], _ passed: [Hint] = []) -> Int { Relate.read(t, s, focus: nil, links: links, passed: passed, model: "").count }
    let l = PaperLink(from: "b", to: "a", relation: .extend); #expect(r(extend, [l]) == 0 && r(cite, [l]) == 0 && r(same, [l]) == 1); #expect(r(extend, [PaperLink(from: "a", to: "b", relation: .extend)]) == 1)
    let p = Hint(from: "b", to: "a", relation: .same, reason: "", proofs: [], model: "", passed: true); #expect(r(same, [], [p]) == 0 && r(extend, [], [p]) == 1)
  }
  @Test func choosesTellingSentencesAndLeavesOutWhatDoesNotFit() {
    let filler = String(repeating: "x", count: 300), many = (0..<200).map { "\($0) \(filler)" }; var d = paper("d", "D", many, section: "3 Method").doc; d.sentences[150].text = "We compare with LoRA here. " + filler; d.sentences[180].section = "6 Conclusion"
    let c = Relate.choose(d, others: [lora.title], limit: 9000); #expect(c.contains(0) && c.contains(150) && c.contains(180) && !c.contains(149) && c.count < 32)
    #expect(Relate.mentions("uses LoRA.", "LoRA") && !Relate.mentions("uses QLoRA.", "LoRA") && Relate.mentions("LoRA를 쓴다", "LoRA") && Relate.mentions("with QLoRA", "QLORA")); #expect(Relate.nickname("Attention Is All You Need") == nil && Relate.nickname("A study of things: more") == nil)
    let big = (0..<60).map { paper("p\($0)", "Paper \($0)", many) }, s = Relate.input(big, focus: nil, links: []); #expect(s.left > 0 && s.sources.count + s.left == 60 && s.text.count < 410_000)
  }
  @Test func hintsStayHereUntilAccepted() throws {
    let f = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), s = try Store(folder: f); defer { try? FileManager.default.removeItem(at: f) }
    func hint(_ a: String, _ b: String, passed: Bool = false) -> Hint { Hint(from: a, to: b, relation: .extend, reason: "이유", proofs: [.init(paper: a, lang: .en, n: 3, text: "t")], model: "m", passed: passed) }
    let old = hint("a", "b"), far = hint("a", "z"), no = hint("b", "c", passed: true); for h in [old, far, no] { try s.setHint(h) }
    let new = hint("a", "c"); try s.replaceHints(among: ["a", "b", "c"], focus: "a", with: [new]); #expect(Set(try s.hints().map(\.id)) == [far.id, no.id, new.id]); #expect(try s.db.read { try Int.fetchOne($0, sql: "select count(*) from record") } == 0)
    try s.put(new.link); try s.dropHint(new.id); let l = try s.db.read { try Store.all($0, .link, PaperLink.init) }; #expect(l == [new.link] && l[0].byAI && l[0].proofs == new.proofs)
    // 고쳐도 근거가 남고, 손으로 넣은 연결에는 근거 칸이 생기지 않는다
    var m = l[0]; m.reason = "고침"; try s.put(m); try s.put(PaperLink(id: "me", from: "x", to: "y", relation: .cite)); let all = try s.db.read { try Store.all($0, .link) { ($0, $1) } }; #expect(all.first { $0.0 == "me" }?.1["proofs"] == nil && all.first { $0.0 == "me" }?.1["by"]?.string == "me" && all.first { $0.0 != "me" }?.1["proofs"]?.array.count == 1)
  }
}
