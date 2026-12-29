import Foundation

/// 한 문장이 놓인 쪽과 그 쪽 글자열에서의 자리(UTF-16). x와 y는 첫 줄이 시작하는 자리다.
public struct Piece: Codable, Sendable, Hashable {
  public var page: Int, start: Int, end: Int, x: Double, y: Double
  public init(page: Int, start: Int, end: Int, x: Double = 0, y: Double = 0) { (self.page, self.start, self.end, self.x, self.y) = (page, start, end, x, y) }
}
public struct Sentence: Codable, Sendable, Equatable {
  /// 본문의 흐름에 끼지 않는 글. 그림과 표의 설명, 각주, 참고문헌, 표와 그림 안의 글자
  public enum Aside: String, Codable, Sendable { case caption, note, ref, float }
  /// 파일 안에서의 순서. 짝과 노트에 쓴다.
  public var n: Int, text: String, /** 이 문장이 속한 절 제목 */ section: String, /** 그림이나 쪽을 건너 이어지면 여럿이다 */ pieces: [Piece], aside: Aside?
  public var page: Int { pieces[0].page }
  public init(n: Int, text: String, section: String, pieces: [Piece] = [Piece(page: 0, start: 0, end: 0)], aside: Aside? = nil) { (self.n, self.text, self.section, self.pieces, self.aside) = (n, text, section, pieces, aside) }
}
/// PDF 한 편에서 읽은 글. 웹 앱의 src/lib/sentences.ts와 같은 규칙으로 나눈다.
public struct Document: Codable, Sendable, Equatable {
  /// 나누는 규칙이 바뀌면 올린다. 저장해 둔 것이 옛 판이면 다시 읽는다.
  public static let version = 1
  public var sentences: [Sentence], headings: [Heading], title: String, arxiv: String?
  /// 이 범위에 걸친 문장들
  public func sentences(on page: Int, _ start: Int, _ end: Int) -> [Sentence] { sentences.filter { $0.pieces.contains { $0.page == page && $0.start < end && $0.end > start } } }
}

private let abbreviation = Rx(#"(?:(?<![A-Za-z0-9_])(?:et al|e\.g|i\.e|cf|vs|etc|resp|approx|Fig|Figs|Eq|Eqs|Sec|Secs|Tab|Ref|Refs|App|Alg|Thm|Def|Dr|Prof|Mr|Ms|St|No|Vol|pp|al|w\.r\.t|a\.k\.a|i\.i\.d)|(?<![A-Za-z0-9_])[A-Z])\.\z"#)
/// "Fig. 1."은 뒤의 설명과 한 문장으로 둔다
private let label = Rx(#"^\s*(?:fig(?:ure|\.)?|table|algorithm|listing|그림|표|알고리즘)\s*[A-Z]?\.?[0-9IVX]+\.\z"#, i: true), ordinal = Rx(#"^\s*[0-9]{1,2}\.\z"#)
/// "Appendix A. While …"처럼 대문자 하나로 끝나는 문장. 이름 머리글자("J. Smith")와 구별한다.
private let starter = Rx(#"^\s+(?:The|This|These|That|Those|We|It|Its|In|While|However|For|As|When|Our|To|If|On|An?|Since|Then|There|Note|Here|Thus|Each|Both|And|But|By|With|From|Finally|Moreover|Although|After|One|All|They|At|Under|Therefore|Furthermore|Additionally|Similarly)\s"#)
private let initial = Rx(#"(?:^|[\s∂∆(])[A-Z]\.\z"#), markAfter = Rx(#"^[0-9]{1,2}(?=\s)"#), threeLower = Rx(#"\p{Ll}{3}\z"#), tightNext = Rx(#"^[A-Z][a-z]*\s\p{Ll}"#)

/// 문장이 끝나는 자리들
private func stops(_ text: String) -> [Int] {
  let u = Array(text.utf16), marks = Set(".!?。".utf16), quotes = Set("\"'”’)]".utf16); var out: [Int] = [], from = 0, i = -1
  func space(_ c: UInt16) -> Bool { c == 32 || (9...13).contains(c) || c == 0xA0 || c == 0x3000 || (0x2000...0x200A).contains(c) || c == 0x2028 || c == 0x2029 || c == 0x202F }
  while i + 1 < u.count {
    i += 1
    guard marks.contains(u[i]) else { continue }
    var j = i + 1; while j < u.count, quotes.contains(u[j]) { j += 1 }
    // 문장 끝에 붙은 각주 번호
    if i > 0, (97...122).contains(u[i - 1]) || (0xAC00...0xD7A3).contains(u[i - 1]) || u[i - 1] == 41 || u[i - 1] == 93, let m = markAfter.first(text.cut(j, j + 4)) { j += m.range.length }
    // 마침표 뒤에 빈칸이 빠진 자리 ("updates.A simple")
    let tight = u[i] == 46 && j == i + 1 && threeLower.test(text.cut(i - 3, i)) && tightNext.test(text.cut(j, j + 16))
    if j < u.count && !space(u[j]) && !tight { continue }
    // "1. First"의 번호와 그림 이름은 뒤의 문장에 붙여 둔다
    if j - from < 40, label.test(text.cut(from, j)) || ordinal.test(text.cut(from, j)) { continue }
    if u[i] == 46, abbreviation.test(text.cut(max(from, i - 12), i + 1)), !(initial.test(text.cut(max(from, i - 2), i + 1)) && starter.test(text.cut(j, j + 16))) { continue }
    var k = j; while k < u.count, space(u[k]) { k += 1 }
    if k < u.count, (97...122).contains(u[k]) || u[k] == 44 || u[k] == 59 || u[k] == 41 { continue }
    out.append(j); from = j; i = j - 1
  }
  return out
}

private let hyphenEnd = Rx(#"\p{L}-\z"#), lowerStart = Rx(#"^\p{Ll}"#), noteMark = Rx(#"^(?:[0-9]{1,2}|[*∗†‡§¶♯]+)\s*(?=[\p{Lu}가-힣“"]|https?:)"#), equationNo = Rx(#"\(([0-9]{1,3}[a-z]?|[A-Z]\.?[0-9]{1,2})\)"#), equationEnd = Rx(#"\.\s*(?:\([A-Za-z0-9_.]+\))?\s*\z"#), koreanText = Rx("[가-힣]{2}.*[가-힣]{2}")

func readDocument(_ pages: [PageText]) -> Document {
  let words = Words(pages.map(\.text)), (rows, title, heads) = readLayout(pages, words), korean = koreanText.test(pages.map(\.text).joined(separator: " ").cut(0, 3000))
  let raw = pages.map { $0.text as NSString }
  var found: [Sentence] = []

  /// 이어지는 줄들을 문장으로 나누고, 문장마다 원래 글자열의 자리를 남긴다.
  func cut(_ list: [(row: Line, text: String)], _ aside: Sentence.Aside? = nil, whole: Bool = false) {
    guard let head = list.first else { return }
    var joined = "", at: [Int] = [], sizes: [Int] = [], total = 0
    for (i, l) in list.enumerated() {
      at.append(total)
      // 단이나 쪽이 바뀌며 갈라진 단어: 같은 길이의 잇는 표시로 바꾸면 flow가 붙인다
      let t = hyphenEnd.test(l.text) && lowerStart.test(list[safe: i + 1]?.text ?? "") ? String(l.text.dropLast()) + "\u{ad}" : l.text
      joined += t + "\n"; sizes.append(l.text.size); total += t.size + 1
    }
    let u = joined as NSString; var a = 0
    func blank(_ i: Int) -> Bool { Unicode.Scalar(u.character(at: i)).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false }
    for b in (whole ? [] : stops(joined)) + [u.length] {
      var s = a, e = b; a = b
      while s < e, blank(s) { s += 1 }
      while e > s, blank(e - 1) { e -= 1 }
      if e - s < 2 { continue }
      var parts: [Piece] = []
      for (i, l) in list.enumerated() {
        let lo = max(s, at[i]), hi = min(e, at[i] + sizes[i]); if lo >= hi { continue }
        // 수식은 글 대신 번호를 보여 주므로 줄 전체를 자리로 쓴다
        let r = l.row, own = l.text == r.text, p = Piece(page: r.page, start: own ? r.box.start + lo - at[i] : r.box.start, end: own ? r.box.start + hi - at[i] : r.box.end, x: r.x, y: r.y)
        if let q = parts.last, q.page == p.page, p.start >= q.end, raw[p.page].substring(with: NSRange(location: q.end, length: p.start - q.end)).trimmed.isEmpty { parts[parts.count - 1].end = p.end } else { parts.append(p) }
      }
      let piece = u.substring(with: NSRange(location: s, length: e - s)), text = flow(aside == .note ? noteMark.replace(piece, "") : piece, words)
      if !parts.isEmpty && text.size > 1 { found.append(Sentence(n: 0, text: text, section: head.row.section, pieces: parts, aside: aside)) }
    }
  }

  var body: [(row: Line, text: String)] = [], side: [Line] = []
  func flushBody() { cut(body); body = [] }
  func flushSide() {
    if let aside = side.first?.role.aside { if aside == .ref { for g in entries(side) { cut(g.map { ($0, $0.text) }, .ref, whole: true) } } else { cut(side.map { ($0, $0.text) }, aside, whole: aside == .float) } }
    side = []
  }
  for (i, row) in rows.enumerated() {
    switch row.role {
    case .skip, .front: continue
    case .head: flushSide(); flushBody()
    case .math:
      if !row.cut { continue }
      var k = i; while let n = rows[safe: k + 1], n.role == .math, !n.cut { k += 1 }
      let run = rows[i...k], all = run.map(\.text).joined(separator: " "), no = equationNo.all(all).last?[1]
      let box = Line(row.box, page: row.page, text: row.text); box.role = .math; box.section = row.section; box.box.end = run.last!.box.end
      body.append((box, "[\(korean ? "식" : "Eq.")\(no.map { " " + $0 } ?? "")]\(equationEnd.test(all) ? "." : "")"))
    case .body: flushSide(); if row.cut { flushBody() }; body.append((row, row.text))
    case .caption, .note, .ref, .float: if !side.isEmpty && (row.cut || side[0].role != row.role) { flushSide() }; side.append(row)
    }
  }
  flushSide(); flushBody()
  // 같은 자리면 찾은 차례를 지킨다
  let order = found.enumerated().sorted { ($0.element.page, $0.element.pieces[0].start, $0.offset) < ($1.element.page, $1.element.pieces[0].start, $1.offset) }.map(\.element)
  return Document(sentences: order.enumerated().map { n, s in var s = s; s.n = n; return s }, headings: heads, title: title, arxiv: arxivID(pages.map(\.text).joined(separator: "\n")))
}

private let entry = Rx(#"^\s*(?:\[[^\]\s]{1,14}\]|[0-9]{1,3}\.\s)"#)
/// 참고문헌을 항목마다 묶는다: 번호가 있으면 번호로, 없으면 내어쓰기로
private func entries(_ rows: [Line]) -> [[Line]] {
  let numbered = Double(rows.count { entry.test($0.text) }) >= max(1, Double(rows.count) / 12)
  // 단마다 가장 왼쪽 자리를 찾는다
  func column(_ r: Line) -> Int { r.page * 1000 + Int((r.x / 120 + 0.5).rounded(.down)) }
  let lefts = rows.reduce(into: [Int: Double]()) { $0[column($1)] = min($0[column($1)] ?? .infinity, $1.x) }, hanging = rows.contains { $0.x - lefts[column($0)]! > 5 }
  var out: [[Line]] = []
  for (i, r) in rows.enumerated() {
    let fresh = numbered ? entry.test(r.text) : hanging ? r.x - lefts[column(r)]! <= 3 : ended(i > 0 ? rows[i - 1].text : ".")
    if fresh || out.isEmpty { out.append([r]) } else { out[out.count - 1].append(r) }
  }
  return out
}
