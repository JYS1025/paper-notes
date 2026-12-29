import PaperKit
import PDFKit

/// 글이 없는 자리에 붙인 메모의 표시. PDFKit이 그려 주는 메모지 그림 대신 직접 그린다.
/// 왼쪽 아래만 뾰족한 둥근 핀이고, 메모를 쓰면 채워지고 비어 있으면 테두리만 남는다.
/// 화면과 프린트에만 쓴다. 내보내는 PDF에는 다른 앱도 읽는 보통 메모를 넣는다.
final class Pin: PDFAnnotation {
  private let written: Bool, turned: CGFloat
  /// 쪽을 돌려 놓은 PDF에서도 똑바로 보이게 돌린 만큼 되돌린다
  init(_ m: Mark, on p: PDFPage) {
    (written, turned) = (!m.memo.isEmpty, CGFloat(p.rotation) * .pi / 180)
    super.init(bounds: Mark.out(m.bounds, p), forType: .stamp, withProperties: nil); isReadOnly = true
  }
  required init?(coder: NSCoder) { fatalError() }

  private static func color(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
  private static func shape(_ size: CGFloat, tip: CGFloat = 2) -> CGPath {
    let r = size / 2, p = CGMutablePath(); p.move(to: CGPoint(x: 0, y: r))
    for (corner, end, round) in [((r, r), (r, 0), r), ((r, -r), (0, -r), r), ((-r, -r), (-r, 0), tip), ((-r, r), (0, r), r)] as [((CGFloat, CGFloat), (CGFloat, CGFloat), CGFloat)] { p.addArc(tangent1End: CGPoint(x: corner.0, y: corner.1), tangent2End: CGPoint(x: end.0, y: end.1), radius: round) }
    p.closeSubpath(); return p
  }
  override func draw(with box: PDFDisplayBox, in c: CGContext) {
    c.saveGState(); defer { c.restoreGState() }
    // PDFKit은 쪽의 회전과 잘라낸 여백을 적용하지 않고 넘겨준다
    page?.transform(c, for: box)
    c.translateBy(x: bounds.midX, y: bounds.midY); c.rotate(by: turned); c.setLineCap(.round)
    if written {
      c.addPath(Self.shape(16)); c.setFillColor(Self.color(0xffcf1f)); c.fillPath()
      c.setStrokeColor(Self.color(0x1d1d1f, 0.88)); c.setLineWidth(1.4)
      for (y, length) in [(1.8, 6.6), (-1.8, 4.2)] as [(CGFloat, CGFloat)] { c.move(to: CGPoint(x: -3.3, y: y)); c.addLine(to: CGPoint(x: -3.3 + length, y: y)) }
      c.strokePath()
    } else {
      c.addPath(Self.shape(16)); c.setFillColor(Self.color(0xffffff)); c.fillPath()
      c.addPath(Self.shape(14.4)); c.setStrokeColor(Self.color(0xffc61a)); c.setLineWidth(1.6); c.strokePath()
    }
  }
}
