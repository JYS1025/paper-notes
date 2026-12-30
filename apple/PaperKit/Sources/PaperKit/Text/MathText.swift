import CoreGraphics
import CoreText
import Foundation

/// 논문 요약에 나오는 LaTeX 수식을 그린다. 글 사이에 놓을 수 있게 작은 그림으로 만들고, 모르는 명령은 이름을 그대로 보여 준다.
public enum MathText {
  /// 이어서 놓을 그림 하나. 긴 수식은 =나 + 뒤에서 나누어 다음 줄로 넘어갈 수 있게 한다.
  public struct Piece: @unchecked Sendable { public let image: CGImage, size: CGSize, /** 글의 밑줄보다 아래로 내려가는 길이 */ drop: CGFloat, scale: CGFloat }

  // MARK: 읽기

  enum Kind { case ord, op, bin, rel, open, close, punct }
  indirect enum Node {
    case sym(String, Kind), word(String, Kind), row([Node]), script(Node, sub: Node?, sup: Node?), frac(Node, Node, bar: Bool), root(Node, Node?), fence(String, Node, String), accent(String, Node), line(Node, under: Bool), stack(Node, over: Node?, under: Node?), space(CGFloat), grid([[Node]], left: Bool)
  }
  enum Face { case italic, roman, bold, boldItalic, script, double, fraktur }

  static let greek: [String: String] = ["alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω", "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω"]
  static let marks: [String: (String, Kind)] = [
    "times": ("×", .bin), "cdot": ("⋅", .bin), "pm": ("±", .bin), "mp": ("∓", .bin), "div": ("÷", .bin), "ast": ("∗", .bin), "star": ("⋆", .bin), "circ": ("∘", .bin), "bullet": ("∙", .bin), "oplus": ("⊕", .bin), "otimes": ("⊗", .bin), "odot": ("⊙", .bin), "cup": ("∪", .bin), "cap": ("∩", .bin), "setminus": ("∖", .bin), "wedge": ("∧", .bin), "vee": ("∨", .bin), "land": ("∧", .bin), "lor": ("∨", .bin),
    "leq": ("≤", .rel), "le": ("≤", .rel), "geq": ("≥", .rel), "ge": ("≥", .rel), "neq": ("≠", .rel), "ne": ("≠", .rel), "approx": ("≈", .rel), "sim": ("∼", .rel), "simeq": ("≃", .rel), "cong": ("≅", .rel), "equiv": ("≡", .rel), "propto": ("∝", .rel), "ll": ("≪", .rel), "gg": ("≫", .rel), "in": ("∈", .rel), "notin": ("∉", .rel), "ni": ("∋", .rel), "subset": ("⊂", .rel), "subseteq": ("⊆", .rel), "supset": ("⊃", .rel), "supseteq": ("⊇", .rel), "to": ("→", .rel), "rightarrow": ("→", .rel), "leftarrow": ("←", .rel), "gets": ("←", .rel), "leftrightarrow": ("↔", .rel), "Rightarrow": ("⇒", .rel), "Leftarrow": ("⇐", .rel), "Leftrightarrow": ("⇔", .rel), "iff": ("⇔", .rel), "implies": ("⇒", .rel), "longrightarrow": ("⟶", .rel), "mapsto": ("↦", .rel), "uparrow": ("↑", .rel), "downarrow": ("↓", .rel), "mid": ("∣", .rel), "parallel": ("∥", .rel), "perp": ("⊥", .rel), "coloneqq": ("≔", .rel), "triangleq": ("≜", .rel), "lesssim": ("≲", .rel), "gtrsim": ("≳", .rel),
    "infty": ("∞", .ord), "partial": ("∂", .ord), "nabla": ("∇", .ord), "forall": ("∀", .ord), "exists": ("∃", .ord), "neg": ("¬", .ord), "emptyset": ("∅", .ord), "varnothing": ("∅", .ord), "ell": ("ℓ", .ord), "hbar": ("ℏ", .ord), "Re": ("ℜ", .ord), "Im": ("ℑ", .ord), "top": ("⊤", .ord), "bot": ("⊥", .ord), "prime": ("′", .ord), "ldots": ("…", .ord), "dots": ("…", .ord), "cdots": ("⋯", .ord), "vdots": ("⋮", .ord), "ddots": ("⋱", .ord), "dagger": ("†", .ord), "checkmark": ("✓", .ord), "triangle": ("△", .ord), "square": ("□", .ord), "degree": ("°", .ord), "%": ("%", .ord), "#": ("#", .ord), "&": ("&", .ord), "_": ("_", .ord), "$": ("$", .ord),
    "langle": ("⟨", .open), "rangle": ("⟩", .close), "lfloor": ("⌊", .open), "rfloor": ("⌋", .close), "lceil": ("⌈", .open), "rceil": ("⌉", .close), "{": ("{", .open), "}": ("}", .close), "lbrace": ("{", .open), "rbrace": ("}", .close), "|": ("‖", .ord), "Vert": ("‖", .ord), "lVert": ("‖", .open), "rVert": ("‖", .close), "vert": ("|", .ord), "lvert": ("|", .open), "rvert": ("|", .close), "colon": (":", .punct),
    "sum": ("∑", .op), "prod": ("∏", .op), "int": ("∫", .op), "iint": ("∬", .op), "oint": ("∮", .op), "bigcup": ("⋃", .op), "bigcap": ("⋂", .op), "bigoplus": ("⨁", .op), "bigotimes": ("⨂", .op)]
  static let names: Set<String> = ["log", "ln", "lg", "exp", "max", "min", "sup", "inf", "lim", "limsup", "liminf", "sin", "cos", "tan", "cot", "sinh", "cosh", "tanh", "arcsin", "arccos", "arctan", "det", "dim", "ker", "arg", "argmin", "argmax", "deg", "gcd", "Pr", "softmax", "sigmoid", "sign", "diag", "tr", "rank", "KL"]
  static let faces: [String: Face] = ["mathrm": .roman, "mathit": .italic, "mathbf": .bold, "boldsymbol": .boldItalic, "bm": .boldItalic, "mathcal": .script, "mathscr": .script, "mathbb": .double, "mathfrak": .fraktur, "mathsf": .roman, "mathtt": .roman, "mathnormal": .italic, "rm": .roman, "bf": .bold]
  static let texts: Set<String> = ["text", "textrm", "textit", "textbf", "textsf", "texttt", "mbox", "operatorname", "hbox"]
  static let hats: [String: String] = ["hat": "ˆ", "widehat": "ˆ", "tilde": "˜", "widetilde": "˜", "vec": "→", "dot": "˙", "ddot": "¨", "check": "ˇ", "breve": "˘"]
  static let gaps: [String: CGFloat] = [",": 0.17, ":": 0.22, ";": 0.28, "!": -0.17, " ": 0.25, "quad": 1, "qquad": 2, "thinspace": 0.17, "enspace": 0.5]
  static let silent: Set<String> = ["displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr", "bigm", "middle", "nonumber", "notag", "protect"]
  static let forms: Set<String> = ["frac", "dfrac", "tfrac", "cfrac", "binom", "sqrt", "left", "begin", "bar", "overline", "underline", "overset", "underset", "stackrel", "underbrace", "overbrace", "not", "pmod", "bmod"]
  /// 이 명령을 그릴 수 있는지
  public static func knows(_ n: String) -> Bool { greek[n] != nil || marks[n] != nil || names.contains(n) || faces[n] != nil || texts.contains(n) || hats[n] != nil || forms.contains(n) }

  struct Parser {
    let c: [Character]; var i = 0, depth = 0
    init(_ s: String) { c = Array(s) }
    var now: Character? { i < c.count ? c[i] : nil }

    mutating func row(_ face: Face, until stop: (Parser) -> Bool = { _ in false }) -> Node {
      var out: [Node] = []; depth += 1; defer { depth -= 1 }
      while i < c.count, !stop(self) {
        // 너무 깊이 겹친 것은 더 읽지 않고 지나간다. 자리를 옮기지 않으면 끝나지 않는다.
        guard depth < 40 else { i += 1; continue }
        let from = i; guard var n = atom(face, single: false) else { if i == from { i += 1 }; continue }
        var sub: Node?, sup: Node?
        while let x = now {
          if x == "_" { i += 1; sub = argument(face == .italic ? .italic : face) } else if x == "^" { i += 1; let a = argument(face); sup = sup.map { .row([$0, a]) } ?? a }
          else if x == "'" { i += 1; let p = Node.sym("′", .ord); sup = sup.map { .row([$0, p]) } ?? p } else if x == " ", let k = c[i...].firstIndex(where: { $0 != " " }), c[k] == "_" || c[k] == "^" { i = k } else { break }
        }
        if sub != nil || sup != nil { n = .script(n, sub: sub.map(Self.label), sup: sup) }
        out.append(n)
      }
      return out.count == 1 ? out[0] : .row(out)
    }
    /// 두 글자가 넘는 아래첨자는 변수들의 곱이 아니라 이름이므로 곧게 쓴다
    static func label(_ n: Node) -> Node {
      guard case .row(let l) = n, l.count > 2 else { return n }; var t = ""
      for x in l { guard case .sym(let s, .ord) = x, let a = plain[s] else { return n }; t += a }; return .word(t, .ord)
    }
    static let plain: [String: String] = Dictionary(uniqueKeysWithValues: (Array(UInt8(ascii: "a")...UInt8(ascii: "z")) + Array(UInt8(ascii: "A")...UInt8(ascii: "Z"))).map { let s = String(UnicodeScalar($0)); return (MathText.shape(Character(s), .italic), s) })

    mutating func argument(_ face: Face) -> Node { while now == " " { i += 1 }; return atom(face, single: true) ?? .row([]) }
    mutating func group() -> String { while now == " " { i += 1 }; guard now == "{" else { defer { i += 1 }; return now.map(String.init) ?? "" }; var d = 0; let from = i + 1; while i < c.count { if c[i] == "{" { d += 1 } else if c[i] == "}" { d -= 1; if d == 0 { i += 1; return String(c[from..<(i - 1)]) } }; i += 1 }; return String(c[min(from, c.count)...]) }
    mutating func name() -> String { i += 1; guard let x = now else { return "" }; if !x.isLetter || !x.isASCII { i += 1; return String(x) }; let from = i; while let y = now, y.isASCII, y.isLetter { i += 1 }; return String(c[from..<i]) }
    mutating func fence() -> String { while now == " " { i += 1 }; guard let x = now else { return "." }; if x == "\\" { let n = name(); return MathText.marks[n]?.0 ?? "" }; i += 1; return x == "<" ? "⟨" : x == ">" ? "⟩" : String(x) }

    mutating func atom(_ face: Face, single: Bool) -> Node? {
      guard let x = now else { return nil }
      switch x {
      case " ", "\n", "\t", "&": i += 1; return nil
      case "~": i += 1; return .space(0.25)
      case "{": i += 1; let n = row(face) { $0.now == "}" }; i += 1; if case .row = n { return n }; return n
      case "}": i += 1; return nil
      case "\\": return command(name(), face)
      case "_", "^": return .row([])
      default: break
      }
      if x.isASCII, x.isNumber {
        let from = i; i += 1; if single { return .word(String(x), .ord) }
        while let y = now, y.isNumber && y.isASCII || (y == "." || y == ",") && i + 1 < c.count && c[i + 1].isASCII && c[i + 1].isNumber && !(y == "," && !thousands(i)) { i += 1 }
        // 5e-4는 한 덩어리의 수다
        if now == "e" || now == "E" { var j = i + 1; if j < c.count, c[j] == "-" || c[j] == "+" { j += 1 }; if j < c.count, c[j].isASCII, c[j].isNumber, j > i + 1 || !(j + 1 < c.count && c[j + 1].isLetter) { while j < c.count, c[j].isASCII, c[j].isNumber { j += 1 }; i = j } }
        return .word(String(c[from..<i]).replacingOccurrences(of: "-", with: "−"), .ord)
      }
      i += 1
      if x.isASCII, x.isLetter { return .sym(MathText.shape(x, face), .ord) }
      switch x {
      case "+": return .sym("+", .bin); case "-", "−": return .sym("−", .bin); case "*": return .sym("∗", .bin); case "/": return .sym("/", .ord)
      case "=", "<", ">", "≤", "≥", "≠", "≈", "∼", "∝", "∈", "→", "≡", "≪", "≫", ":": return .sym(String(x), .rel); case "×", "·", "±", "⋅", "⊙", "⊗": return .sym(String(x), .bin)
      case ",", ";": return .sym(String(x), .punct); case "(", "[": return .sym(String(x), .open); case ")", "]", "!": return .sym(String(x), .close); case "|": return .sym("|", .ord); case "∑", "∏", "∫": return .sym(String(x), .op)
      default: return MathText.greek.values.contains(String(x)) ? .sym(MathText.shape(x, face), .ord) : .word(String(x), .ord)
      }
    }
    /// 1,000처럼 자릿수를 끊는 쉼표인지
    func thousands(_ k: Int) -> Bool { k + 3 < c.count && c[(k + 1)...(k + 3)].allSatisfy { $0.isASCII && $0.isNumber } && !(k + 4 < c.count && c[k + 4].isNumber) }

    mutating func command(_ n: String, _ face: Face) -> Node? {
      if let g = MathText.greek[n] { return .sym(MathText.shape(Character(g), n.first!.isUppercase && face == .italic ? .roman : face), .ord) }
      if let m = MathText.marks[n] { return .sym(m.0, m.1) }
      if let g = MathText.gaps[n] { return .space(g) }
      if MathText.names.contains(n) { return .word(n == "argmin" ? "arg min" : n == "argmax" ? "arg max" : n, .op) }
      if let f = MathText.faces[n] { return n == "rm" || n == "bf" ? nil : f == .roman ? upright() : argument(f) }
      if MathText.texts.contains(n) { if now == "*" { i += 1 }; return .word(group(), n == "operatorname" ? .op : .ord) }
      if let h = MathText.hats[n] { return .accent(h, argument(face)) }
      if MathText.silent.contains(n) { return nil }
      switch n {
      case "frac", "dfrac", "tfrac", "cfrac": let a = argument(face), b = argument(face); return .frac(a, b, bar: true)
      case "binom": let a = argument(face), b = argument(face); return .fence("(", .frac(a, b, bar: false), ")")
      case "sqrt": while now == " " { i += 1 }; var d: Node?; if now == "[" { i += 1; d = row(face) { $0.now == "]" }; i += 1 }; return .root(argument(face), d)
      case "left": let l = fence(), n = row(face) { $0.i + 6 <= $0.c.count && String($0.c[$0.i..<($0.i + 6)]) == "\\right" && !($0.i + 6 < $0.c.count && $0.c[$0.i + 6].isLetter) }; if i < c.count { i += 6 }; return .fence(l, n, fence())
      case "right": _ = fence(); return nil
      case "bar", "overline": return .line(argument(face), under: false)
      case "underline": return .line(argument(face), under: true)
      case "underbrace", "overbrace": return argument(face)
      case "overset", "stackrel": let a = argument(face), b = argument(face); return .stack(b, over: a, under: nil)
      case "underset": let a = argument(face), b = argument(face); return .stack(b, over: nil, under: a)
      case "not": let a = argument(face); if case .sym(let s, let k) = a { return .sym(s == "=" ? "≠" : s == "∈" ? "∉" : s + "\u{0338}", k) }; return a
      case "bmod": return .word("mod", .bin); case "pmod": return .row([.space(0.4), .fence("(", .row([.word("mod", .op), .space(0.17), argument(face)]), ")")])
      case "label", "tag", "ref", "color": _ = group(); return nil
      case "begin": return grid(face)
      case "end": _ = group(); return nil
      case "\\": return .space(0.6)
      case "": return nil
      default: return .word(n, .ord)
      }
    }
    /// \mathrm 안의 글자는 이름이라 붙여 쓴다. 안에 명령이 있으면 풀어서 읽는다.
    mutating func upright() -> Node { let t = group(); if t.contains("\\") || t.contains("_") || t.contains("^") { var p = Parser(t); p.depth = depth; return p.row(.roman) }; return .word(t, .ord) }
    mutating func grid(_ face: Face) -> Node {
      let env = group().replacingOccurrences(of: "*", with: ""); if env == "array" { _ = group() }
      let from = i; var d = 1, j = i; let all = c
      func at(_ s: String, _ k: Int) -> Bool { let u = Array(s); return k + u.count <= all.count && Array(all[k..<k + u.count]) == u }
      while j < c.count { if at("\\begin", j) { d += 1 } else if at("\\end", j) { d -= 1; if d == 0 { break } }; j += 1 }
      let body = String(c[from..<min(j, c.count)]); i = min(j, c.count); if i < c.count { _ = name(); _ = group() }
      let rows = body.components(separatedBy: "\\\\").filter { !$0.trimmed.isEmpty }.map { r in r.split(separator: "&", omittingEmptySubsequences: false).map { t -> Node in var p = Parser(String(t)); p.depth = depth + 1; return p.row(face) } }
      let g = Node.grid(rows, left: env == "cases" || env.hasPrefix("align") || env == "split")
      switch env { case "pmatrix": return .fence("(", g, ")"); case "bmatrix": return .fence("[", g, "]"); case "vmatrix": return .fence("|", g, "|"); case "cases": return .fence("{", g, "."); default: return g }
    }
  }

  /// 글자를 수식 글꼴의 모양으로 바꾼다
  static func shape(_ ch: Character, _ f: Face) -> String {
    guard f != .roman, let u = ch.unicodeScalars.first?.value else { return String(ch) }; let s = String(ch)
    if f == .italic, s == "h" { return "ℎ" }
    if f == .script, let x = ["B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ", "M": "ℳ", "R": "ℛ", "e": "ℯ", "g": "ℊ", "o": "ℴ"][s] { return x }
    if f == .double, let x = ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"][s] { return x }
    if f == .fraktur, let x = ["C": "ℭ", "H": "ℌ", "I": "ℑ", "R": "ℜ", "Z": "ℨ"][s] { return x }
    let start: UInt32? = switch f { case .italic: 0x1D434; case .bold: 0x1D400; case .boldItalic: 0x1D468; case .script: 0x1D49C; case .double: 0x1D538; case .fraktur: 0x1D504; case .roman: nil }
    if let start { if (65...90).contains(u) { return String(UnicodeScalar(start + u - 65)!) }; if (97...122).contains(u) { return String(UnicodeScalar(start + 26 + u - 97)!) } }
    if f == .italic || f == .boldItalic || f == .bold { let g: UInt32 = f == .italic ? 0x1D6FC : f == .bold ? 0x1D6C2 : 0x1D736; if (0x3B1...0x3C9).contains(u) { return String(UnicodeScalar(g + u - 0x3B1)!) }
      if let k = ["ϵ": 1, "ϑ": 2, "ϕ": 4, "ϱ": 5, "ϖ": 6][s] { return String(UnicodeScalar(g + 25 + UInt32(k))!) } }
    return s
  }
}
