import CoreGraphics
import Foundation
import GRDB
import PDFKit

/// 칠하는 도구. 색은 웹 앱의 src/lib/kinds.ts와 같다.
public enum Pen: String, Sendable, CaseIterable, Identifiable {
  case key, method, result, question, underline
  public var id: String { rawValue }
  public static let highlights: [Pen] = [.key, .method, .result, .question]
  public var name: String { switch self { case .key: "핵심"; case .method: "방법"; case .result: "결과"; case .question: "의문"; case .underline: "밑줄" } }
  public var color: String { switch self { case .key: "#ffe066"; case .method: "#a8e6a1"; case .result: "#a7d3ff"; case .question: "#ffb3cc"; case .underline: "#d70015" } }
  public init?(color: String?) { guard let p = Self.highlights.first(where: { $0.color == color?.lowercased() }) else { return nil }; self = p }
}

/// PDF에 남긴 표시 하나. 자리는 쪽의 왼쪽 위에서 잰 점 단위고, 돌린 쪽도 돌리기 전 좌표다.
public struct Mark: Identifiable, Sendable, Equatable {
  public enum Shape: String, Sendable { case highlight, underline, strikeout, squiggly, ink, text, other }
  public var id: String, page: Int, shape: Shape, color: String, memo: String, quote: String, rects: [CGRect], strokes: [[CGPoint]], width: Double, created: Double, kind: Pen?
  /// 다른 앱에서 칠한 색은 웹 앱이 가장 가까운 종류로 정해 둔 것을 따른다
  public var pen: Pen? { shape == .underline ? .underline : shape == .highlight ? Pen(color: color) ?? kind : nil }
  public var name: String { switch shape { case .highlight: pen?.name ?? "형광펜"; case .underline: "밑줄"; case .strikeout: "취소선"; case .squiggly: "물결 밑줄"; case .ink: "필기"; case .text: "메모"; case .other: "표시" } }
  public var bounds: CGRect { rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) } }

  init?(id: String, page: Int, quote: String, created: Double, kind: Pen?, _ d: JSON) {
    guard d != .null else { return nil }
    (self.id, self.page, self.quote, self.created, self.kind) = (id, page, quote, created, kind)
    shape = d["subtype"].string.flatMap(Shape.init) ?? .other; color = d["color"].string ?? "#ffe066"; memo = d["contents"].string ?? ""; width = d["strokeWidth"].double ?? 1.8
    func point(_ p: JSON) -> CGPoint { CGPoint(x: p["x"].double ?? 0, y: p["y"].double ?? 0) }
    let r = d["rect"], whole = CGRect(x: r["x"].double ?? 0, y: r["y"].double ?? 0, width: r["width"].double ?? 0, height: r["height"].double ?? 0)
    let quads = d["quadPoints"].array.map { q in ["upperLeft", "upperRight", "lowerLeft", "lowerRight"].map { point(q[$0]) }.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) } }.filter { !$0.isNull }
    rects = quads.isEmpty ? [whole] : quads
    strokes = d["inkList"].array.map { $0.array.map(point) }
  }
}

extension Mark {
  /// 쪽 좌표(왼쪽 아래에서 잰다)로 옮긴 상자
  public static func out(_ r: CGRect, _ p: PDFPage) -> CGRect { let b = p.bounds(for: .cropBox); return CGRect(x: b.minX + r.minX, y: b.maxY - r.maxY, width: r.width, height: r.height) }
  /// 화면에 그리고 내보낼 때 쓰는 PDF 주석
  public func annotation(on p: PDFPage) -> PDFAnnotation? {
    let kind: PDFAnnotationSubtype = switch shape { case .highlight: .highlight; case .underline, .squiggly: .underline; case .strikeout: .strikeOut; case .ink: .ink; case .text: .text; case .other: .square }
    if shape == .other { return nil }
    let all = Self.out(bounds, p), a = PDFAnnotation(bounds: all, forType: kind, withProperties: nil); a.color = PlatformColor(hex: color); a.isReadOnly = true
    if shape == .ink {
      let b = PDFBorder(); b.lineWidth = width; a.border = b
      for s in strokes where !s.isEmpty { a.add(PlatformPath(s.map { q in let o = Self.out(CGRect(origin: q, size: .zero), p).origin; return CGPoint(x: o.x - all.minX, y: o.y - all.minY) })) }
    } else if shape == .text { a.iconType = .comment } else { a.quadrilateralPoints = Self.quads(rects.map { Self.out($0, p) }, in: all) }
    return a
  }
  public static func quads(_ rects: [CGRect], in all: CGRect) -> [NSValue] {
    rects.flatMap { r in [CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)].map { PlatformValue(CGPoint(x: $0.x - all.minX, y: $0.y - all.minY)) } }
  }
}

/// 이 앱을 켤 때마다 새로 정한다. 웹 앱도 같은 모양의 이름을 쓴다.
private let session = "local:" + UUID().uuidString.lowercased()
public enum MarkError: Error { case missing, broken }

extension Store {
  static func marks(_ db: Database, file: String) throws -> [Mark] {
    try Row_.fetchAll(db, sql: "select a.id id, a.data a, m.data m from record a join record m on m.kind = 'mark' and m.id = a.id where a.kind = 'anno' and a.id >= ?1 || ':' and a.id < ?1 || ';'", arguments: [file]).compactMap { r in
      let m = try JSON(text: r["m"])
      guard let page = m["page"].int, Merge.same(m["deletedAt"], nil) else { return nil }
      return Mark(id: r["id"], page: page, quote: m["quote"].string ?? "", created: m["createdAt"].double ?? 0, kind: m["kind"].string.flatMap(Pen.init(rawValue:)), try JSON(text: r["a"])["record"]["data"])
    }.sorted { ($0.page, $0.bounds.minY, $0.bounds.minX) < ($1.page, $1.bounds.minY, $1.bounds.minX) }
  }
  public func marks(file: String) throws -> [Mark] { try db.read { try Self.marks($0, file: file) } }
  public func observeMarks(file: String) -> AsyncValueObservation<[Mark]> { ValueObservation.tracking(regions: Self.watched) { try Self.marks($0, file: file) }.removeDuplicates().values(in: db) }
  /// 쪽마다의 PDF 객체 번호. 읽지 못하는 파일이면 nil
  public func pageObjects(of file: PaperFile) -> [Int]? { (try? Data(contentsOf: url(of: file))).flatMap { PageObjects.numbers($0, count: file.pages) } }

  /// 칠한다. rects는 줄마다의 상자다. 돌려주는 값은 새 표시의 이름이다.
  @discardableResult public func addMark(_ pen: Pen, to file: PaperFile, page: Int, object: Int, rects: [CGRect], quote: String) throws -> String {
    guard let first = rects.first else { throw MarkError.missing }
    let all = rects.dropFirst().reduce(first) { $0.union($1) }
    func p(_ x: CGFloat, _ y: CGFloat) -> JSON { ["x": .number(Double(x)), "y": .number(Double(y))] }
    return try insert(to: file, page: page, object: object, rect: all, quote: quote, kind: pen == .underline ? nil : pen, [
      "color": .string(pen.color), "subtype": pen == .underline ? "underline" : "highlight", "blendMode": pen == .underline ? "normal" : "multiply",
      "quadPoints": .array(rects.map { r in ["upperLeft": p(r.minX, r.minY), "upperRight": p(r.maxX, r.minY), "lowerLeft": p(r.minX, r.maxY), "lowerRight": p(r.maxX, r.maxY)] }),
    ])
  }
  /// 글이 없는 자리에 메모를 붙인다. at은 메모 그림의 가운데다.
  @discardableResult public func addNote(to file: PaperFile, page: Int, object: Int, at: CGPoint) throws -> String {
    try insert(to: file, page: page, object: object, rect: CGRect(x: at.x - 10, y: at.y - 10, width: 20, height: 20), quote: "", kind: nil, ["color": "#ffd60a", "subtype": "text", "blendMode": "normal", "noZoom": true, "noRotate": true, "icon": "comment", "open": false, "state": .null, "stateModel": .null])
  }
  /// 웹 앱의 PDF 엔진이 만드는 것과 같은 모양의 주석과, 목록에 쓰는 표시 기록을 함께 넣는다.
  private func insert(to file: PaperFile, page: Int, object: Int, rect: CGRect, quote: String, kind: Pen?, _ own: Fields) throws -> String {
    let name = UUID().uuidString.lowercased(), key = "named:\(object):\(name)", id = "\(file.id):\(key)", t = now(), stamp = JSON.string(Self.iso(t))
    func n(_ v: CGFloat) -> JSON { .number(Double(v)) }
    let ref: JSON = ["kind": "objectNumber", "objectNumber": .number(Double(object))]
    var d: Fields = Dictionary(uniqueKeysWithValues: ["appearanceState", "structurePosition", "contents", "subject", "author", "groupId", "userId", "createdBy", "modifiedBy", "importedBy", "actions", "richText", "reply"].map { ($0, .null) })
    for k in ["invisible", "hidden", "noZoom", "noRotate", "noView", "readOnly", "locked", "toggleNoView", "lockedContents"] { d[k] = false }
    d.merge(["page": ref, "hasAppearance": true, "nm": .string(name), "print": true, "createdAt": stamp, "modifiedAt": stamp, "opacity": 1, "rect": ["x": n(rect.minX), "y": n(rect.minY), "width": n(rect.width), "height": n(rect.height)]]) { $1 }
    d.merge(own) { $1 }
    let size = (try? FileManager.default.attributesOfItem(atPath: url(of: file).path)[.size] as? Int) ?? 0, data = d
    let record: JSON = ["type": "annotation", "key": ["kind": "named", "page": ref, "name": .string(name)], "rev": ["n": 1, "session": .string(session)], "data": .object(data), "resources": [:]]
    try db.write { db in
      try Self.put(db, .anno, id, ["format": "embedpdf/sync-snapshot", "version": 1, "base": ["sha256": .string(file.sha256), "sizeBytes": .number(Double(size))], "record": record, "resources": [:]])
      try Self.put(db, .mark, id, [
        "paperId": .string(file.paperId), "fileId": .string(file.id), "lang": .string(file.lang.rawValue), "key": .string(key), "subtype": data["subtype"]!, "page": .number(Double(page)), "kind": kind.map { .string($0.rawValue) } ?? .null,
        "quote": .string(quote), "sentences": [], "memo": "", "y": n(rect.minY), "createdAt": .number(t), "updatedAt": .number(t),
      ])
    }
    return id
  }
  /// 되돌리기 위한 그때의 내용. nil이면 지워진 상태다.
  public typealias Content = JSON
  public func content(of mark: String) throws -> Content? { try db.read { db in try Self.fields(db, .anno, mark)?["record"].map { $0["data"] }.flatMap { $0 == .null ? nil : $0 } } }
  /// 내용을 바꾼다. nil이면 지운다. 바꾸기 전 내용을 돌려준다.
  @discardableResult public func setContent(_ mark: String, _ make: @Sendable (Content?) -> Content?) throws -> Content? {
    try db.write { db in
      guard var a = try Self.fields(db, .anno, mark), let old = a["record"] else { throw MarkError.missing }
      let was: Content? = old["data"] == .null ? nil : old["data"], t = now(); var r = old.object
      if var d = make(was).flatMap({ $0 == .null ? nil : $0.object }) {
        // 모양이 맞지 않는 주석 하나가 다른 기기의 동기화를 멈출 수 있다
        guard d["subtype"]?.string != nil, !(d["rect"]?.object.isEmpty ?? true), !(d["page"]?.object.isEmpty ?? true) else { throw MarkError.broken }
        if was.map({ Merge.same($0, .object(d)) }) ?? false { return was }
        d["modifiedAt"] = .string(Self.iso(t)); r["data"] = .object(d); r["owner"] = nil
      } else { r["data"] = .null; r["owner"] = ["author": was?["author"] ?? .null, "userId": was?["userId"] ?? .null, "createdBy": was?["createdBy"] ?? .null, "groupId": was?["groupId"] ?? .null] }
      r["rev"] = ["n": .number((old["rev"]["n"].double ?? 0) + 1), "session": .string(session)]
      a["record"] = .object(r); try Self.put(db, .anno, mark, a)
      try Self.match(db, mark, r["data"]!, t)
      return was
    }
  }
  @discardableResult public func setMemo(_ mark: String, _ text: String) throws -> Content? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return try setContent(mark) { d in d.map { var o = $0.object; o["contents"] = t.isEmpty ? .null : .string(t); o["richText"] = .null; return .object(o) } }
  }
  @discardableResult public func setPen(_ mark: String, _ pen: Pen) throws -> Content? {
    try setContent(mark) { d in d.map { var o = $0.object; o["color"] = .string(pen.color); if pen == .underline { o["subtype"] = "underline"; o["blendMode"] = "normal" } else { o["subtype"] = "highlight"; o["blendMode"] = "multiply" }; return .object(o) } }
  }

  /// 표시 기록을 주석의 내용에 맞춘다. 목록과 노트는 표시 기록을 본다.
  static func match(_ db: Database, _ id: String, _ data: JSON, _ t: Double) throws {
    guard var m = try fields(db, .mark, id) else { return }
    if data == .null { m["deletedAt"] = .number(t) } else {
      m["deletedAt"] = .null; m["memo"] = .string(data["contents"].string ?? ""); m["subtype"] = data["subtype"]
      if data["subtype"] != "highlight" { m["kind"] = .null } else if let p = Pen(color: data["color"].string) { m["kind"] = .string(p.rawValue) }
    }
    m["updatedAt"] = .number(t); try put(db, .mark, id, m)
  }
  /// 두 기기의 변경이 겹쳐 새로 정했을 때: 표시 기록을 맞추고 밀려난 메모를 30일 동안 보관한다.
  static func follow(_ db: Database, _ id: String, _ s: Merge.Settled) throws {
    let t = now(); try match(db, id, s.record["data"], t)
    if let lost = s.lost, let paper = try fields(db, .mark, id)?["paperId"] { try put(db, .past, UUID().uuidString.lowercased(), ["paperId": paper, "markId": .string(id), "memo": .string(lost), "updatedAt": .number(t)]) }
  }
  static func iso(_ ms: Double) -> String { Date(timeIntervalSince1970: ms / 1000).formatted(.iso8601) }
}
