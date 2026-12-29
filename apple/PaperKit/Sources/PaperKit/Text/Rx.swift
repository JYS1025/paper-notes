import Foundation

/// 웹 앱의 규칙을 그대로 옮기려고 쓰는 정규식. 자리는 모두 UTF-16으로 센다.
/// JavaScript와 다른 점: 글의 끝은 `$` 대신 `\z`로, 낱말 경계는 `\b` 대신 앞뒤 글자를 직접 본다.
struct Rx: @unchecked Sendable {
  struct Match { var range: NSRange, groups: [String?]; subscript(_ i: Int) -> String { groups[i] ?? "" } }
  private let re: NSRegularExpression
  init(_ pattern: String, i: Bool = false) { re = try! NSRegularExpression(pattern: pattern, options: i ? .caseInsensitive : []) }

  func test(_ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(location: 0, length: s.utf16.count)) != nil }
  func first(_ s: String) -> Match? { re.firstMatch(in: s, range: NSRange(location: 0, length: s.utf16.count)).map { Self.read($0, s as NSString) } }
  func all(_ s: String) -> [Match] { let n = s as NSString; return re.matches(in: s, range: NSRange(location: 0, length: n.length)).map { Self.read($0, n) } }
  func count(_ s: String) -> Int { re.numberOfMatches(in: s, range: NSRange(location: 0, length: s.utf16.count)) }
  func replace(_ s: String, _ template: String) -> String { re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: s.utf16.count), withTemplate: template) }
  func replace(_ s: String, _ make: (Match) -> String) -> String {
    let n = s as NSString, found = re.matches(in: s, range: NSRange(location: 0, length: n.length)); if found.isEmpty { return s }
    var out = "", at = 0
    for m in found { out += n.substring(with: NSRange(location: at, length: m.range.location - at)) + make(Self.read(m, n)); at = NSMaxRange(m.range) }
    return out + n.substring(from: at)
  }
  private static func read(_ m: NSTextCheckingResult, _ n: NSString) -> Match { Match(range: m.range, groups: (0..<m.numberOfRanges).map { let r = m.range(at: $0); return r.location == NSNotFound ? nil : n.substring(with: r) }) }
}

extension String {
  /// JavaScript의 slice처럼 UTF-16 자리로 자른다
  func cut(_ a: Int, _ b: Int? = nil) -> String { let n = self as NSString, e = min(n.length, b ?? n.length), s = min(max(0, a), e); return n.substring(with: NSRange(location: s, length: e - s)) }
  var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
  var pieces: [Substring] { split(whereSeparator: \.isWhitespace) }
  var size: Int { utf16.count }
}
extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
extension Array {
  /// 앞쪽에 모여 있는, 조건에 맞는 것의 수. 이진 탐색으로 찾는다.
  func partition(_ before: (Element) -> Bool) -> Int { var a = 0, b = count; while a < b { let m = (a + b) / 2; if before(self[m]) { a = m + 1 } else { b = m } }; return a }
}
