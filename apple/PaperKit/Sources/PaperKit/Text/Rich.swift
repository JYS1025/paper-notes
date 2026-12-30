import Foundation

/// AI가 쓴 글의 꾸밈을 읽는다: 굵게, 기울임, 코드, 수식.
/// 한글에서는 `**LoRA(저랭크)**는`처럼 조사가 바로 붙어 마크다운 규칙대로 읽으면 풀리지 않으므로 직접 읽는다.
public enum Rich {
  public struct Run: Sendable, Equatable {
    public var text: String, bold: Bool, italic: Bool, code: Bool, math: Bool
    public init(_ text: String, bold: Bool = false, italic: Bool = false, code: Bool = false, math: Bool = false) { (self.text, self.bold, self.italic, self.code, self.math) = (text, bold, italic, code, math) }
  }

  /// open은 아직 받는 중인 글이다. 덜 닫힌 굵은 글씨는 끝까지 굵게 하고, 덜 온 수식은 감춘다.
  /// 한 번 읽은 글은 기억해 둔다. 스크롤하는 동안 같은 글을 여러 번 그리기 때문이다.
  public static func runs(_ s: String, open: Bool = false) -> [Run] {
    if open { return read(s, open: true) }
    if let k = kept.object(forKey: s as NSString) { return k.runs }; let r = read(s, open: false); kept.setObject(Kept(r), forKey: s as NSString); return r
  }
  private final class Kept: Sendable { let runs: [Run]; init(_ r: [Run]) { runs = r } }
  nonisolated(unsafe) private static let kept: NSCache<NSString, Kept> = { let c = NSCache<NSString, Kept>(); c.countLimit = 3000; return c }()
  private static func read(_ s: String, open: Bool) -> [Run] {
    let c = Array(s); var out: [Run] = [], word = "", bold = false, italic = false, i = 0
    func has(_ t: String, at k: Int) -> Bool { var j = k; for x in t { guard j < c.count, c[j] == x else { return false }; j += 1 }; return true }
    func find(_ t: String, from k: Int) -> Int? { var j = k; while j < c.count { if has(t, at: j), !(j > 0 && c[j - 1] == "\\" && !t.hasPrefix("\\")) { return j }; j += 1 }; return nil }
    func flush() { if !word.isEmpty { out.append(Run(word, bold: bold, italic: italic)); word = "" } }
    func math(_ t: String) { flush(); let t = t.trimmed; if !t.isEmpty { out.append(Run(t, bold: bold, math: true)) } }
    scan: while i < c.count {
      let ch = c[i]
      // 글의 대부분인 한글과 빈칸은 바로 지나간다
      if ch == " " || ("가"..."힣").contains(ch) { word.append(ch); i += 1; continue }
      for (a, b) in [("\\(", "\\)"), ("\\[", "\\]"), ("$$", "$$")] where has(a, at: i) {
        if let e = find(b, from: i + 2) { math(String(c[(i + 2)..<e])); i = e + 2; continue scan }
        if open { break scan }
      }
      if ch == "$", i + 1 < c.count, !c[i + 1].isWhitespace, c[i + 1] != "$" {
        // 돈을 뜻하는 $와 가리려고, 닫는 $ 앞에 빈칸이 있거나 뒤에 숫자가 오면 수식으로 보지 않는다
        if let e = find("$", from: i + 1), !c[e - 1].isWhitespace, !(e + 1 < c.count && c[e + 1].isNumber) { math(String(c[(i + 1)..<e])); i = e + 1; continue }
      }
      if ch == "`", let e = find("`", from: i + 1), e > i + 1 { flush(); out.append(Run(String(c[(i + 1)..<e]), bold: bold, italic: italic, code: true)); i = e + 1; continue }
      if has("**", at: i) { if bold { flush(); bold = false; i += 2; continue }; if find("**", from: i + 2).map({ $0 > i + 2 }) ?? open { flush(); bold = true; i += 2; continue }; if open { i += 2; continue } }
      else if ch == "*" {
        if italic { if i > 0, !c[i - 1].isWhitespace { flush(); italic = false; i += 1; continue } }
        else if i + 1 < c.count, !c[i + 1].isWhitespace, !(i > 0 && (c[i - 1].isLetter || c[i - 1].isNumber)), let e = find("*", from: i + 1), !has("**", at: e), !c[e - 1].isWhitespace { flush(); italic = true; i += 1; continue }
      }
      if ch == "\\", i + 1 < c.count {
        if "*_$`#[]()\\".contains(c[i + 1]) { word.append(c[i + 1]); i += 2; continue }
        // 수식 표시 없이 쓴 명령
        var j = i + 1; while j < c.count, c[j].isASCII, c[j].isLetter { j += 1 }
        if j > i + 1, MathText.knows(String(c[(i + 1)..<j])) { while j < c.count, "{_^".contains(c[j]) { if c[j] == "{" { guard let e = close(c, j) else { break }; j = e + 1 } else { j += 1; if j < c.count, c[j] != "{" { j += 1 } } }; math(String(c[i..<min(j, c.count)])); i = min(j, c.count); continue }
      }
      if ch == "[", let e = find("](", from: i + 1), let f = find(")", from: e + 2), !c[(i + 1)..<e].contains("[") { word += String(c[(i + 1)..<e]); i = f + 1; continue }
      if let e = script(c, i) { math(braced(Array(c[i..<e]))); i = e; continue }
      word.append(ch); i += 1
    }
    flush(); return out
  }
  /// N_opt, C^a, 10^-4처럼 맨글로 쓴 첨자가 어디까지인지. 글자 하나나 수 뒤에 붙은 것만 본다.
  private static func script(_ c: [Character], _ i: Int) -> Int? {
    func plain(_ x: Character) -> Bool { x.isLetter && (x.isASCII || ("α"..."ω").contains(x) || ("Α"..."Ω").contains(x)) }
    if i > 0, plain(c[i - 1]) || c[i - 1].isNumber || "_^\\/.".contains(c[i - 1]) { return nil }
    var k = i; if plain(c[i]) { k += 1 } else { while k < c.count, c[k].isASCII, c[k].isNumber { k += 1 }; guard k > i, k < c.count, c[k] == "^" else { return nil } }
    // 같은 첨자가 두 번 이어지면 수식이 아니라 a_long_name 같은 이름이다
    var seen: Set<Character> = []
    while k + 1 < c.count, c[k] == "_" || c[k] == "^" {
      if !seen.insert(c[k]).inserted { return nil }
      if c[k + 1] == "{" { guard let e = close(c, k + 1) else { return nil }; k = e + 1 } else {
        var j = k + 1; if "-+*".contains(c[j]) { j += 1 }; let from = j; while j < c.count, c[j].isASCII, c[j].isLetter || c[j].isNumber { j += 1 }
        if j == from, c[k + 1] != "*" { return nil }; if j - from > 7 { return nil }; k = j
      }
    }
    return !seen.isEmpty && !(k < c.count && (c[k] == "_" || c[k] == "^")) ? k : nil
  }
  /// N_opt를 N_{\mathrm{opt}}로 바꾼다. LaTeX에서는 묶지 않으면 첫 글자만 첨자가 된다.
  private static func braced(_ c: [Character]) -> String {
    var out = "", i = 0
    while i < c.count {
      out.append(c[i]); i += 1; guard "_^".contains(c[i - 1]), i < c.count, c[i] != "{" else { continue }
      let from = i; while i < c.count, c[i] != "_", c[i] != "^" { i += 1 }; let t = String(c[from..<i]); out += t.count == 1 ? t : t.count > 1 && t.allSatisfy(\.isLetter) ? "{\\mathrm{\(t)}}" : "{\(t)}"
    }
    return out
  }
  private static func close(_ c: [Character], _ i: Int) -> Int? { var d = 0; for j in i..<c.count { if c[j] == "{" { d += 1 } else if c[j] == "}" { d -= 1; if d == 0 { return j } } }; return nil }

  /// 읽어 주기와 견주기에 쓰는 맨글
  public static func plain(_ s: String) -> String { runs(s).map(\.text).joined() }
  /// 다른 앱에 붙일 글. 옵시디언 같은 앱은 $로 감싼 수식을 읽는다.
  public static func dollars(_ s: String) -> String { displays.replace(inlines.replace(s, #"\$$1\$"#), #"\$\$$1\$\$"#) }
  private static let inlines = Rx(#"\\\(\s*([\s\S]+?)\s*\\\)"#), displays = Rx(#"\\\[\s*([\s\S]+?)\s*\\\]"#)
}
