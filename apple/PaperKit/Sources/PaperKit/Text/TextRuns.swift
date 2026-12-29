import CoreGraphics
import Foundation

/// 쪽의 내용에 적힌 글 조각 하나. PDFKit은 글을 화면 자리로 다시 늘어놓아서, 단과 그림이 섞인 논문에서는 이 차례가 있어야 문장이 이어진다.
struct TextRun {
  struct Slot { var lo, hi: Double }
  var origin: CGPoint, /** 글이 나아가는 방향 */ way: CGVector, size: Double, /** 글씨 크기 1에 대한 글꼴의 높이와 깊이 */ up: Double, down: Double
  /// 글자마다의 자리. origin에서 way 쪽으로 잰다. 글꼴의 폭을 모르면 비어 있다.
  var slots: [Slot]
  /// 쪽 좌표의 한 점이 이 조각의 방향으로 얼마나 갔는지
  func along(_ x: Double, _ y: Double) -> Double { x * way.dx + y * way.dy }
}

final class RunReader {
  private struct Font { var up = 0.694, down = 0.2, wide = false, widths: [Int: Double] = [:], usual: Double?, unit = 0.001 }
  private struct State { var ctm: CGAffineTransform, font = Font(), size = 0.0, leading = 0.0, rise = 0.0, gap = 0.0, word = 0.0, scale = 1.0 }
  private(set) var runs: [TextRun] = []
  private var state: State, stack: [State] = [], tm = CGAffineTransform.identity, line = CGAffineTransform.identity, depth = 0, fonts: [CGPDFDictionaryRef: Font] = [:]
  private let table: CGPDFOperatorTableRef

  static func runs(of page: CGPDFPage) -> [TextRun] { let r = RunReader(); r.scan(CGPDFContentStreamCreateWithPage(page)); return r.runs }

  private init() {
    state = State(ctm: .identity); table = CGPDFOperatorTableCreate()!
    func on(_ name: String, _ f: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(table, name, f) }
    on("q") { _, i in RunReader.me(i) { $0.stack.append($0.state) } }
    on("Q") { _, i in RunReader.me(i) { if let s = $0.stack.popLast() { $0.state = s } } }
    on("cm") { s, i in RunReader.me(i) { r in if let m = RunReader.matrix(s) { r.state.ctm = m.concatenating(r.state.ctm) } } }
    on("BT") { _, i in RunReader.me(i) { $0.tm = .identity; $0.line = .identity } }
    on("Tf") { s, i in RunReader.me(i) { r in
      if let v = RunReader.number(s) { r.state.size = v }
      var name: UnsafePointer<CChar>?; if CGPDFScannerPopName(s, &name), let name { r.state.font = r.font(CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "Font", name)) }
    } }
    on("TL") { s, i in RunReader.me(i) { r in if let v = RunReader.number(s) { r.state.leading = v } } }
    on("Ts") { s, i in RunReader.me(i) { r in if let v = RunReader.number(s) { r.state.rise = v } } }
    on("Tc") { s, i in RunReader.me(i) { r in if let v = RunReader.number(s) { r.state.gap = v } } }
    on("Tw") { s, i in RunReader.me(i) { r in if let v = RunReader.number(s) { r.state.word = v } } }
    on("Tz") { s, i in RunReader.me(i) { r in if let v = RunReader.number(s) { r.state.scale = v / 100 } } }
    on("Td") { s, i in RunReader.me(i) { r in if let y = RunReader.number(s), let x = RunReader.number(s) { r.move(x, y) } } }
    on("TD") { s, i in RunReader.me(i) { r in if let y = RunReader.number(s), let x = RunReader.number(s) { r.state.leading = -y; r.move(x, y) } } }
    on("Tm") { s, i in RunReader.me(i) { r in if let m = RunReader.matrix(s) { r.tm = m; r.line = m } } }
    on("T*") { _, i in RunReader.me(i) { $0.move(0, -$0.state.leading) } }
    on("Tj") { s, i in RunReader.me(i) { $0.showString(s) } }
    on("'") { s, i in RunReader.me(i) { $0.move(0, -$0.state.leading); $0.showString(s) } }
    on("\"") { s, i in RunReader.me(i) { r in
      var t: CGPDFStringRef?; let ok = CGPDFScannerPopString(s, &t); if let v = RunReader.number(s) { r.state.gap = v }; if let v = RunReader.number(s) { r.state.word = v }
      r.move(0, -r.state.leading); if ok, let t { r.show([(RunReader.bytes(t), 0)]) }
    } }
    on("TJ") { s, i in RunReader.me(i) { r in
      var a: CGPDFArrayRef?; guard CGPDFScannerPopArray(s, &a), let a else { return }
      var parts: [([UInt8], Double)] = []
      for k in 0..<CGPDFArrayGetCount(a) { var t: CGPDFStringRef?, v: CGPDFReal = 0; if CGPDFArrayGetString(a, k, &t), let t { parts.append((RunReader.bytes(t), 0)) } else if CGPDFArrayGetNumber(a, k, &v) { parts.append(([], Double(v))) } }
      r.show(parts)
    } }
    on("Do") { s, i in RunReader.me(i) { $0.form(s) } }
  }
  deinit { CGPDFOperatorTableRelease(table) }

  private static func me(_ info: UnsafeMutableRawPointer?, _ f: (RunReader) -> Void) { if let info { f(Unmanaged<RunReader>.fromOpaque(info).takeUnretainedValue()) } }
  private static func number(_ s: CGPDFScannerRef) -> Double? { var v: CGPDFReal = 0; return CGPDFScannerPopNumber(s, &v) ? Double(v) : nil }
  private static func matrix(_ s: CGPDFScannerRef) -> CGAffineTransform? {
    guard let f = number(s), let e = number(s), let d = number(s), let c = number(s), let b = number(s), let a = number(s) else { return nil }
    return CGAffineTransform(a: a, b: b, c: c, d: d, tx: e, ty: f)
  }
  private static func bytes(_ s: CGPDFStringRef) -> [UInt8] { CGPDFStringGetBytePtr(s).map { Array(UnsafeBufferPointer(start: $0, count: CGPDFStringGetLength(s))) } ?? [] }
  private func scan(_ content: CGPDFContentStreamRef) {
    let s = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
    CGPDFScannerScan(s); CGPDFScannerRelease(s); CGPDFContentStreamRelease(content)
  }
  private func move(_ x: Double, _ y: Double) { line = CGAffineTransform(translationX: x, y: y).concatenating(line); tm = line }
  private func showString(_ s: CGPDFScannerRef) { var t: CGPDFStringRef?; if CGPDFScannerPopString(s, &t), let t { show([(Self.bytes(t), 0)]) } }

  /// 글을 쓴다. 숫자는 다음 글자를 당기거나 미는 폭이다.
  private func show(_ parts: [([UInt8], Double)]) {
    let m = tm.concatenating(state.ctm), k = (m.a * m.a + m.b * m.b).squareRoot(), tall = (m.c * m.c + m.d * m.d).squareRoot(), f = state.font, size = state.size
    var at = 0.0, slots: [TextRun.Slot] = [], known = true
    for (bytes, shift) in parts {
      if bytes.isEmpty { at -= shift / 1000 * size * state.scale; continue }
      for i in stride(from: 0, to: bytes.count - (f.wide ? 1 : 0), by: f.wide ? 2 : 1) {
        let code = f.wide ? Int(bytes[i]) << 8 | Int(bytes[i + 1]) : Int(bytes[i])
        guard let w = f.widths[code] ?? f.usual else { known = false; continue }
        let width = w * f.unit * size * state.scale, blank = !f.wide && code == 32
        if !blank { slots.append(.init(lo: at * k, hi: (at + width) * k)) }
        at += width + (state.gap + (blank ? state.word : 0)) * state.scale
      }
    }
    if k > 0, tall > 0, parts.contains(where: { !$0.0.isEmpty }) {
      runs.append(TextRun(origin: CGPoint(x: 0, y: state.rise).applying(m), way: CGVector(dx: m.a / k, dy: m.b / k), size: abs(size) * tall, up: f.up, down: f.down, slots: known ? slots : []))
    }
    tm = CGAffineTransform(translationX: at, y: 0).concatenating(tm)
  }

  private func font(_ object: CGPDFObjectRef?) -> Font {
    var dict: CGPDFDictionaryRef?, list: CGPDFArrayRef?, table: CGPDFArrayRef?, inner: CGPDFDictionaryRef?, info: CGPDFDictionaryRef?, v: CGPDFReal = 0, first: CGPDFInteger = 0, name: UnsafePointer<CChar>?
    guard let object, CGPDFObjectGetValue(object, .dictionary, &dict), let dict else { return Font() }
    if let f = fonts[dict] { return f }
    var f = Font(); let kind = CGPDFDictionaryGetName(dict, "Subtype", &name) ? name.map { String(cString: $0) } : nil
    if kind == "Type0", CGPDFDictionaryGetArray(dict, "DescendantFonts", &list), let list, CGPDFArrayGetDictionary(list, 0, &inner), let inner {
      f.wide = true
      // 글자 번호가 곧 글꼴 번호일 때만 폭을 안다
      if CGPDFDictionaryGetName(dict, "Encoding", &name), let name, String(cString: name).hasPrefix("Identity") {
        f.usual = CGPDFDictionaryGetNumber(inner, "DW", &v) ? Double(v) : 1000
        if CGPDFDictionaryGetArray(inner, "W", &table), let list = table {
          var i = 0; let n = CGPDFArrayGetCount(list)
          while i + 1 < n {
            var a: CGPDFInteger = 0, b: CGPDFInteger = 0, group: CGPDFArrayRef?; guard CGPDFArrayGetInteger(list, i, &a) else { break }
            if CGPDFArrayGetArray(list, i + 1, &group), let group { for j in 0..<CGPDFArrayGetCount(group) where CGPDFArrayGetNumber(group, j, &v) { f.widths[a + j] = Double(v) }; i += 2 }
            else if i + 2 < n, CGPDFArrayGetInteger(list, i + 1, &b), CGPDFArrayGetNumber(list, i + 2, &v), b >= a, b - a < 70000 { for c in a...b { f.widths[c] = Double(v) }; i += 3 } else { break }
          }
        }
      }
    } else {
      if CGPDFDictionaryGetArray(dict, "Widths", &list), let list { _ = CGPDFDictionaryGetInteger(dict, "FirstChar", &first); for j in 0..<CGPDFArrayGetCount(list) where CGPDFArrayGetNumber(list, j, &v) { f.widths[first + j] = Double(v) } }
      if kind == "Type3", CGPDFDictionaryGetArray(dict, "FontMatrix", &list), let list, CGPDFArrayGetNumber(list, 0, &v) {
        f.unit = abs(Double(v)); // 그림으로 그린 글꼴. Chrome이 만든 한국어 PDF의 굵은 제목이 이렇다.
        (f.up, f.down) = (0.74, 0.19)
        var lo: CGPDFReal = 0, hi: CGPDFReal = 0; if CGPDFDictionaryGetArray(dict, "FontBBox", &table), let box = table, CGPDFArrayGetNumber(box, 1, &lo), CGPDFArrayGetNumber(box, 3, &hi) , hi - lo > 0 { (f.up, f.down) = (max(0, Double(hi)) * f.unit, max(0, -Double(lo)) * f.unit) }
      }
    }
    if CGPDFDictionaryGetDictionary(inner ?? dict, "FontDescriptor", &info), let info {
      var a: CGPDFReal = 0, b: CGPDFReal = 0
      if CGPDFDictionaryGetNumber(info, "Ascent", &a), CGPDFDictionaryGetNumber(info, "Descent", &b), a != 0 || b != 0 { (f.up, f.down) = (abs(Double(a)) / 1000, abs(Double(b)) / 1000) }
      if !f.wide, !f.widths.isEmpty, CGPDFDictionaryGetNumber(info, "MissingWidth", &v) { f.usual = Double(v) }
    }
    fonts[dict] = f; return f
  }
  /// 그림처럼 따로 묶어 둔 내용
  private func form(_ s: CGPDFScannerRef) {
    var name: UnsafePointer<CChar>?, stream: CGPDFStreamRef?, kind: UnsafePointer<CChar>?
    guard depth < 12, CGPDFScannerPopName(s, &name), let name, let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "XObject", name), CGPDFObjectGetValue(object, .stream, &stream), let stream, let d = CGPDFStreamGetDictionary(stream), CGPDFDictionaryGetName(d, "Subtype", &kind), let kind, String(cString: kind) == "Form" else { return }
    var box: CGPDFArrayRef?, resources: CGPDFDictionaryRef?; let keep = (state, stack, tm, line); stack = []
    if CGPDFDictionaryGetArray(d, "Matrix", &box), let box {
      var v = [CGPDFReal](repeating: 0, count: 6); for i in 0..<6 { _ = CGPDFArrayGetNumber(box, i, &v[i]) }
      state.ctm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(state.ctm)
    }
    depth += 1
    if CGPDFDictionaryGetDictionary(d, "Resources", &resources), let resources { scan(CGPDFContentStreamCreateWithStream(stream, resources, CGPDFScannerGetContentStream(s))) }
    depth -= 1; (state, stack, tm, line) = keep
  }
}
