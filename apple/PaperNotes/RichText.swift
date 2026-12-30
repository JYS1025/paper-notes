import PaperKit
import SwiftUI

/// AI가 쓴 글을 굵은 글씨와 수식이 풀린 Text로 만든다.
extension Text {
  /// names이면 "초기화: …"처럼 이름으로 시작하는 줄의 이름을 굵게 한다. open은 아직 받는 중인 글이다.
  init(rich s: String, size: CGFloat, weight: Font.Weight = .regular, names: Bool = false, open: Bool = false) {
    var runs = Rich.runs(s, open: open)
    if names, let first = runs.first, !first.math, !first.bold, !first.code, let c = first.text.firstIndex(of: ":"), first.text.distance(from: first.text.startIndex, to: c) <= 30, !first.text[..<c].contains(where: { ".?!".contains($0) }) {
      let cut = first.text.index(after: c); runs.replaceSubrange(0..<1, with: [Rich.Run(String(first.text[..<cut]), bold: true), Rich.Run(String(first.text[cut...]))].filter { !$0.text.isEmpty })
    }
    var out = Text(verbatim: "")
    for (i, r) in runs.enumerated() {
      if r.math {
        let list = MathText.pieces(r.text, size: size)
        if list.isEmpty { out = out + Text(verbatim: r.text); continue }
        for (k, p) in list.enumerated() {
          // 그림은 밑줄 위에 놓이므로, 밑줄 아래로 내려가는 만큼 끌어내린다. 조각 사이에서는 줄을 바꿔도 된다.
          out = out + (k > 0 ? Text(verbatim: "\u{200B}") : Text(verbatim: "")) + Text(Image(p.image, scale: p.scale, label: Text(verbatim: r.text)).renderingMode(.template)).baselineOffset(-p.drop)
        }
        // 뒤에 붙은 조사가 혼자 다음 줄로 떨어지지 않게 한다
        if i + 1 < runs.count, let n = runs[i + 1].text.first, !n.isWhitespace { out = out + Text(verbatim: "\u{2060}") }
        continue
      }
      var a = AttributedString(r.text); let w: Font.Weight = r.bold ? (weight == .regular ? .semibold : .bold) : weight
      a.font = r.code ? .system(size: size * 0.92, weight: w, design: .monospaced) : r.italic ? .system(size: size, weight: w).italic() : .system(size: size, weight: w)
      if r.code { a.backgroundColor = Theme.fill }
      out = out + Text(a)
    }
    self = out
  }
}
