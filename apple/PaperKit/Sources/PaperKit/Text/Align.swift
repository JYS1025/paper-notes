import Foundation

/// 원문과 번역 문장의 짝. 한 문장이 둘로 나뉠 수 있어 양쪽 모두 목록이다. 웹 앱의 src/lib/align.ts와 같은 규칙이다.
public struct Pair: Sendable, Equatable {
  public var en: [Int], ko: [Int], /** 확실한 짝인지. 아니면 노트에서 확인하라고 알린다. */ sure: Bool
  public init(en: [Int], ko: [Int], sure: Bool) { (self.en, self.ko, self.sure) = (en, ko, sure) }
  public func ids(_ l: Lang) -> [Int] { l == .en ? en : ko }
}
/// 번역을 만든 쪽에서 함께 준 짝 파일(pairs.json)
public struct PairFile: Sendable, Equatable {
  public struct Item: Sendable, Equatable { public var en: [String], ko: [String], sure: Bool }
  public var pairs: [Item]
  public init?(_ json: JSON) {
    guard case .array(let l) = json["pairs"], !l.isEmpty else { return nil }
    pairs = l.map { Item(en: $0["en"].array.compactMap(\.string), ko: $0["ko"].array.compactMap(\.string), sure: $0["sure"] != false) }
  }
}

private let marksAndSpaces = Rx(#"[\s\p{P}\p{S}]+"#), anchor = Rx(#"[0-9]+(?:[.,][0-9]+)*(?:%|[BMK](?![A-Za-z]))?|[A-Za-z][A-Za-z0-9\-]*[A-Z0-9][A-Za-z0-9\-]*|(?<![A-Za-z0-9_])[A-Z]{2,}(?![A-Za-z0-9_])"#)
private let sectionStart = Rx(#"^(?:[IVX]{1,5}(?=\.\s)|(?:[0-9]{1,2}|[A-Z])(?:\.[0-9]{1,2}){0,3})(?![A-Za-z])"#), labelled = Rx(#"^(fig[A-Za-z0-9_]*\.?|table|algorithm|그림|표|알고리즘)\s*([A-Z]?\.?[0-9IVX]+)"#, i: true)
func norm(_ s: String) -> String { marksAndSpaces.replace(s.precomposedStringWithCompatibilityMapping.lowercased(), "") }
/// 번역해도 그대로 남는 것들: 숫자, 약어, 고유명사, 인용
func anchors(_ s: String) -> Set<String> { Set(anchor.all(s.precomposedStringWithCompatibilityMapping).map { $0[0].lowercased().replacing(",", with: "") }) }
/// 그림과 표의 번호: "Figure 3"과 "그림 3"을 같게 본다
private func label(_ s: String) -> String { labelled.first(s).map { m in let k = m[1].lowercased(); return (k.hasPrefix("fig") || k.hasPrefix("그") ? "f" : k.hasPrefix("t") || k.hasPrefix("표") ? "t" : "a") + m[2] } ?? "" }

/// 문장 하나에서 짝을 고르는 데 쓰는 것만 미리 뽑아 둔다
private struct Clue { var n: Int, size: Int, anchors: Set<Int>, section: String, number: String }

/// 본문은 본문끼리, 그림 설명은 같은 번호끼리, 각주와 참고문헌은 그것끼리 맞춘다. 번역본에서 그림 자리가 바뀌어도 본문의 짝이 밀리지 않는다.
public func align(_ en: [Sentence], _ ko: [Sentence]) -> [Pair] {
  var names: [String: Int] = [:], numbers: [String: String] = [:]
  func clue(_ s: Sentence) -> Clue {
    let no = numbers[s.section] ?? { let v = sectionStart.first(s.section)?[0] ?? ""; numbers[s.section] = v; return v }()
    return Clue(n: s.n, size: s.text.size, anchors: Set(anchors(s.text).map { a in names[a] ?? { let v = names.count; names[a] = v; return v }() }), section: s.section, number: no)
  }
  func only(_ l: [Sentence], _ kind: Sentence.Aside?) -> [Clue] { l.filter { $0.aside == kind }.map(clue) }
  func captions(_ l: [Sentence]) -> (keys: [String], by: [String: [Clue]]) {
    var at = "", keys: [String] = [], by: [String: [Clue]] = [:]
    for s in l where s.aside == .caption { let k = label(s.text); if !k.isEmpty { at = k }; if by[at] == nil { keys.append(at) }; by[at, default: []].append(clue(s)) }
    return (keys, by)
  }
  let a = captions(en), b = captions(ko)
  let all = sequence(only(en, nil), only(ko, nil)) + a.keys.flatMap { sequence(a.by[$0]!, b.by[$0] ?? []) } + sequence(only(en, .note), only(ko, .note)) + sequence(only(en, .ref), only(ko, .ref))
  return all.enumerated().sorted { ($0.element.en[0], $0.offset) < ($1.element.en[0], $1.offset) }.map(\.element)
}

private func cost(_ en: ArraySlice<Clue>, _ ko: ArraySlice<Clue>, _ ratio: Double) -> Double {
  let la = max(1, Double(en.reduce(en.count - 1) { $0 + $1.size }) * ratio), lb = max(1, Double(ko.reduce(ko.count - 1) { $0 + $1.size }))
  var c = abs(log(lb / la)) * 1.6
  let x = en.count == 1 ? en.first!.anchors : en.reduce(into: Set<Int>()) { $0.formUnion($1.anchors) }, y = ko.count == 1 ? ko.first!.anchors : ko.reduce(into: Set<Int>()) { $0.formUnion($1.anchors) }
  if !x.isEmpty || !y.isEmpty { let hit = x.count { y.contains($0) }; c += Double(x.count + y.count - 2 * hit) * 0.35 - Double(hit) * 1.1 }
  let sa = en.first!.number, sb = ko.first!.number
  if !sa.isEmpty && !sb.isEmpty && sa != sb { c += 4 }
  // 절이 바뀌는 자리를 넘어 묶지 않는다
  if en.first!.section != en.last!.section || ko.first!.section != ko.last!.section { c += 3 }
  return c + Double(en.count + ko.count - 2) * 0.55
}
/// 순서를 지키면서 길이, 숫자와 약어, 절 번호가 가장 잘 맞는 짝을 찾는다.
private func sequence(_ en: [Clue], _ ko: [Clue]) -> [Pair] {
  if en.isEmpty || ko.isEmpty { return [] }
  let ratio = Double(ko.reduce(0) { $0 + $1.size }) / Double(en.reduce(0) { $0 + $1.size }), n = en.count, m = ko.count, skip = 2.6, moves = [(1, 1), (1, 2), (2, 1), (1, 3), (2, 2)]
  // 대각선 주변만 보아 긴 논문에서도 빠르게 끝낸다
  let band = max(40, Int((Double(abs(n - m)) * 1.5).rounded(.up)) + 25), wide = m + 1
  var best = [Double](repeating: .infinity, count: (n + 1) * wide), from = [Int8](repeating: -1, count: (n + 1) * wide); best[0] = 0
  for i in 0...n {
    let mid = Int((Double(i * m) / Double(n) + 0.5).rounded(.down)), lo = max(0, mid - band), hi = min(m, mid + band); if lo > hi { continue }
    for j in lo...hi {
      let here = best[i * wide + j]; if here == .infinity { continue }
      func go(_ di: Int, _ dj: Int, _ c: Double, _ k: Int8) { let at = (i + di) * wide + j + dj; if here + c < best[at] { best[at] = here + c; from[at] = k } }
      for (k, (di, dj)) in moves.enumerated() where i + di <= n && j + dj <= m { go(di, dj, cost(en[i..<(i + di)], ko[j..<(j + dj)], ratio), Int8(k)) }
      if i < n { go(1, 0, skip, 5) }
      if j < m { go(0, 1, skip, 6) }
    }
  }
  var out: [Pair] = [], i = n, j = m
  while i > 0 || j > 0 {
    let k = from[i * wide + j]; if k < 0 { break }
    let (di, dj) = k == 5 ? (1, 0) : k == 6 ? (0, 1) : moves[Int(k)]
    if k < 5 { let a = en[(i - di)..<i], b = ko[(j - dj)..<j]; out.append(Pair(en: a.map(\.n), ko: b.map(\.n), sure: cost(a, b, ratio) < 0.9)) }
    i -= di; j -= dj
  }
  return out.reversed()
}

/// 짝 파일을 문장 번호로 바꾼다. 띄어쓰기와 문장부호 차이는 무시한다. 파일에 없는 문장은 추정한 짝으로 채운다.
public func pairs(_ en: [Sentence], _ ko: [Sentence], file: PairFile? = nil) -> (pairs: [Pair], found: Int, missing: Int) {
  let guess = align(en, ko); guard let file else { return (guess, 0, 0) }
  let (own, missing) = locate(file, en, ko), a = Set(own.flatMap(\.en)), b = Set(own.flatMap(\.ko))
  return (own + guess.filter { a.isDisjoint(with: $0.en) && b.isDisjoint(with: $0.ko) }, own.count, missing)
}
func locate(_ file: PairFile, _ en: [Sentence], _ ko: [Sentence]) -> (pairs: [Pair], missing: Int) {
  struct Finder {
    let list: [Sentence], text: [String]; var cursor = 0
    init(_ l: [Sentence]) { list = l; text = l.map { norm($0.text) } }
    mutating func find(_ want: String) -> [Int] {
      let w = norm(want); if w.size < 2 { return [] }
      for step in text.indices {
        let i = (cursor + step) % text.count; if text[i].isEmpty { continue }
        if text[i] == w || text[i].contains(w) { cursor = i; return [list[i].n] }
        if text[i].size > 6, w.hasPrefix(text[i]) {
          var hit = [i], acc = text[i], k = i + 1
          while k < text.count, w.hasPrefix(acc + text[k]) { acc += text[k]; hit.append(k); k += 1 }
          if Double(acc.size) >= Double(w.size) * 0.8 { cursor = hit.last!; return hit.map { list[$0].n } }
        }
      }
      return []
    }
  }
  var a = Finder(en), b = Finder(ko), out: [Pair] = [], missing = 0
  func unique(_ l: [Int]) -> [Int] { l.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
  for p in file.pairs {
    let x = unique(p.en.flatMap { a.find($0) }), y = unique(p.ko.flatMap { b.find($0) })
    if !x.isEmpty && !y.isEmpty { out.append(Pair(en: x, ko: y, sure: p.sure)) } else { missing += 1 }
  }
  return (out, missing)
}
public func counterpart(_ pairs: [Pair], _ lang: Lang, _ n: Int) -> (ids: [Int], sure: Bool)? { pairs.first { $0.ids(lang).contains(n) }.map { ($0.ids(lang == .en ? .ko : .en), $0.sure) } }

private let arxivNo = Rx(#"arXiv:\s*([0-9]{4}\.[0-9]{4,5})"#, i: true), headNo = Rx(#"^(?:[0-9]{1,2}|[A-Z])(?:\.[0-9]{1,2}){0,3}(?=\.?\s)"#)
func arxivID(_ text: String) -> String? { arxivNo.first(text)?[1] }
/// 두 글이 한 논문의 원문과 번역일 가능성. 번역해도 그대로 남는 숫자, 약어, 이름이 서로의 글에 얼마나 있는지를 양쪽에서 잰다.
/// 한쪽만 재면 짧은 글이 그것을 다룬 긴 논문에 통째로 들어맞는다. 웹 앱의 src/lib/align.ts와 같은 규칙이다.
public struct Likeness: Sendable, Equatable {
  /// 덜 겹치는 쪽과 더 겹치는 쪽
  public var low: Double, high: Double, /** arXiv 번호가 같은지 */ sameNumber = false
  /// 같은 논문으로 보이는지. 일부만 번역한 글도 잡으려고 덜 겹치는 쪽은 낮게 둔다.
  public var isSame: Bool { (high >= 0.7 && low >= 0.3) || (sameNumber && high >= 0.5 && low >= 0.2) }
  /// 묻지 않고 묶어도 될 만큼 확실한지
  public var isSure: Bool { high >= 0.8 && low >= 0.55 }
  public var score: Double { low + high + (sameNumber ? 0.1 : 0) }
}
func likeness(_ a: Document, _ b: Document) -> Likeness {
  func clues(_ d: Document, _ keep: (Sentence) -> Bool) -> Set<String> { d.sentences.reduce(into: []) { if keep($1) { $0.formUnion(anchors($1.text)) } } }
  // 번역본은 참고문헌을 빼기도 하므로, 찾을 때는 본문의 것만 찾는다
  let x = clues(a) { $0.aside != .ref }, y = clues(b) { $0.aside != .ref }; if min(x.count, y.count) < 6 { return Likeness(low: 0, high: 0) }
  let p = Double(x.intersection(clues(b) { _ in true }).count) / Double(x.count), q = Double(y.intersection(clues(a) { _ in true }).count) / Double(y.count)
  // 번호는 거들기만 한다. 번역본에는 표지의 번호가 없어서 글 속에서 인용한 남의 번호가 잡힐 때가 많다.
  return Likeness(low: min(p, q), high: max(p, q), sameNumber: a.arxiv != nil && a.arxiv == b.arxiv)
}
