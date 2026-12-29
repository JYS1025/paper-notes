import CoreGraphics
import Foundation
import PDFKit

extension Document {
  /// PDF를 읽어 문장으로 나눈다. 36쪽 논문에 1초쯤 걸리므로 뒤에서 돌린다.
  static func read(_ pdf: PDFDocument) -> (document: Document, text: String, first: String) {
    let pages = PageReader.read(pdf).map(\.page)
    return (readDocument(pages), pages.map(\.text).joined(separator: "\n"), pages.first?.text ?? "")
  }
}

/// PDF 한 편의 글자 자리. 문장이 쪽의 어디에 있는지, 표시가 어느 문장 위에 있는지 찾는다. 화면과 따로 연 PDF라서 뒤에서 써도 된다.
final class TextMap {
  let document: Document
  private let pdf: PDFDocument
  private var cache: [Int: [Glyph?]] = [:]
  init(_ document: Document, _ pdf: PDFDocument) { (self.document, self.pdf) = (document, pdf) }

  /// 저장해 둔 글과 자리가 같도록, 읽을 때와 같은 방법으로 쪽을 다시 읽는다.
  private func glyphs(_ page: Int) -> [Glyph?] {
    if let g = cache[page] { return g }
    let g = pdf.page(at: page).map { PageReader.text($0).1 } ?? []; if cache.count > 40 { cache.removeAll() }; cache[page] = g; return g
  }
  /// 문장이 놓인 줄마다의 상자
  func rects(_ s: Sentence) -> [(page: Int, rect: CGRect)] {
    s.pieces.flatMap { p -> [(page: Int, rect: CGRect)] in
      let all = glyphs(p.page); var out: [CGRect] = []
      for g in all[min(p.start, all.count)..<min(p.end, all.count)] {
        guard let g else { continue }; let r = CGRect(x: g.x, y: g.top, width: g.w, height: g.h)
        // 첨자는 글자 크기가 달라도 같은 줄에 둔다
        if let v = out.last, r.midY > v.minY - 1, r.midY < v.maxY + 1, r.minX > v.minX - 1, r.minX - v.maxX < 4 * max(g.h, 8) { out[out.count - 1] = v.union(r) } else { out.append(r) }
      }
      return out.map { (p.page, $0) }
    }
  }
  /// 표시가 걸친 문장들. 표시의 자리만 보므로 어느 기기에서 칠했는지와 상관없다.
  func sentences(under m: Mark) -> [Int] {
    let all = glyphs(m.page), here = document.sentences.filter { $0.pieces.contains { $0.page == m.page } }; var at: [Int] = []
    switch m.shape {
    case .highlight, .underline, .strikeout, .squiggly:
      for (i, g) in all.enumerated() { if let g, m.rects.contains(where: { g.x + g.w / 2 > $0.minX && g.x + g.w / 2 < $0.maxX && g.top + g.h / 2 > $0.minY && g.top + g.h / 2 < $0.maxY }) { at.append(i) } }
    default:
      // 필기나 메모는 겹친 글을 찾는다. 겹친 글이 없으면 같은 높이의 옆 글을 본다.
      func char(_ x: Double, _ y: Double) -> Int? { all.firstIndex { g in g.map { x >= $0.x - 1 && x <= $0.x + $0.w + 1 && y >= $0.top - 1 && y <= $0.top + $0.h + 1 } ?? false } }
      let b = m.bounds
      at = [(0.5, 0.5), (0, 0.5), (1, 0.5), (0.25, 0), (0.75, 0), (0.25, 1), (0.75, 1)].compactMap { char(b.minX + b.width * $0.0, b.minY + b.height * $0.1) }
      var d = 12.0; while at.isEmpty && d <= 240 { at = [b.minX - d, b.maxX + d].compactMap { char($0, b.midY) }; d += 12 }
    }
    let hit = Set(at)
    let found = here.filter { s in s.pieces.contains { p in p.page == m.page && at.contains { $0 >= p.start && $0 < p.end } } }
    // 옆 문장의 마침표만 스친 것은 뺀다
    let solid = found.count > 1 ? found.filter { s in s.pieces.filter { $0.page == m.page }.reduce(0) { n, p in n + (p.start..<p.end).count { hit.contains($0) } } > 2 } : found
    if !solid.isEmpty || !found.isEmpty { return (solid.isEmpty ? found : solid).map(\.n) }
    let q = norm(m.quote); return q.count < 8 ? [] : here.filter { norm($0.text).contains(q) }.map(\.n)
  }
}

/// 한쪽 PDF에서 보는 자리를 다른 언어 PDF의 같은 자리로 옮긴다. 나란히 볼 때 함께 움직이고, 언어를 바꿀 때 보던 곳에서 이어지게 한다.
public struct Track: Sendable {
  public struct Spot: Sendable, Equatable { public var page: Int, x: Double, y: Double; public init(page: Int, x: Double, y: Double) { (self.page, self.x, self.y) = (page, x, y) } }
  private let anchors: [(from: Spot, to: Spot)]
  public var isEmpty: Bool { anchors.isEmpty }

  public init(_ from: Document, _ to: Document, _ pairs: [Pair], from lang: Lang) {
    var out: [(from: Spot, to: Spot)] = []
    for p in pairs { if let a = p.ids(lang).min().flatMap({ from.sentences[safe: $0] }), let b = p.ids(lang == .en ? .ko : .en).min().flatMap({ to.sentences[safe: $0] }), a.aside == nil || a.aside == .ref, let x = a.pieces.first, let y = b.pieces.first { out.append((Spot(page: x.page, x: x.x, y: x.y), Spot(page: y.page, x: y.x, y: y.y))) } }
    anchors = out.sorted { ($0.from.page, $0.from.y) < ($1.from.page, $1.from.y) }
  }
  /// 쪽의 y 높이에 있는 문장의 짝. x를 주면 그 단에서 찾고, 안 주면 왼쪽 단을 본다.
  public func follow(page: Int, y: Double, x: Double? = nil) -> Spot? {
    guard !anchors.isEmpty else { return nil }
    let here = anchors.filter { $0.from.page == page }
    guard let left = here.map(\.from.x).min() else {
      // 짝이 없는 쪽이면 가까운 앞쪽을 따른다
      let k = anchors.lastIndex { $0.from.page < page }; return anchors[k ?? 0].to
    }
    let edge = x.flatMap { x in here.map(\.from.x).filter { $0 <= x + 6 }.max() } ?? left, column = here.filter { abs($0.from.x - edge) < 60 }
    guard let k = column.lastIndex(where: { $0.from.y <= y }) else { let b = column[0]; return Spot(page: b.to.page, x: b.to.x, y: max(0, b.to.y - (b.from.y - y))) }
    let a = column[k]
    // 두 문장 사이에서는 그만큼만 나아간다
    if let b = column[safe: k + 1], b.from.y > a.from.y, b.to.page == a.to.page, abs(b.to.x - a.to.x) < 60, b.to.y >= a.to.y { return Spot(page: a.to.page, x: a.to.x, y: a.to.y + (b.to.y - a.to.y) * (y - a.from.y) / (b.from.y - a.from.y)) }
    return Spot(page: a.to.page, x: a.to.x, y: a.to.y + min(y - a.from.y, 40))
  }
}
