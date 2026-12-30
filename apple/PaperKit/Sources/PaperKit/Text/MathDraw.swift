import CoreGraphics
import CoreText
import Foundation

/// 읽은 수식의 자리를 잡고 그린다. 크기와 간격은 TeX의 규칙을 따르되, 글 사이에 놓이므로 늘 문장용 모양을 쓴다.
extension MathText {
  /// 수식 하나를 글자 크기에 맞춘 그림들로 만든다. 한 번 만든 것은 다시 쓴다.
  public static func pieces(_ tex: String, size: CGFloat) -> [Piece] {
    let key = "\(size)|\(tex)" as NSString; if let k = kept.object(forKey: key) { return k.pieces }
    var p = Parser(tex); let made = Painter(size: size * 1.08).pieces(p.row(.italic)); kept.setObject(Kept(made), forKey: key); return made
  }
  private final class Kept: Sendable { let pieces: [Piece]; init(_ p: [Piece]) { pieces = p } }
  nonisolated(unsafe) private static let kept: NSCache<NSString, Kept> = { let c = NSCache<NSString, Kept>(); c.countLimit = 2000; return c }()

  /// 자리를 잡은 한 덩이. 밑줄을 0으로 두고 위로 up, 아래로 down만큼 차지한다.
  struct Box { var w: CGFloat = 0, up: CGFloat = 0, down: CGFloat = 0, /** 기울어진 글자가 자기 폭 밖으로 나간 길이 */ lean: CGFloat = 0, /** 잉크의 가장 낮은 자리 */ low: CGFloat = 0, plain = false, kind = Kind.ord, paint: (CGContext, CGFloat, CGFloat) -> Void = { _, _, _ in } }

  struct Painter {
    let size: CGFloat
    private func font(_ s: CGFloat) -> CTFont { CTFontCreateWithName("STIXTwoMath-Regular" as CFString, s, nil) }
    /// 등호와 분수의 가로줄이 놓이는 높이
    private func axis(_ s: CGFloat) -> CGFloat { s * 0.258 }
    private func rule(_ s: CGFloat) -> CGFloat { max(0.6, s * 0.052) }
    private func small(_ s: CGFloat) -> CGFloat { max(size * 0.52, s * 0.72) }

    func text(_ t: String, _ s: CGFloat, _ k: Kind = .ord) -> Box {
      let a = NSAttributedString(string: t, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(s), NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]), l = CTLineCreateWithAttributedString(a)
      let w = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)), b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds), ink = b.isNull || b.isInfinite ? .zero : b
      nonisolated(unsafe) let line = l
      return Box(w: w, up: max(0, ink.maxY), down: max(0, -ink.minY), lean: max(0, ink.maxX - w), low: ink.minY, plain: true, kind: k) { c, x, y in c.textMatrix = .identity; c.textPosition = CGPoint(x: x, y: y); CTLineDraw(line, c) }
    }

    func box(_ n: Node, _ s: CGFloat, _ deep: Bool = false) -> Box {
      switch n {
      case .sym(let t, .op): return centered(text(t, s * (deep ? 1 : 1.3)), s, .op)
      case .sym(let t, let k): return text(t, s, k)
      case .word(let t, let k): return text(t, s, k)
      case .space(let g): return Box(w: g * s)
      case .row(let l): return row(l, s, deep)
      case .script(let b, let sub, let sup): return script(box(b, s, deep), sub, sup, s)
      case .frac(let a, let b, let bar): return fraction(box(a, small(s), true), box(b, small(s), true), bar, s)
      case .root(let a, let d): return root(box(a, s, deep), d.map { box($0, small(small(s)), true) }, s)
      case .fence(let l, let a, let r): return fence(l, box(a, s, deep), r, s)
      case .accent(let t, let a): return accent(t, box(a, s, deep), s)
      case .line(let a, let under): return lined(box(a, s, deep), under, s)
      case .stack(let a, let over, let under): return stack(box(a, s, deep), over.map { box($0, small(s), true) }, under.map { box($0, small(s), true) }, s)
      case .grid(let r, let left): return grid(r.map { $0.map { box($0, r.count > 1 ? s * 0.86 : s, deep) } }, left, s)
      }
    }

    // MARK: 한 줄

    /// 덩이들과 그 앞에 둘 간격
    private func spaced(_ l: [Node], _ s: CGFloat, _ deep: Bool) -> [(gap: CGFloat, box: Box)] {
      var boxes = l.map { n -> Box in var b = box(n, s, deep); b.kind = kind(n); return b }
      for i in boxes.indices where boxes[i].kind == .bin {
        // 앞뒤에 더할 것이 없는 +와 -는 부호다
        let prev = i > 0 ? boxes[i - 1].kind : nil, next = i + 1 < boxes.count ? boxes[i + 1].kind : nil
        if prev == nil || [.bin, .op, .rel, .open, .punct].contains(prev!) || next == nil || [.rel, .close, .punct].contains(next!) { boxes[i].kind = .ord }
      }
      var out: [(CGFloat, Box)] = [], last: Kind?
      for (i, b) in boxes.enumerated() {
        if case .space = l[i] { out.append((0, b)); last = nil; continue }
        out.append((last.map { gap($0, b.kind, s, deep) } ?? 0, b)); last = b.kind
      }
      return out
    }
    private func kind(_ n: Node) -> Kind { switch n { case .sym(_, let k), .word(_, let k): k; case .script(let b, _, _), .stack(let b, _, _): kind(b); case .row(let l): l.count == 1 ? kind(l[0]) : .ord; default: .ord } }
    private func gap(_ a: Kind, _ b: Kind, _ s: CGFloat, _ deep: Bool) -> CGFloat {
      let thin = s * 0.167; if a == .op || b == .op { return a == .open || b == .close || b == .punct || a == .bin || a == .rel ? (deep ? 0 : a == .bin ? s * 0.222 : a == .rel ? s * 0.278 : 0) : b == .open ? 0 : thin }
      if deep { return 0 }; if a == .rel || b == .rel { return a == .rel && b == .rel ? 0 : s * 0.278 }; if a == .bin || b == .bin { return s * 0.222 }; return a == .punct ? thin : 0
    }
    private func join(_ l: [(gap: CGFloat, box: Box)]) -> Box {
      var w: CGFloat = 0, up: CGFloat = 0, down: CGFloat = 0, at: [(CGFloat, Box)] = []
      for (g, b) in l { w += g; at.append((w, b)); w += b.w; up = max(up, b.up); down = max(down, b.down) }
      let all = at; return Box(w: w, up: up, down: down, lean: l.last?.box.lean ?? 0, low: -down, plain: l.count == 1 && l[0].box.plain) { c, x, y in for (dx, b) in all { b.paint(c, x + dx, y) } }
    }
    private func row(_ l: [Node], _ s: CGFloat, _ deep: Bool) -> Box { join(spaced(l, s, deep)) }

    // MARK: 짜임

    private func shifted(_ b: Box, _ dy: CGFloat) -> Box { var o = b; o.up = max(0, b.up + dy); o.down = max(0, b.down - dy); o.low += dy; o.plain = false; let p = b.paint; o.paint = { c, x, y in p(c, x, y + dy) }; return o }
    private func centered(_ b: Box, _ s: CGFloat, _ k: Kind) -> Box { var o = shifted(b, axis(s) - (b.up + (b.down > 0 ? -b.down : b.low)) / 2); o.kind = k; return o }

    private func script(_ b: Box, _ sub: Node?, _ sup: Node?, _ s: CGFloat) -> Box {
      let lo = sub.map { box($0, small(s), true) }, hi = sup.map { box($0, small(s), true) }
      let raise = b.plain ? s * 0.4 : max(s * 0.4, b.up - s * 0.24); var fall = b.plain ? max(s * 0.18, b.down * 0.6) : max(s * 0.2, b.down + s * 0.08)
      if let lo, let hi { let room = (raise - hi.down) - (lo.up - fall); if room < s * 0.14 { fall += s * 0.14 - room } }
      let from = b.w + s * 0.03, wide = max(lo.map { $0.w } ?? 0, hi.map { $0.w + b.lean } ?? 0), drop = fall
      return Box(w: from + wide + s * 0.03, up: max(b.up, hi.map { raise + $0.up } ?? 0), down: max(b.down, lo.map { drop + $0.down } ?? 0), kind: b.kind) { c, x, y in b.paint(c, x, y); lo?.paint(c, x + from, y - drop); hi?.paint(c, x + from + b.lean, y + raise) }
    }
    private func fraction(_ a: Box, _ b: Box, _ bar: Bool, _ s: CGFloat) -> Box {
      let r = rule(s), g = s * 0.11, mid = axis(s), side = s * 0.1, w = max(a.w + a.lean, b.w + b.lean), ay = mid + r / 2 + g + a.down, by = mid - r / 2 - g - b.up
      return Box(w: w + side * 2, up: ay + a.up, down: b.down - by) { c, x, y in
        a.paint(c, x + side + (w - a.w) / 2, y + ay); b.paint(c, x + side + (w - b.w) / 2, y + by); if bar { c.fill(CGRect(x: x + side / 2, y: y + mid - r / 2, width: w + side, height: r)) }
      }
    }
    private func root(_ a: Box, _ d: Box?, _ s: CGFloat) -> Box {
      let r = rule(s), top = max(a.up, s * 0.5) + s * 0.1, foot = -max(a.down, s * 0.06), hook = s * 0.52, pre = max(0, (d?.w ?? 0) - s * 0.2), lift = foot + (top - foot) * 0.55
      return Box(w: pre + hook + a.w + a.lean + s * 0.08, up: max(top + r, d.map { lift + $0.up } ?? 0), down: -foot + r / 2) { c, x, y in
        let o = x + pre; c.saveGState(); c.setLineJoin(.miter); c.setLineCap(.butt); let half = foot + (top - foot) * 0.42
        c.setLineWidth(r); c.move(to: CGPoint(x: o + s * 0.05, y: y + half - s * 0.05)); c.addLine(to: CGPoint(x: o + s * 0.14, y: y + half)); c.strokePath()
        c.setLineWidth(r * 1.7); c.move(to: CGPoint(x: o + s * 0.13, y: y + half)); c.addLine(to: CGPoint(x: o + s * 0.27, y: y + foot)); c.strokePath()
        c.setLineWidth(r); c.move(to: CGPoint(x: o + s * 0.27, y: y + foot)); c.addLine(to: CGPoint(x: o + hook - s * 0.04, y: y + top + r / 2)); c.addLine(to: CGPoint(x: o + hook + a.w + a.lean + s * 0.05, y: y + top + r / 2)); c.strokePath(); c.restoreGState()
        d?.paint(c, x, y + lift); a.paint(c, o + hook, y)
      }
    }
    /// 안의 높이에 맞춰 늘인 괄호
    private func bracket(_ t: String, _ tall: CGFloat, _ s: CGFloat) -> Box {
      if t == "." || t.isEmpty { return Box(w: s * 0.06) }
      let b = text(t, s), g = b.up - b.low, k = max(1, tall / max(g, 1)); if k < 1.08 { return b }
      let kx = min(1.35, 1 + (k - 1) * 0.22), center = (b.up + b.low) / 2, mid = axis(s), p = b.paint
      return Box(w: b.w * kx, up: mid + g * k / 2, down: g * k / 2 - mid) { c, x, y in c.saveGState(); c.translateBy(x: x, y: y + mid); c.scaleBy(x: kx, y: k); p(c, 0, -center); c.restoreGState() }
    }
    private func fence(_ l: String, _ a: Box, _ r: String, _ s: CGFloat) -> Box { let tall = 2 * max(a.up - axis(s), a.down + axis(s)) * 0.98, b = bracket(l, tall, s), e = bracket(r, tall, s); return join([(0, b), (0, a), (a.lean * 0.5, e)]) }
    private func accent(_ t: String, _ a: Box, _ s: CGFloat) -> Box {
      let m = text(t, t == "→" ? s * 0.62 : s), dy = a.up + s * 0.07 - m.low, dx = (a.w - m.w) / 2 + (a.plain ? s * 0.06 : 0), top = dy + m.up
      return Box(w: a.w, up: top, down: a.down, lean: a.lean, low: a.low, kind: a.kind) { c, x, y in a.paint(c, x, y); m.paint(c, x + dx, y + dy) }
    }
    private func lined(_ a: Box, _ under: Bool, _ s: CGFloat) -> Box {
      let r = rule(s), g = s * 0.1, y0 = under ? -a.down - g - r : a.up + g; return Box(w: a.w, up: under ? a.up : y0 + r, down: under ? a.down + g + r : a.down, lean: a.lean, low: a.low) { c, x, y in a.paint(c, x, y); c.fill(CGRect(x: x + s * 0.04, y: y + y0, width: max(1, a.w + a.lean - s * 0.04), height: r)) }
    }
    private func stack(_ a: Box, _ over: Box?, _ under: Box?, _ s: CGFloat) -> Box {
      let w = max(a.w, over?.w ?? 0, under?.w ?? 0), g = s * 0.1, uy = over.map { a.up + g + $0.down } ?? 0, dy = under.map { -a.down - g - $0.up } ?? 0
      return Box(w: w, up: over.map { uy + $0.up } ?? a.up, down: under.map { $0.down - dy } ?? a.down, kind: a.kind) { c, x, y in a.paint(c, x + (w - a.w) / 2, y); if let over { over.paint(c, x + (w - over.w) / 2, y + uy) }; if let under { under.paint(c, x + (w - under.w) / 2, y + dy) } }
    }
    private func grid(_ rows: [[Box]], _ left: Bool, _ s: CGFloat) -> Box {
      let cols = rows.map(\.count).max() ?? 0; guard cols > 0 else { return Box() }
      let ws = (0..<cols).map { k in rows.map { k < $0.count ? $0[k].w + $0[k].lean : 0 }.max() ?? 0 }, gx = s * 0.8, gy = s * 0.3, hs = rows.map { r in (up: max(s * 0.6, r.map(\.up).max() ?? 0), down: max(s * 0.18, r.map(\.down).max() ?? 0)) }
      let tall = hs.reduce(0) { $0 + $1.up + $1.down } + gy * CGFloat(rows.count - 1), top = axis(s) + tall / 2
      return Box(w: ws.reduce(0, +) + gx * CGFloat(cols - 1), up: top, down: tall - top) { c, x, y in
        var yy = y + top; for (i, r) in rows.enumerated() { yy -= hs[i].up; var xx = x; for (k, b) in r.enumerated() { b.paint(c, left ? xx : xx + (ws[k] - b.w) / 2, yy); xx += ws[k] + gx }; yy -= hs[i].down + gy }
      }
    }

    // MARK: 그림으로

    func pieces(_ n: Node) -> [Piece] {
      var flat: [Node] = []; func open(_ n: Node) { if case .row(let l) = n { l.forEach(open) } else { flat.append(n) } }; open(n)
      let l = spaced(flat, size, false); var out: [Piece] = [], run: [(gap: CGFloat, box: Box)] = []
      for (i, x) in l.enumerated() {
        run.append(x)
        // 다음 줄로 넘어가도 되는 곳은 등호와 더하기 뒤다
        if [.rel, .bin].contains(x.box.kind), i + 1 < l.count, i > 0 { run.append((l[i + 1].gap, Box())); if let p = image(join(run)) { out.append(p) }; run = [] }
        else if run.count == 1, !out.isEmpty { run[0].gap = 0 }
      }
      if !run.isEmpty, let p = image(join(run)) { out.append(p) }
      return out
    }
    private func image(_ b: Box) -> Piece? {
      let pad: CGFloat = 0.5, scale: CGFloat = 3, w = b.w + b.lean + pad * 2, up = b.up + pad, down = max(0, b.down) + pad, W = Int((w * scale).rounded(.up)), H = Int(((up + down) * scale).rounded(.up))
      guard W > 0, H > 0, W < 12_000, H < 4000, let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
      c.scaleBy(x: scale, y: scale); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.setStrokeColor(CGColor(gray: 0, alpha: 1)); b.paint(c, pad, down)
      return c.makeImage().map { Piece(image: $0, size: CGSize(width: CGFloat(W) / scale, height: CGFloat(H) / scale), drop: down, scale: scale) }
    }
  }
}
