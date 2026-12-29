import Foundation

/// 한국어 PDF는 단어 중간에서 줄이 바뀌고, 글자열에는 그 자리가 빈칸이었는지 남지 않는다. 같은 논문에 나온 낱말로 판단한다.
/// 웹 앱의 src/lib/text.ts와 같은 규칙이다.
struct Words {
  var all: Set<String> = [], heads: Set<String> = [], /** 붙임표가 사라진 낱말 → 원래 모양 */ joined: [String: String] = [:]

  private static let hangul = Rx("[가-힣]+"), hyphened = Rx("(?<![A-Za-z0-9_])[A-Za-z]+(?:-[a-z]+)+(?![A-Za-z0-9_])")
  private static let tail = Rx(#"^(?:은|는|이|가|을|를|에|의|와|과|로|도|만|서|며|면|고|다|된다|한다|이다|에서|으로|에는|에도|까지|부터)\z"#), alone = Rx(#"^(?:이|그|저|수|두|세|네|한|더|각|및|등|또|약|총|새|큰|즉|단|위|때|것|본|층|곳|값|쪽)\z"#)

  init() {}
  init(_ pages: [String]) {
    let text = pages.joined(separator: "\n")
    if text.contains(where: { ("가"..."힣").contains($0) }) {
      for line in text.split(separator: "\n") {
        let w = Self.hangul.all(String(line)).map { $0[0] }
        // 줄의 처음과 끝은 갈라진 조각일 수 있어 뺀다
        for x in w.dropFirst().dropLast() where x.count > 1 { all.insert(x); for i in 2...x.count { heads.insert(String(x.prefix(i))) } }
      }
    }
    // "low-\ndimensional"은 "lowdimensional"로 읽힌다. 다른 곳에 "low-dimensional"이 있으면 되돌린다.
    for m in Self.hyphened.all(text) { joined[m[0].replacing("-", with: "").lowercased()] = m[0].lowercased() }
  }
  fileprivate func split(_ a: String, _ b: String) -> Bool {
    if heads.contains(String((a + b).prefix(a.count + 1))) && !(all.contains(a) && all.contains(b)) { return true }
    if Self.tail.test(b) && !Self.alone.test(a) { return true }
    return a.count == 1 && !Self.alone.test(a)
  }
}

private let accent = Rx(#"(\p{L}) [¨´`ˆ˜¸] ([b-z])(?= )"#), stray = Rx(#"\s[¨´`ˆ˜¸](?=\s)"#), broken = Rx(#"(\p{L})[\x{2010}\x{00ad}]\s*\n?\s*(?=\p{Ll})"#)
private let footnote = Rx(#"((?:\p{Ll}{2}|[)\]])[.!?])[0-9]{1,2}(?=\s+[A-Z가-힣]|\s*\z)"#), korean = Rx("([가-힣]+)\n([가-힣]+)"), long = Rx("[A-Za-z]{6,}"), spaces = Rx(#"\s+"#)

/// 줄 끝에서 하이픈으로 갈라진 단어를 잇고, 문장 끝에 붙은 각주 번호를 떼고, 줄바꿈을 빈칸으로 바꾼다.
func flow(_ t: String, _ words: Words? = nil) -> String {
  // 옛 글꼴은 악센트를 글자와 떨어뜨려 놓는다 ("Ruckl ¨ e")
  var s = footnote.replace(broken.replace(stray.replace(accent.replace(t, "$1$2"), ""), "$1"), "$1")
  if let words {
    s = korean.replace(s) { m in m[1] + (words.split(m[1], m[2]) ? "" : " ") + m[2] }
    if !words.joined.isEmpty { s = long.replace(s) { m in words.joined[m[0].lowercased()].map { o in m[0].first!.isUppercase ? o.prefix(1).uppercased() + o.dropFirst() : o } ?? m[0] } }
  }
  return squeeze(s)
}
func squeeze(_ s: String) -> String { spaces.replace(s, " ").trimmed }

private let number = #"(?:(?:[0-9]{1,2}|[A-Z])(?:\.[0-9]{1,2}){0,3}\.?|[IVX]{1,5}\.)"#
private let numbered = Rx("^\(number)\\s+\\S"), lead = Rx("^\(number)\\s+"), symbols = Rx(#"[=≤≥≈∈∑∏∫+|<>→]"#), opening = Rx(#"^[A-Z가-힣(“"]"#), word = Rx(#"\p{L}{2}"#), stop = Rx(#"[.,;:]\z"#)
private let named = Rx(#"^(?:abstract|introduction|references|bibliography|acknowledge?ments?|conclusions?|related work|(?:neurips |paper )?checklist|(?:ethics|reproducibility|impact) statement|broader impacts?|author contributions|supplementary materials?|appendix(?:\s.{0,60})?|초록|서론|결론|참고\s?문헌|관련 연구|감사의 글|부록.{0,40})\z"#, i: true)

func isHeading(_ line: String) -> Bool {
  let t = line.trimmed, n = t.size
  if n < 2 || n > 100 || !(numbered.test(t) || named.test(t)) || symbols.test(t) { return false }
  // "3 of the models ..." 처럼 본문이 숫자로 시작하는 줄을 거른다
  let rest = lead.replace(t, "")
  if rest != t && (!opening.test(rest) || !word.test(rest)) { return false }
  return !stop.test(t)
}

private let edgeNumber = Rx(#"(?:^|\n)\s*([0-9]{1,4})\z"#), stuck = Rx(#"(\p{L})([0-9]{1,4})\s*\z"#)
/// 쪽 끝에서 갈라진 단어에 쪽 번호가 붙는다("lan-" 다음의 8이 "lan8"이 된다). 번호를 이음표로 바꾼다.
func unpage(_ pages: [String]) -> [String] {
  var votes: [(shift: Int, n: Int)] = []
  for (i, p) in pages.enumerated() {
    var end = p; while end.last?.isWhitespace == true { end.removeLast() }
    if let m = edgeNumber.first(end), let v = Int(m[1]) { if let k = votes.firstIndex(where: { $0.shift == v - i }) { votes[k].n += 1 } else { votes.append((v - i, 1)) } }
  }
  guard let best = votes.enumerated().max(by: { ($0.element.n, -$0.offset) < ($1.element.n, -$1.offset) })?.element, best.n >= 2 else { return pages }
  return pages.enumerated().map { i, p in
    guard let m = stuck.first(p), Int(m[2]) == i + best.shift else { return p }
    let at = m.range.location + m[1].size
    return p.cut(0, at) + "\u{ad}" + String(repeating: " ", count: max(0, p.size - at - 1))
  }
}

private let token = Rx(#"(?<![0-9.,])[0-9]{1,4}(?![0-9.,%])"#), torn = Rx(#"(\p{L})[-\x{2010}](?=\s{3,}\p{Ll})"#)
/// 심사용 원고의 줄 번호를 지운다. 자리를 지키려고 빈칸으로 바꾸고, 갈라진 단어 사이였으면 이을 수 있게 하이픈으로 남긴다.
func unnumber(_ pages: [String]) -> [String] {
  let nl: UInt16 = 10
  let units = pages.map { Array($0.utf16) }, tokens = pages.map { token.all($0) }
  let edges = zip(units, tokens).map { u, l in l.filter { m in let b = m.range.location - 1, a = NSMaxRange(m.range); return b < 0 || u[b] == nl || a >= u.count || u[a] == nl } }
  let flat = edges.joined().map { Int($0[0])! }, steps = zip(flat, flat.dropFirst()).filter { $1 == $0 + 1 }.count, lines = units.reduce(0) { $0 + $1.count { $0 == nl } + 1 }
  if steps < 20 || Double(steps) < 0.3 * Double(lines) { return pages }
  func scalar(_ u: UInt16) -> Unicode.Scalar { Unicode.Scalar(u) ?? " " }
  return pages.indices.map { k in
    let run = edges[k].map { Int($0[0])! }, u = units[k]
    guard let first = run.indices.first(where: { $0 + 1 < run.count && (1...4).contains(run[$0 + 1] - run[$0]) }), pages[k].unicodeScalars.count == u.count else { return pages[k] }
    var out = u, want = run[first], from = edges[k][first].range.location
    for m in tokens[k] {
      let at = m.range.location, n = Int(m[0])!, end = NSMaxRange(m.range)
      if at < from || n < want || n > want + 4 { continue }
      let b1 = at > 0 ? scalar(u[at - 1]) : nil, a1 = end < u.count ? scalar(u[end]) : nil, a2 = end + 1 < u.count ? scalar(u[end + 1]) : nil
      let edge = b1 == nil || b1!.properties.isWhitespace || a1 == nil || a1 == "\n", glued = b1?.properties.isAlphabetic == true && a1?.properties.isWhitespace == true && a2?.properties.isLowercase == true
      if !edge && !glued { continue }
      for i in at..<end { out[i] = 32 }
      if glued { out[at] = 0xAD }
      want = n + 1; from = end
    }
    return torn.replace(String(decoding: out, as: UTF16.self), "$1\u{ad}")
  }
}
