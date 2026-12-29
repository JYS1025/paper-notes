import Foundation

/// 핵심 노트의 한 줄: 칠한 대목의 영어 원문과 앞뒤 문장. 웹 앱의 src/lib/note.ts와 같은 규칙이다.
public struct NoteRow: Identifiable, Sendable, Equatable {
  public struct Part: Sendable, Equatable { public var text: String, on: Bool; public init(_ text: String, _ on: Bool) { (self.text, self.on) = (text, on) } }
  public var mark: Mark, lang: Lang, /** 표시가 걸친 문장 */ sentences: [Int], section: String, order: Double, page: Int?, before: String, parts: [Part], after: String
  /// 원문을 찾지 못해 칠한 문장을 그대로 보여 주는 경우
  public var missing: Bool, /** 짝이 확실하지 않다 */ unsure: Bool, /** 번역본의 같은 문장 */ other: String
  public var id: String { mark.id }
}

/// 문장 안에서 칠한 글이 있는 자리를 찾는다. 띄어쓰기와 줄바꿈 하이픈 차이는 무시한다.
func cut(_ text: String, _ quote: String) -> [NoteRow.Part] {
  let want = Array(norm(quote).unicodeScalars); if want.isEmpty || want.count >= norm(text).unicodeScalars.count { return [.init(text, true)] }
  let all = Array(text); var flat: [Unicode.Scalar] = [], at: [Int] = []
  for (i, c) in all.enumerated() { for u in norm(String(c)).unicodeScalars { flat.append(u); at.append(i) } }
  guard flat.count >= want.count, let k = (0...(flat.count - want.count)).first(where: { flat[$0] == want[0] && flat[$0..<($0 + want.count)].elementsEqual(want) }) else { return [.init(text, true)] }
  let a = at[k], b = at[k + want.count - 1] + 1
  return [NoteRow.Part(String(all[..<a]), false), .init(String(all[a..<b]), true), .init(String(all[b...]), false)].filter { !$0.text.isEmpty }
}

/// 표시와 그 표시가 걸친 문장
public struct Spot: Sendable, Equatable { public var mark: Mark, lang: Lang, sentences: [Int]; public init(mark: Mark, lang: Lang, sentences: [Int]) { (self.mark, self.lang, self.sentences) = (mark, lang, sentences) } }

public func noteRows(_ spots: [Spot], _ texts: [Lang: [Sentence]], _ pairs: [Pair]) -> [NoteRow] {
  let en = texts[.en] ?? [], ko = texts[.ko] ?? []; var marked: Set<Int> = []
  func unique(_ l: [Int]) -> [Int] { l.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
  let base = spots.map { s -> (spot: Spot, ids: [Int], unsure: Bool) in
    var ids: [Int] = [], unsure = false
    if s.lang == .en { ids = s.sentences } else { for n in s.sentences { if let c = counterpart(pairs, .ko, n) { ids += c.ids; unsure = unsure || !c.sure } } }
    ids = unique(ids).filter(en.indices.contains).sorted(); marked.formUnion(ids)
    return (s, ids, unsure)
  }
  return base.map { s, ids, unsure in
    let m = s.mark, y = Double(m.bounds.minY), text = [Mark.Shape.highlight, .underline, .strikeout, .squiggly].contains(m.shape)
    let other = s.lang == .ko ? m.quote : unique(ids.flatMap { counterpart(pairs, .en, $0)?.ids ?? [] }).compactMap { ko[safe: $0]?.text }.joined(separator: " ")
    guard let a = ids.first, let b = ids.last else {
      let own = (texts[s.lang] ?? [])[safe: s.sentences.first ?? -1]
      return NoteRow(mark: m, lang: s.lang, sentences: s.sentences, section: own?.section ?? "", order: (s.lang == .en ? 0 : 1e6) + Double(m.page * 1000) + y / 10, page: s.lang == .en ? m.page : nil, before: "", parts: m.quote.isEmpty ? [] : [.init(m.quote, true)], after: "", missing: s.lang == .ko, unsure: false, other: other)
    }
    let whole = ids.map { en[$0].text }.joined(separator: " ")
    /// 같은 흐름에서 바로 앞뒤 문장. 본문 사이에 낀 그림 설명이나 각주는 건너뛴다.
    func beside(_ s: Sentence, _ step: Int) -> Sentence? {
      var n = s.n + step; while let x = en[safe: n], x.aside != s.aside { n += step }
      return en[safe: n].flatMap { $0.section == s.section && s.aside != .ref && s.aside != .float ? $0 : nil }
    }
    func near(_ s: Sentence?) -> String { s.flatMap { marked.contains($0.n) ? nil : $0.text } ?? "" }
    let next = beside(en[b], 1), then = next.flatMap { beside($0, 1) }
    return NoteRow(mark: m, lang: s.lang, sentences: s.sentences, section: en[a].section, order: Double(a) + y / 1e5, page: en[a].page, before: near(beside(en[a], -1)), parts: !text ? [.init(whole, false)] : s.lang == .en ? cut(whole, m.quote) : [.init(whole, true)],
      after: then.map { marked.contains($0.n) } ?? false ? "" : near(next), missing: false, unsure: unsure, other: other)
  }.enumerated().sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map(\.element)
}

public struct NoteLink: Sendable, Equatable { public var relation: String, title: String, reason: String; public init(relation: String, title: String, reason: String) { (self.relation, self.title, self.reason) = (relation, title, reason) } }
/// 핵심 노트를 Markdown으로 쓴다. 웹 앱이 내보내는 것과 같은 모양이다.
public func markdown(_ title: String, _ rows: [NoteRow], links: [NoteLink] = []) -> String {
  var out = ["---", "title: \(JSON.string(title).text)", "---", "", "# \(title)"], section: String?
  for r in rows {
    if r.section != section { section = r.section; out += ["", "## \(r.section.isEmpty ? "본문" : r.section)"] }
    let quote = r.parts.map { $0.on ? "==\($0.text.trimmed)==" : $0.text.trimmed }.joined(separator: " ")
    out += ["", "> " + [r.before, quote, r.after].filter { !$0.isEmpty }.joined(separator: " "), "", [r.mark.name, r.page.map { "p.\($0 + 1)" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")]
    if !r.mark.memo.isEmpty { out += ["", r.mark.memo] }
  }
  if !links.isEmpty { out += ["", "## 연결"]; for l in links { out.append("- \(l.relation): [[\(l.title)]]\(l.reason.isEmpty ? "" : " " + l.reason)") } }
  return out.joined(separator: "\n") + "\n"
}
