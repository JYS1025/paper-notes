import Foundation

/// 쪽의 글자열과 줄마다의 자리. 자리는 PDF 점 단위이고 y는 위에서부터 잰다. 글자열의 자리는 UTF-16으로 센다.
struct PageText: Codable, Sendable {
  struct Tail: Codable, Sendable, Equatable { var x, y, w: Double }
  struct Line: Codable, Sendable {
    var start, end: Int; var x, y, w, h: Double
    /// 하이픈으로 이어진 줄은 두 줄에 걸친다. 그 마지막 줄의 자리
    var tail: Tail
    /// 문단 앞의 굵은 소제목이 끝나는 자리. 뒤의 빈칸이 넓어서 알 수 있다.
    var lead: Int?
  }
  var text: String, width, height: Double, lines: [Line]
}

/// 절 제목. depth는 0부터
public struct Heading: Codable, Sendable, Equatable { public var title: String, depth: Int, page: Int, y: Double }

/// 쪽을 이루는 줄 하나와 그 쓰임. 웹 앱의 src/lib/layout.ts와 같은 규칙으로 정한다.
final class Line {
  enum Role { case body, head, math, front, skip, caption, note, ref, float
    var aside: Sentence.Aside? { switch self { case .caption: .caption; case .note: .note; case .ref: .ref; case .float: .float; default: nil } }
  }
  var box: PageText.Line, page: Int, text: String, role = Role.body, section = "", /** 여기서 새 덩어리가 시작한다 */ cut = false
  init(_ box: PageText.Line, page: Int, text: String) { (self.box, self.page, self.text) = (box, page, text) }
  /// 앞부분을 떼어 새 줄로 만든다
  func head(until end: Int, _ text: String, _ role: Role, _ section: String, cut: Bool) -> Line { let l = Line(box, page: page, text: text); l.box.end = end; l.role = role; l.section = section; l.cut = cut; return l }
  var x: Double { box.x }; var y: Double { box.y }; var w: Double { box.w }; var h: Double { box.h }; var tail: PageText.Tail { box.tail }
}

private let math = Rx(#"[=≤≥≈≡≪≫∈∉⊂⊆∪∩∑∏∫√∞→←↦∇∂×⊙⊗⊤∥‖|<>+∼∝α-ωΓΔΘΛΣΦΨΩ\x{1d400}-\x{1d7ff}]"#)
private let function = Rx(#"^(?:min|max|log|exp|arg|lim|sup|inf|sin|cos|tanh|softmax|det|diag|tr|if|otherwise|argmin|argmax|s\.t\.)[,.]?\z"#)
private let caption = Rx(#"^(?:fig(?:ure|\.)?|table|algorithm|listing|그림|표|알고리즘)\s*(?:[A-Z]?\.?[0-9]+|[IVX]+)\s*(?:[.:|]|\z)"#, i: true)
private let note = Rx(#"^(?:[0-9]{1,2}|[*∗†‡§¶♯]+)\s*[\p{L}(“"]"#)
private let abstract = Rx(#"^(abstract|초록|요약|index terms|keywords|key words|핵심어|주제어)\s*(?:[—–:.\-]+\s*(?=\S)|\z)"#, i: true)
private let references = Rx(#"^(?:(?:[0-9]{1,2}|[IVX]+)\.?\s+)?(?:references|bibliography|literature cited|참고\s?문헌)\z"#, i: true)
private let runin = Rx(#"^((?:[0-9]{1,2}|[A-Z])(?:\.[0-9]{1,2})+\.?\s+[A-Z가-힣][^.]{2,70})\.\s+(?=\S)"#)
private let bullet = Rx(#"^(?:[•◦▪‣∙]|\(?(?:[0-9]{1,2}|[a-z]|[ivx]{1,4})\)|[0-9]{1,2}\.)\s"#)
private let closing = Rx(#"[.!?:。][)\]”"’']*(?:[0-9]{1,2})?\z"#)
func ended(_ t: String) -> Bool { closing.test(t.trimmed) }

private let latin = Rx(#"^[(\["“‘']*[a-z]+(?:[\-'’/][a-z]+)*[)\]"”’'.,;:!?]*[0-9]{0,2}\z"#), hangul = Rx("[가-힣]{2,}|[가-힣]\\z"), figure = Rx(#"^[(+±−–\-]*[0-9][0-9.,%×]*[)a-z%*†‡]*(?:±[0-9.]+)?\z"#)
/// 문장을 이루는 낱말의 비율. 표와 수식, 그림 속 글자는 낮다.
private func words(_ text: String) -> (all: Int, good: Int) {
  let l = text.pieces.map(String.init)
  return (l.count, l.count { ($0.size > 1 && latin.test($0) && !function.test($0)) || hangul.test($0) })
}
/// 숫자가 줄줄이 있는 표의 줄
private func figures(_ text: String) -> Bool { let l = text.pieces.map(String.init), n = l.count { figure.test($0) }; return n >= 4 && Double(n) / Double(l.count) >= 0.35 }
private func prose(_ text: String) -> Bool { let (all, good) = words(text), r = Double(good) / Double(max(1, all)); return all >= 5 ? r >= 0.45 : all >= 3 && r >= 0.6 }

private let romanNo = Rx(#"^([IVX]{1,5})\.\s"#), anyNo = Rx(#"^([0-9]{1,2}|[A-Z])((?:\.[0-9]{1,2})*)\.?\s"#)
/// 절 번호가 차례대로 오는지 본다. 그림이나 표 안의 "2 OOD: 3" 같은 글을 제목으로 보지 않기 위해서다.
private struct Numbering {
  let roman: Bool
  var top = 0, letter = 0, sub: [Int] = [], inLetters = false
  init(roman: Bool) { self.roman = roman }
  private func next(_ n: Int, _ was: Int, _ slack: Int = 2) -> Bool { n > was && n <= was + slack }
  private func value(_ s: String) -> Int { let v: [Character: Int] = ["I": 1, "V": 5, "X": 10], a = Array(s); return a.indices.reduce(0) { n, i in let c = v[a[i]]!, w = i + 1 < a.count ? v[a[i + 1]]! : 0; return n + (c < w ? -c : c) } }
  /// 맞는 번호면 깊이를, 아니면 nil을 준다.
  mutating func depth(_ title: String, _ appendix: Bool) -> Int? {
    if roman, let r = romanNo.first(title), next(value(r[1]), top) { top = value(r[1]); letter = 0; return 0 }
    guard let m = anyNo.first(title) else { return nil }
    let isLetter = m[1].first!.isLetter, n = isLetter ? Int(m[1].utf16.first!) - 64 : Int(m[1])!, rest = m[2].split(separator: ".").map { Int($0)! }
    if roman && isLetter { if !rest.isEmpty || !next(n, letter) { return nil }; letter = n; return 1 }
    if isLetter && !appendix { return nil }
    if rest.isEmpty {
      if !next(n, isLetter ? letter : top) { return nil }
      if isLetter { letter = n } else { top = n }
      inLetters = isLetter; sub = []; return 0
    }
    let was = isLetter ? letter : top, same = n == was && inLetters == isLetter
    if !same && !next(n, was, 1) { return nil }
    let before = same ? sub : []
    for i in rest.indices { let p = before[safe: i] ?? 0; if rest[i] == p && i < rest.count - 1 { continue }; if !next(rest[i], p, 3) { return nil }; break }
    if isLetter { letter = n } else { top = n }
    inLetters = isLetter; sub = rest; return rest.count
  }
}

private func median(_ list: [(Double, Int)]) -> Double {
  let s = list.sorted { $0.0 < $1.0 }, half = Double(s.reduce(0) { $0 + $1.1 }) / 2; var sum = 0
  for (v, w) in s { sum += w; if Double(sum) >= half { return v } }
  return 0
}
private func sameLine(_ a: PageText.Line, _ b: PageText.Line) -> Bool { abs(a.tail.y + a.h / 2 - b.y - b.h / 2) < 0.75 * max(a.h, b.h) }

/// 첨자 때문에 잘린 줄을 다시 잇는다.
private func join(_ page: PageText, _ index: Int) -> [Line] {
  var out: [Line] = []
  for l in page.lines {
    if let last = out.last, l.h > 0 {
      let p = last.box, right = p.tail.x + p.tail.w
      // 분수의 분모나 겹친 첨자는 앞 글자 바로 아래에 놓인다
      if l.h < 0.85 * p.h && l.w < 3 * p.h && abs(l.y - p.tail.y) < 1.2 * p.h && l.x >= right - l.w - 6 && l.x - right < p.h {
        let wider = max(p.tail.w, l.x + l.w - p.tail.x)
        if p.tail.y == p.y { last.box.w = wider }
        last.box.end = l.end; last.box.tail.w = wider; last.text = page.text.cut(p.start, l.end); continue
      }
      if sameLine(p, l) && l.x >= right - 3 && l.x - right < 1.2 * max(l.h, p.h) {
        let big = l.end - l.start > p.end - p.start, single = p.tail.y == p.y, y = big && single ? l.y : p.y, w = single ? l.x + l.w - p.x : p.w
        var tail = l.tail.y == l.y ? PageText.Tail(x: p.tail.x, y: big ? l.y : p.tail.y, w: l.x + l.w - p.tail.x) : l.tail
        if single && l.tail.y == l.y { tail.y = y }
        last.box = .init(start: p.start, end: l.end, x: p.x, y: y, w: w, h: big ? l.h : p.h, tail: tail, lead: p.lead); last.text = page.text.cut(p.start, l.end); continue
      }
    }
    out.append(Line(l, page: index, text: page.text.cut(l.start, l.end)))
  }
  return out
}

private let digitsRun = Rx("[0-9]+"), twoLetters = Rx(#"\p{L}{2}"#), pageNo = Rx(#"^(?:page\s*)?[\-–\s]*[0-9]{1,4}(?:\s*(?:of|/)\s*[0-9]+)?[\-–\s]*\z"#, i: true), arxiv = Rx(#"^arXiv:\S+\s+\["#), bare = Rx(#"^[0-9]{1,4}\z"#)
/// 모든 쪽에 되풀이되는 머리글과 바닥글, 쪽 번호, 줄 번호를 뺀다.
private func furniture(_ rows: [Line], _ pages: [PageText], _ left: Double) {
  var seen: [String: Set<Int>] = [:]
  func key(_ r: Line) -> String { squeeze(digitsRun.replace(r.text, "#")) }
  func edge(_ r: Line) -> Bool { r.y + r.h < pages[r.page].height * 0.11 || r.y > pages[r.page].height * 0.89 }
  for r in rows where edge(r) && twoLetters.test(r.text) { seen[key(r), default: []].insert(r.page) }
  for r in rows {
    let t = r.text.trimmed
    if (edge(r) && (seen[key(r)]?.count ?? 0 > 1 || pageNo.test(t))) || arxiv.test(t) || (bare.test(t) && r.x + r.w < left - 2) { r.role = .skip }
  }
}

private let firstHead = Rx(#"^(?:1|I)\.?\s"#), threeLetters = Rx(#"\p{L}{3}"#), arabic = Rx(#"^([0-9]{1,2})\.?\s"#), lower = Rx(#"^\p{Ll}"#), colon = Rx(#"[.:?!]\z"#), lowerWord = Rx("^[a-z]{2}"), finish = Rx(#"[:.!?]\z"#), semi = Rx(#"[.!?:;]\z"#)
private let dotted = Rx(#"^[0-9]{1,2}\.[0-9]"#), capital = Rx("^[A-Z가-힣]"), weak = Rx(#"[.,;:]\z"#), numberedHead = Rx(#"^(?:[0-9]{1,2}|[A-Z]|[IVX]{1,5}(?=\.))(?:\.[0-9]{1,2})*\.?\s"#), appendixWord = Rx("^(?:appendix|부록)", i: true), algorithm = Rx("^(?:algorithm|알고리즘)", i: true)
private let entryMark = Rx(#"^(?:\[[^\]\s]{1,14}\]|[0-9]{1,3}\.\s)"#), stopWord = Rx(#"[.)\]]\z"#), risky = Rx(#"^[A-Z][.\s]"#), bracket = Rx(#"[)\]”"’]\z"#), plainNo = Rx(#"^(?:[0-9]{1,2}|[A-Z])((?:\.[0-9]{1,2})*)"#)

func readLayout(_ pages: [PageText], _ vocabulary: Words?) -> (rows: [Line], title: String, heads: [Heading]) {
  var rows = pages.indices.flatMap { join(pages[$0], $0) }
  if !rows.contains(where: { $0.h > 0 }) { return plain(rows) }
  func size(_ r: Line) -> Int { r.box.end - r.box.start }
  let texty = rows.filter { size($0) >= 25 && prose($0.text) }
  var body = median(texty.map { ($0.h, size($0)) }); if body == 0 { body = median(rows.map { ($0.h, size($0)) }) }
  let main = texty.filter { abs($0.h - body) < 0.08 * body }, isMain = Set(main.map(ObjectIdentifier.init))
  let width = median(main.map { ($0.w, size($0)) })
  // JavaScript의 Math.round처럼 반은 위로 올린다
  var lefts: [Double] = []; for r in main where abs(r.w - width) < 0.06 * width { let x = (r.x + 0.5).rounded(.down); if !lefts.contains(x) { lefts.append(x) } }
  func atLeft(_ r: Line) -> Bool { lefts.contains { abs($0 - r.x) <= 2.5 } }
  furniture(rows, pages, lefts.min() ?? .infinity)
  let live = rows.filter { $0.role != .skip }
  var steps: [(Double, Int)] = []
  for (p, r) in zip(live, live.dropFirst()) where p.page == r.page && isMain.contains(ObjectIdentifier(r)) && isMain.contains(ObjectIdentifier(p)) && r.y > p.tail.y { steps.append((r.y - p.tail.y, 1)) }
  var pitch = median(steps); if pitch == 0 { pitch = body * 1.35 }
  func below(_ p: Line?, _ r: Line) -> Bool { guard let p, p.page == r.page else { return false }; return r.y > p.tail.y && r.y - p.tail.y <= pitch * 1.28 && r.x < p.tail.x + p.tail.w && p.tail.x < r.x + r.w }

  // 제목은 첫 쪽에서 가장 큰 글씨다
  let first = live.filter { $0.page == 0 }
  let start = first.indices.first { i in
    let r = first[i]
    return abstract.test(r.text.trimmed) || (firstHead.test(r.text) && isHeading(r.text)) || (i > 0 && r.w > 0.9 * width && r.h < 1.1 * body && prose(r.text) && i + 1 < first.count && prose(first[i + 1].text) && below(r, first[i + 1]))
  }
  let top = first.prefix(start ?? 12).filter { threeLetters.test($0.text) && $0.y < pages[0].height * 0.6 }, biggest = top.map(\.h).max() ?? 0
  var run: [Line] = []
  if biggest > 1.18 * body, let from = top.first(where: { $0.h > 0.93 * biggest }).flatMap({ b in live.firstIndex { $0 === b } }) {
    var i = from; while i < live.count, live[i].page == 0, live[i].h > 0.9 * biggest, run.count < 6 { run.append(live[i]); i += 1 }
  }
  let title = flow(run.map(\.text).joined(separator: "\n"), vocabulary)
  if let start, start > 0 { first.prefix(start).forEach { $0.role = .front } } else { run.forEach { $0.role = .front } }

  let spotted = live.filter { isHeading($0.text) && $0.h > 0.95 * body }
  func many(_ re: Rx) -> Bool { Set(spotted.compactMap { re.first($0.text.trimmed)?[1] }.filter { !$0.isEmpty }).count >= 3 }
  let roman = many(romanNo) && !many(arabic), numbered = roman || many(arabic); var numbering = Numbering(roman: roman)
  var heads: [Heading] = [], appendix = false, topSize = 0.0, marks = 0, section = "", refs = false
  var prev: Line?
  /// 마지막 본문 줄. 문장이 그림이나 쪽을 건너 이어지는지 본다.
  var last: Line?
  func head(_ title: String, _ r: Line, _ depth: Int) { section = title; if heads.last?.title != title { heads.append(Heading(title: title, depth: depth, page: r.page, y: r.y)) } }
  func text(_ r: Line, _ a: Int, _ b: Int) -> String { pages[r.page].text.cut(a, b) }
  func insert(_ l: Line, before r: Line) { rows.insert(l, at: rows.firstIndex { $0 === r }!) }
  func add(_ r: Line, _ role: Line.Role, _ cut: Bool = false) {
    var cut = cut
    if role == .body, let lead = r.box.lead, !lower.test(text(r, lead, r.box.end)), last == nil || last !== prev || ended(last!.text), !colon.test(text(r, r.box.start, lead).trimmed) {
      // 문단 앞의 굵은 소제목은 뒤의 문장과 떼어 놓는다
      insert(r.head(until: lead, text(r, r.box.start, lead), .body, section, cut: true), before: r)
      r.box.start = lead; r.text = text(r, lead, r.box.end); cut = true
    }
    r.role = role; r.section = section; r.cut = cut; prev = r; if role == .body { last = r }
  }
  /// 바로 앞 본문과 사이가 벌어진 새 문단. "다음 세 가지를 쓴다:" 뒤의 소제목이 앞 문장에 붙지 않게 한다.
  func apart(_ r: Line) -> Bool { guard let last, prev === last, last.page == r.page, r.y > last.tail.y, !below(last, r) else { return false }; return !lowerWord.test(r.text.trimmed) && finish.test(last.text.trimmed) }
  /// 줄 앞부분을 제목으로 떼고 나머지를 본문으로 둔다
  func split(_ r: Line, _ matched: Int) {
    let lead = (r.text as NSString).rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted).location, rest = (lead == NSNotFound ? -1 : lead) + matched
    insert(r.head(until: r.box.start + rest, r.text.cut(0, rest), .head, section, cut: r.cut), before: r)
    r.box.start += rest; r.text = r.text.cut(rest); add(r, .body, true)
  }
  let todo = live.filter { $0.role == .body }

  var i = -1
  while i + 1 < todo.count {
    i += 1
    let r = todo[i], t = r.text.trimmed, next = todo[safe: i + 1], up = prev?.page == r.page ? prev : nil
    let gap = !below(up, r) || r.y - up!.tail.y > pitch * 1.12 || up!.role != .body

    if let lead = abstract.first(t) {
      head(lead[1].prefix(1).uppercased() + lead[1].dropFirst().lowercased(), r, 0); refs = false; last = nil
      if lead[0].size >= t.size { add(r, .head) } else { split(r, lead[0].size) }
      continue
    }
    if !refs, gap, let inline = runin.first(t), !math.test(inline[1]), let deep = numbering.depth(inline[1], appendix) { head(flow(inline[1], vocabulary), r, deep); split(r, inline[0].size); continue }
    if gap && !math.test(t) && r.h > (dotted.test(t) ? 0.8 : 0.88) * body && (last == nil || r.h > 1.06 * body || ended(last!.text) || last!.page != r.page || !below(last, r)) {
      let known = isHeading(t) && (r.h > 1.06 * body || !t.contains(","))
      let alike = topSize > 0 && abs(r.h - topSize) < 0.03 * topSize
      let large = r.h > 1.1 * body && r.h < 2.2 * body && t.size <= 90 && capital.test(t) && !weak.test(t) && next.map { $0.page == r.page && $0.y > r.y && $0.y - r.tail.y < 4 * body && (prose($0.text) || isHeading($0.text)) } == true && (!numbered || (atLeft(r) && alike))
      let digits = numberedHead.test(t), open = refs ? (known && (r.h > 1.05 * (up?.h ?? body) || r.h > 1.05 * body || appendixWord.test(t))) || large : known || large
      if let depth = !open ? nil : digits ? numbering.depth(t, appendix || (r.h > 1.06 * body && alike)) : 0 {
        if digits && depth == 0 { topSize = r.h }
        var parts = [r]
        while let n = todo[safe: i + 1], r.h > 1.06 * body, abs(n.h - r.h) < 0.04 * r.h, below(parts.last, n), abs(n.x - r.x) < 4 * body || abs(n.x + n.w / 2 - r.x - r.w / 2) < body, !isHeading(n.text) { i += 1; parts.append(n) }
        head(flow(parts.map(\.text).joined(separator: "\n"), vocabulary), r, depth); refs = references.test(section); appendix = appendix || refs || appendixWord.test(section); last = nil
        for x in parts { add(x, .head) }
        continue
      }
    }
    if caption.test(t) && (gap || (ended(up!.text) && up!.h > r.h)) {
      add(r, .caption, true); var text = t
      while let n = todo[safe: i + 1], abs(n.h - r.h) < 0.07 * r.h, below(todo[i], n), !(ended(text) && !prose(n.text)), !caption.test(n.text) { i += 1; text = n.text; add(n, .caption) }
      // 알고리즘은 설명 뒤에 붙은 줄이 모두 한 덩어리다
      if algorithm.test(t) { var k = 0; while let n = todo[safe: i + 1], below(todo[i], n) { i += 1; add(n, .float, k == 0); k += 1 } }
      continue
    }
    if r.h < 0.93 * body && !refs && lefts.contains(where: { r.x > $0 - 4 && r.x < $0 + 30 }) && r.y > pages[r.page].height * (note.test(t) ? 0.45 : 0.8) && !(up?.role == .body && below(up, r) && abs(up!.h - r.h) < 0.05 * r.h) && (note.test(t) || (r.page == 0 && prose(t))) {
      add(r, .note, true)
      while let n = todo[safe: i + 1], n.h < 0.93 * body, below(todo[i], n) { i += 1; add(n, .note, note.test(n.text.trimmed) && ended(todo[i - 1].text)) }
      continue
    }
    if refs {
      // 참고문헌 뒤쪽에 놓인 그림과 표
      let entry = entryMark.test(t); if entry { marks += 1 }
      let stray = !entry && (marks > 1 ? (up != nil ? up!.role != .ref || (!below(up, r) && ended(up!.text)) : ended(prev?.text ?? "")) : !atLeft(r) && (up != nil ? up!.role == .float || (!below(up, r) && ended(up!.text)) : t.size < 20))
      if stray { add(r, .float, !below(up, r)) } else { add(r, .ref) }
      continue
    }

    let good = words(t).good, small = r.h < 0.93 * body, beside = last.map { sameLine($0.box, r.box) && $0.page == r.page && r.x >= $0.tail.x + $0.tail.w - 4 && r.x - $0.tail.x - $0.tail.w < 3 * body } ?? false
    let follows = last.map { l in (up === l || up?.role == .math) && below(l, r) && abs(r.x - l.tail.x) < 4 * body } ?? false
    // 제곱근, 분수, 첨자 때문에 떨어져 나온 같은 줄의 나머지
    if beside { add(r, .body); continue }
    if follows && !small && atLeft(r) && !figures(t) && !ended(last!.text) { add(r, .body); continue }
    if follows && small && r.h > 0.75 * body && good > 0 && !ended(last!.text) && !figures(t) { add(r, .body); continue }
    if small {
      // 작은 글씨 문단: 앞이 끝난 뒤 세 줄 넘게 이어지면 본문으로 본다 (초록, 인용문)
      var n = 0
      while let x = todo[safe: i + n], abs(x.h - r.h) < 0.05 * r.h, prose(x.text), n == 0 || below(todo[i + n - 1], x) { n += 1 }
      let quiet = (follows && abs(last!.h - r.h) < 0.06 * r.h && good > 0) || (n >= 3 && r.w > 0.8 * width && (last == nil || ended(last!.text)))
      if quiet { add(r, .body, bullet.test(t)); continue }
      if !math.test(t) || prose(t) { add(r, .float, !below(up, r) || up?.role != .float); continue }
    }
    if r.h < 1.3 * body && !small && (prose(t) || (atLeft(r) && good > 0 && r.w > 0.5 * width && !figures(t) && r.box.lead == nil) || (follows && !math.test(t) && (good > 0 || stopWord.test(t))) || (atLeft(r) && good > 0 && up?.role == .math)) {
      add(r, .body, apart(r) || (bullet.test(t) && (last == nil || semi.test(last!.text.trimmed)))); continue
    }

    // 문장이 아닌 줄의 묶음: 본문 줄 사이면 수식, 아니면 표나 그림 속 글자
    func loose(_ x: Line) -> Bool {
      !prose(x.text) && !caption.test(x.text.trimmed) && !isHeading(x.text) && !(atLeft(x) && words(x.text).good > 0 && x.w > 0.5 * width && !figures(x.text) && x.box.lead == nil)
        && !(last.map { $0.page == x.page && sameLine($0.box, x.box) && x.x >= $0.tail.x + $0.tail.w - 4 } ?? false)
    }
    var j = i
    while let n = todo[safe: j + 1], n.page == r.page, loose(n), abs(n.y - todo[j].tail.y) < 5 * body { j += 1 }
    let group = todo[i...j], after = todo[safe: j + 1]
    if let last, let after, last.page == r.page, after.page == r.page, sameLine(last.box, after.box), after.x > last.x { for x in group { add(x, .body) } }
    else if let last, last.page == r.page, up?.role == .body, group.contains(where: { math.test($0.text) }), !(after.map { caption.test($0.text.trimmed) } ?? false) { for (k, x) in group.enumerated() { add(x, .math, k == 0) } }
    else { for (k, x) in group.enumerated() { add(x, .float, k == 0) } }
    i = j
  }
  return (rows, title, heads)
}

/// 자리를 모를 때는 줄의 모양만으로 제목을 가린다.
private func plain(_ rows: [Line]) -> (rows: [Line], title: String, heads: [Heading]) {
  var section = "", refs = false, before = "", heads: [Heading] = []
  for r in rows {
    let t = r.text.trimmed, risk = risky.test(t) || t.size > 48
    if isHeading(t) && (!risk || before.isEmpty || ended(before) || bracket.test(before) || isHeading(before)) {
      section = squeeze(t); refs = references.test(section); r.role = .head
      heads.append(Heading(title: section, depth: plainNo.first(section).map { $0[1].split(separator: ".").count } ?? 0, page: r.page, y: 0))
    } else if refs { r.role = .ref }
    r.section = section; before = t
  }
  return (rows, "", heads)
}
