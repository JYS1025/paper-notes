import CoreGraphics
import Foundation
import PDFKit

/// 글자열의 한 자리가 놓인 곳. 좌표는 쪽의 왼쪽 위에서 잰다.
struct Glyph { var source: Int, x: Double, w: Double, top: Double, h: Double, size: Double, upright: Bool }
/// 쪽에서 읽은 글과, 글자열의 자리마다의 글자. 만들어 넣은 빈칸과 줄바꿈에는 글자가 없다.
struct PageRead { var page: PageText, glyphs: [Glyph?] }

/// PDFKit이 준 글자를 PDF에 적힌 차례로 다시 늘어놓고 줄을 만든다. 웹 앱이 쓰는 PDF 엔진(PDFium)과 같은 글이 나오게 맞췄다.
enum PageReader {
  static func read(_ doc: PDFDocument) -> [PageRead] {
    let raw = (0..<doc.pageCount).map { doc.page(at: $0).map(text) ?? ("", [], .zero) }, clean = unpage(unnumber(raw.map(\.0)))
    return raw.indices.map { i in
      let (_, glyphs, size) = raw[i]; var lines: [PageText.Line] = [], start = 0
      for part in clean[i].split(separator: "\n", omittingEmptySubsequences: false) {
        let s = String(part), t = s.trimmed; if !t.isEmpty { lines += boxes(t, start + (s as NSString).range(of: t).location, glyphs) }
        start += s.size + 1
      }
      return PageRead(page: PageText(text: clean[i], width: size.width, height: size.height, lines: lines), glyphs: glyphs)
    }
  }

  private struct Mark { var k: Int, text: String, lo: Double, hi: Double, tight: CGRect }
  private struct Run { var at: TextRun, marks: [Mark] = []
    var level: Bool { at.way.dx > 0.9 }
    var box: CGRect { marks.reduce(CGRect.null) { $0.union($1.tight) } }
  }

  static func text(_ page: PDFPage) -> (String, [Glyph?], CGSize) {
    let crop = page.bounds(for: .cropBox), found = page.pageRef.map(RunReader.runs) ?? []
    guard let styled = page.attributedString, styled.length > 0 else { return ("", [], crop.size) }
    let n = styled.string as NSString; var size = [Double](repeating: 0, count: n.length)
    styled.enumerateAttribute(.font, in: NSRange(location: 0, length: n.length)) { f, r, _ in if let f = f as? PlatformFont { for k in r.location..<NSMaxRange(r) { size[k] = f.pointSize } } }
    var runs = found.map { Run(at: $0) }; if runs.isEmpty { return ("", [], crop.size) }

    // 1. 글자마다 어느 조각의 몇째 글자인지 찾는다: 바닥선과 크기가 맞고 자리가 겹치는 것
    let ends = found.map { r in (lo: r.slots.map(\.lo).min() ?? 0, hi: r.slots.map(\.hi).max() ?? .infinity) }
    let rising = found.map { r in zip(r.slots, r.slots.dropFirst()).allSatisfy { $0.hi <= $1.hi && $0.lo <= $1.lo } }
    // 바닥선이 맞는 조각만 보려고 높이로 묶어 둔다
    var rows: [Int: [Int]] = [:]; for (i, r) in found.enumerated() { if abs(r.way.dx) > 0.7 { rows[Int((r.origin.y / 8).rounded(.down)), default: []].append(i) } }
    let upright = found.indices.filter { abs(found[$0].way.dx) <= 0.7 }
    var used = found.map { [Bool](repeating: false, count: $0.slots.count) }
    var glyph = 0, last = 0, lastSlot = -1, before = CGRect.null
    for k in 0..<n.length {
      let u = n.character(at: k); if u == 10 || u == 13 || (0xDC00..<0xE000).contains(u) { continue }
      guard let box = page.selection(for: NSRange(location: k, length: 1))?.bounds(for: page), box.width > 0 else { continue }
      // characterBounds는 합쳐진 글자(ﬁ)를 하나로 세어 자리가 밀린다. 고른 상자와 겹치는 것을 앞으로 나아가며 찾는다.
      var tight = CGRect.null
      for g in [glyph, glyph + 1, glyph - 1, glyph + 2, glyph - 2, glyph + 3] where g >= 0 && g < n.length {
        let b = page.characterBounds(at: g); if b.midX >= box.minX - 1 && b.midX <= box.maxX + 1 && b.minY < box.maxY + 1 && b.maxY > box.minY - 1 && b.height > 0 { tight = b; glyph = g + 1; break }
      }
      let same = box == before; before = box
      if u == 32 || u == 0xA0 { continue }
      if same && !runs[last].marks.isEmpty { runs[last].marks[runs[last].marks.count - 1].text += n.substring(with: NSRange(location: k, length: 1)); continue }
      var best = -1, slot = -1, cost = Double.infinity
      let low = Int(((box.minY - 1.5) / 8).rounded(.down)), high = Int(((box.maxY + 1.5) / 8).rounded(.down)); var near: [Int] = upright
      for q in low...high { if let r = rows[q] { near += r } }
      near.sort()
      for i in near {
        let r = found[i]
        if abs(r.size - size[k]) > 0.04 * max(r.size, 1) { continue }
        let level = abs(r.way.dx) > 0.7, off = level ? r.origin.y : r.origin.x
        if off < (level ? box.minY : box.minX) - 1.5 || off > (level ? box.maxY : box.maxX) + 1.5 { continue }
        let base = r.along(r.origin.x, r.origin.y), one = r.along(box.minX, box.minY) - base, two = r.along(box.maxX, box.maxY) - base, lo = min(one, two), hi = max(one, two)
        if hi < ends[i].lo - 1 || lo > ends[i].hi + 1 || (r.slots.isEmpty && lo < -0.7) { continue }
        var c = 0.0; if !tight.isNull && level { let d = abs(tight.midY - off - 0.25 * r.size); if d > 0.9 * r.size { c += 40 }; c += 0.3 * d }
        if r.slots.isEmpty { if c + max(0, lo) < cost { (best, slot, cost) = (i, -1, c + max(0, lo)) }; continue }
        // 다음 글자가 떨어져 있으면 PDFKit은 상자를 그 중간까지 늘리고, 뒤로 건너뛰면 뒤집는다. 그래도 한쪽 끝은 맞는다.
        var j = r.slots.count > 24 && rising[i] ? r.slots.partition { $0.hi < lo - 3.5 } : 0; j -= 1
        while j + 1 < r.slots.count {
          j += 1; let s = r.slots[j]; if s.lo > hi + 3.5 { if rising[i] { break }; continue }
          let inner: Double = abs((s.lo + s.hi - lo - hi) / 2) - max(0, (hi - lo - s.hi + s.lo) / 2)
          var d: Double = min(abs(s.lo - lo), abs(s.hi - hi), max(0, inner) + 0.4)
          if hi - lo > 1.2 * r.size { d = min(d, abs(s.lo - hi) + 0.1, abs(s.hi - lo) + 0.1) }
          if d > 3 { continue }
          var t: Double = c + d; if used[i][j] { t += 30 }; if i == last && j == lastSlot + 1 { t -= 0.6 }
          if t < cost { (best, slot, cost) = (i, j, t) }
        }
      }
      if best < 0 { best = last; slot = -1 }
      let r = found[best], base = r.along(r.origin.x, r.origin.y), one = r.along(box.minX, box.minY), two = r.along(box.maxX, box.maxY), text = n.substring(with: n.rangeOfComposedCharacterSequence(at: k))
      if tight.isNull { tight = CGRect(x: box.minX, y: r.origin.y, width: box.width, height: 0.5 * r.size) }
      if slot >= 0 { used[best][slot] = true }
      runs[best].marks.append(Mark(k: k, text: text, lo: slot >= 0 ? base + r.slots[slot].lo : min(one, two), hi: slot >= 0 ? base + r.slots[slot].hi : max(one, two), tight: tight)); (last, lastSlot) = (best, slot)
    }

    // 2. 같은 줄에서 앞뒤가 바뀐 조각은 왼쪽부터 놓는다
    var order: [Run] = [], line: [Run] = []
    for var r in runs where !r.marks.isEmpty {
      r.marks.sort { ($0.lo, $0.k) < ($1.lo, $1.k) }
      if let p = line.last {
        let step = max(p.marks.last!.hi - p.marks.last!.lo, r.marks[0].hi - r.marks[0].lo) / 2
        if abs(p.at.origin.y - r.at.origin.y) > step { order += line; line = [r] } else { line.insert(r, at: line.lastIndex { $0.at.origin.x <= r.at.origin.x }.map { $0 + 1 } ?? 0) }
      } else { line = [r] }
    }
    order += line

    // 3. 이어 붙이며 빈칸과 줄바꿈을 넣는다. 줄 끝에서 하이픈으로 갈라진 단어는 붙인다.
    var out = "", units = 0, glyphs: [Glyph?] = [], prev: Run?
    func put(_ s: String, _ g: Glyph?) { out += s; for _ in 0..<s.size { glyphs.append(g) }; units += s.size }
    func alnum(_ c: Character?) -> Bool { c.map { $0.isLetter || $0.isNumber } ?? false }
    for r in order {
      let first = r.marks[0]
      if let p = prev {
        let tail = p.marks.last!, a = p.box, b = r.box, way = r.at.way
        var fresh = abs(p.at.way.dx - way.dx) > 0.1 || abs(p.at.way.dy - way.dy) > 0.1
        if r.level && p.level {
          if a.height > 4.5 && b.height > 4.5 && max(a.minY, b.minY) >= min(a.maxY, b.maxY) { fresh = true }
          else {
            let step = max(tail.hi - tail.lo, first.hi - first.lo) / 4, dy = r.at.origin.y - p.at.origin.y, dx = r.at.origin.x - p.at.origin.x, apart = a.intersection(b)
            let near = (r.at.origin.y >= a.minY && r.at.origin.y <= a.maxY) || (p.at.origin.y >= b.minY && p.at.origin.y <= b.maxY)
            if (dy > step * 2 || dy < step * -3) && (abs(dy) >= 1 || abs(dy) > abs(dx)) { fresh = !(near && p.marks.count > 1) } else if (apart.isNull || apart.isEmpty) && a.height > 5 { fresh = !near }
          }
        }
        let gap = first.lo - tail.hi, wide = max(tail.hi - tail.lo, first.hi - first.lo), em = max(p.at.size, r.at.size), w = wide / max(em, 0.1) * 1000
        let limit = (w < 400 ? w / 2 : w < 700 ? w / 4 : w < 800 ? w / 5 : w / 6) * em / 1000
        if fresh {
          var end = out; while end.last == " " { end.removeLast() }
          if end.last == "-" || end.last == "\u{ad}", alnum(end.dropLast().last), alnum(first.text.first) { let cut = out.size - end.size + 1; out = String(end.dropLast()); glyphs.removeLast(cut); units -= cut } else { put("\n", nil) }
        } else if abs(gap) > limit && !out.hasSuffix(" ") { put(" ", nil) }
      }
      for (i, m) in r.marks.enumerated() {
        if i > 0 { let gap = m.lo - r.marks[i - 1].hi; if gap > 0.115 * r.at.size && !out.hasSuffix(" ") { put(" ", nil) } }
        let up = r.level
        var hi = r.at.origin.y + r.at.up * r.at.size, lo = r.at.origin.y - r.at.down * r.at.size
        if !up { (hi, lo) = (m.tight.maxY, m.tight.minY) } else { let slack = 0.12 * r.at.size; if m.tight.maxY > hi + slack { hi = m.tight.maxY }; if m.tight.minY < lo - slack { lo = m.tight.minY } }
        put(m.text, Glyph(source: m.k, x: (up ? m.lo : m.tight.minX) - crop.minX, w: up ? m.hi - m.lo : m.tight.width, top: crop.maxY - hi, h: hi - lo, size: r.at.size, upright: up))
      }
      prev = r
    }
    return (out, glyphs, crop.size)
  }

  private static let letters = Rx(#"\p{L}"#), lowers = Rx(#"\p{Ll}|[가-힣]"#), firsts = Rx(#"(?<!\p{L})\p{L}"#), blanks = Rx(#"\s+"#), opener = Rx(#"^[\p{Lu}0-9가-힣]"#), three = Rx(#"\p{L}{3}"#)
  /// 글자열의 한 줄이 놓인 자리. 그림 옆의 제목처럼 떨어진 글이 한 줄로 이어져 있으면 나눈다.
  private static func boxes(_ line: String, _ start: Int, _ glyphs: [Glyph?]) -> [PageText.Line] {
    func at(_ i: Int) -> Glyph? { glyphs[safe: start + i] ?? nil }
    let count = line.size
    var segments: [(x: Double, y: Double, w: Double, h: Double)] = []
    for i in 0..<count { if let g = at(i) { if let v = segments.last, abs(v.y - g.top) < 0.6, g.x >= v.x + v.w - 3, g.x - v.x - v.w < 3 * g.size { segments[segments.count - 1].w = max(v.w, g.x + g.w - v.x) } else { segments.append((g.x, g.top, g.w, g.h)) } } }
    // 글씨 크기는 글자 몇 개의 가운데 값으로 본다. 첨자나 글머리표가 섞여도 흔들리지 않는다. 작은 대문자로 쓴 제목은 단어 첫 글자의 크기를 따른다.
    let all = letters.all(line).map(\.range.location), step = max(1, all.count / 9), caps = Double(lowers.count(line)) < 0.3 * Double(all.count)
    let picked = caps ? firsts.all(line).map(\.range.location) : all.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    let tall = picked.compactMap { at($0)?.h }.filter { $0 > 0 }.sorted(), h = (caps ? tall.last : tall[safe: tall.count / 2]) ?? segments.map(\.h).max() ?? 0
    var seen: [PageText.Tail] = []
    for b in segments {
      // 제곱근이나 첨자는 높이가 달라도 오른쪽으로 이어지면 같은 줄이다
      if var v = seen.last, abs(b.y - v.y) < 0.9 * h || (abs(b.y - v.y) < 1.5 * h && b.x >= v.x + v.w - 3 && b.x - v.x - v.w < 2 * h) {
        let right = max(v.x + v.w, b.x + b.w); if b.w > v.w { v.y = b.y }; v.x = min(v.x, b.x); v.w = right - v.x; seen[seen.count - 1] = v
      } else { seen.append(.init(x: b.x, y: b.y, w: b.w)) }
    }
    let gaps = blanks.all(line).map(\.range)
    if seen.count > 1 { for m in gaps { if let a = at(m.location - 1), let b = at(NSMaxRange(m)), abs(a.top - b.top) > 1.5 * h { return boxes(line.cut(0, m.location), start, glyphs) + boxes(line.cut(NSMaxRange(m)), start + NSMaxRange(m), glyphs) } } }
    // LaTeX은 문단 앞 굵은 소제목 뒤를 글자 하나 폭만큼 띄운다. 양쪽을 맞추느라 고르게 벌어진 줄과 구별하려고 다른 빈칸과 견준다.
    var lead: Int?
    if opener.test(line) {
      let spans = gaps.filter { $0.location < 160 }.compactMap { m -> (at: Int, next: Int, w: Double)? in guard let a = at(m.location - 1), let b = at(NSMaxRange(m)), abs(a.top - b.top) < 0.3 * h else { return nil }; return (m.location, NSMaxRange(m), b.x - a.x - a.w) }
      let usual = spans.map(\.w).sorted()[safe: spans.count / 2] ?? 0
      if let wide = spans.first(where: { $0.w > 0.85 * h }), wide.at > 3, wide.at < 110, spans.count > 2, wide.w > 1.8 * usual, three.test(line.cut(0, wide.at)) { lead = start + wide.next }
    }
    let none = PageText.Tail(x: 0, y: 0, w: 0), a = seen.first ?? none
    return [.init(start: start, end: start + count, x: a.x, y: a.y, w: a.w, h: seen.isEmpty ? 0 : h, tail: seen.last ?? none, lead: lead)]
  }
}
