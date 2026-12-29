import Foundation
import PDFKit

public struct Hit: Identifiable, Sendable, Equatable { public var id: Int, page: Int, range: NSRange, before: String, match: String, after: String }

/// 본문 검색. 대소문자, 악센트, 붙임표를 가리지 않는다. 한국어는 단어 중간에서 줄이 바뀌므로 빈칸도 가리지 않는다.
public enum TextSearch {
  /// 쪽마다의 글. 화면과 따로 열어 읽으므로 뒤에서 돌려도 된다.
  public static func pages(of url: URL) -> [String] { PDFDocument(url: url).map { d in (0..<d.pageCount).map { d.page(at: $0)?.string ?? "" } } ?? [] }

  public static func find(_ query: String, in pages: [String]) -> [Hit] {
    let korean = query.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }, want = fold(query.trimmingCharacters(in: .whitespacesAndNewlines), spaces: !korean).text
    guard !want.isEmpty else { return [] }
    var out: [Hit] = []
    for (n, raw) in pages.enumerated() {
      let (text, from, to) = fold(raw, spaces: !korean), all = raw as NSString; var i = 0
      while i + want.count <= text.count {
        guard text[i] == want[0], text[i..<(i + want.count)].elementsEqual(want) else { i += 1; continue }
        let r = NSRange(location: from[i], length: to[i + want.count - 1] - from[i])
        out.append(Hit(id: out.count, page: n, range: r, before: piece(all, r.location - 46, r.location, head: true), match: flat(all.substring(with: r)), after: piece(all, NSMaxRange(r), NSMaxRange(r) + 60, head: false)))
        i += want.count
      }
    }
    return out
  }
  /// 견주기 좋게 다듬은 글자들과, 글자마다 원래 글에서의 자리
  static func fold(_ s: String, spaces: Bool) -> (text: [Unicode.Scalar], from: [Int], to: [Int]) {
    var text: [Unicode.Scalar] = [], from: [Int] = [], to: [Int] = [], at = 0; let chars = Array(s)
    text.reserveCapacity(chars.count); from.reserveCapacity(chars.count); to.reserveCapacity(chars.count)
    for (k, c) in chars.enumerated() {
      let end = at + c.utf16.count; defer { at = end }
      if c.isWhitespace {
        // 줄 끝에서 갈라진 단어는 붙여 본다
        if !spaces || text.isEmpty || text.last == " " || (k > 0 && hyphen(chars[k - 1]) && c.isNewline) { continue }
        text.append(" "); from.append(at); to.append(end); continue
      }
      if hyphen(c), (k > 0 && chars[k - 1].isLetter) || (k + 1 < chars.count && chars[k + 1].isLetter) { continue }
      if let a = c.asciiValue { text.append(Unicode.Scalar(a | (a >= 65 && a <= 90 ? 32 : 0))); from.append(at); to.append(end); continue }
      var f = String(c).precomposedStringWithCompatibilityMapping.lowercased()
      if f.unicodeScalars.allSatisfy({ $0.value < 0x0590 }) { f = f.folding(options: .diacriticInsensitive, locale: nil) }
      for u in f.unicodeScalars { text.append(u); from.append(at); to.append(end) }
    }
    return (text, from, to)
  }
  private static func hyphen(_ c: Character) -> Bool { c == "-" || c == "\u{2010}" || c == "\u{00AD}" || c == "\u{2011}" }
  private static func flat(_ s: String) -> String { s.replacing(/\s+/, with: " ") }
  private static func piece(_ s: NSString, _ a: Int, _ b: Int, head: Bool) -> String {
    let lo = max(0, a), hi = min(s.length, b); guard hi > lo else { return "" }
    var t = s.substring(with: s.rangeOfComposedCharacterSequences(for: NSRange(location: lo, length: hi - lo)))
    // 잘린 낱말은 뺀다
    if head, lo > 0, let k = t.firstIndex(where: \.isWhitespace) { t = String(t[t.index(after: k)...]) }
    if !head, hi < s.length, let k = t.lastIndex(where: \.isWhitespace) { t = String(t[..<k]) }
    return flat(t)
  }
  /// 고른 글을 한 줄로 만든다. 줄 끝에서 갈라진 영어 단어는 붙인다.
  public static func tidy(_ s: String) -> String { flat(s.replacing(/(\p{L})[-\u{2010}\u{AD}]\s*\n\s*(?=\p{Ll})/) { "\($0.output.1)" }).trimmingCharacters(in: .whitespaces) }
}
