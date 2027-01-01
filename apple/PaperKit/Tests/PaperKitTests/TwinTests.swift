import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import PaperKit

/// 숫자와 이름이 든 문장들. 번역은 말만 바꾸고 숫자와 이름은 그대로 둔다. 웹 앱의 tests/lib.test.ts와 같은 자료다.
private func body(_ r: Range<Int>, ko: Bool = false, seed: String = "Net", step: Int = 7, part: String = "5", ref: Bool = false) -> [Sentence] { r.enumerated().map { k, i in Sentence(n: k, text: ko ? "\(seed)\(i)은 \(i * step)에서 \(i).\(part)%를 얻는다." : "\(seed)\(i) reaches \(i).\(part)% on \(i * step).", section: "", aside: ref ? .ref : nil) } }
private func doc(_ s: [Sentence], arxiv: String? = nil) -> Document { Document(sentences: s, headings: [], title: "", arxiv: arxiv) }

@Suite struct TwinTests {
  @Test func recognizesATranslationThatCitesAnotherArxivNumber() {
    let l = likeness(doc(body(0..<60, ko: true), arxiv: "2407.21783"), doc(body(0..<60), arxiv: "2502.02732")); #expect(l.isSame && l.isSure && !l.sameNumber)
  }
  @Test func asksAboutPartialTranslationsAndKeepsOtherPapersApart() {
    let half = likeness(doc(body(0..<26, ko: true)), doc(body(0..<60))); #expect(half.isSame && !half.isSure)
    #expect(!likeness(doc(body(0..<60, ko: true), arxiv: "1"), doc(body(0..<60, seed: "Other", step: 1111, part: "25"), arxiv: "1")).isSame)
    #expect(!likeness(doc(body(0..<8, ko: true)), doc(body(0..<200))).isSame && !likeness(doc(body(0..<1)), doc(body(0..<1))).isSame)
  }
  @Test func doesNotNeedReferencesAndPrefersTheBetterMatch() {
    let ko = doc(body(0..<60, ko: true)), full = likeness(ko, doc(body(0..<60) + body(500..<700, ref: true))); #expect(full.isSure && full.score > likeness(ko, doc(body(0..<45))).score)
  }
  /// 글이 든 작은 PDF
  private func pdf(_ lines: [String]) -> Data {
    let d = NSMutableData(), c = CGContext(consumer: CGDataConsumer(data: d)!, mediaBox: nil, nil)!; var page = CGRect(x: 0, y: 0, width: 612, height: 792)
    for p in stride(from: 0, to: lines.count, by: 40) { c.beginPage(mediaBox: &page); for (k, t) in lines[p..<min(p + 40, lines.count)].enumerated() { let l = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, 11, nil)])); c.textPosition = CGPoint(x: 72, y: 720 - Double(k) * 16); CTLineDraw(l, c) }; c.endPage() }
    c.closePDF(); return d as Data
  }
  @Test func picksTheBestPaperInTheLibrary() throws {
    let f = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), s = try Store(folder: f); defer { try? FileManager.default.removeItem(at: f) }
    func add(_ b: [Sentence], _ name: String) throws -> (id: String, twin: String?, sure: Bool) { guard case .added(let p, let t, let sure) = try s.add(pdf(b.map(\.text)), name: name) else { throw CocoaError(.fileReadUnknown) }; return (p, t?.id, sure) }
    // 셋 다 겹치지만 가장 잘 맞는 것은 b다
    let a = try add(body(0..<36), "a.pdf"), b = try add(body(0..<60), "b.pdf"), c = try add(body(20..<60), "c.pdf"); #expect(a.twin == nil && b.twin == nil && c.twin == nil)
    let ko = try add(body(0..<60, ko: true), "b_ko.pdf"); #expect(ko.twin == b.id && ko.sure)
    _ = try s.bundle(ko.id, into: b.id); #expect(try s.library().papers.first { $0.id == b.id }?.langs == [.en, .ko])
    // 이미 번역이 있는 논문은 후보가 아니다
    let again = try add(body(0..<59, ko: true), "b_ko2.pdf"); #expect(again.twin != b.id)
  }
}
