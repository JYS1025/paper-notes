import CoreGraphics
import Foundation
import GRDB
import PDFKit

/// 두 기기에서 같은 메모를 고쳤을 때 밀려난 쪽
public struct PastMemo: Identifiable, Sendable, Equatable { public var id: String, mark: String, memo: String, at: Double }
/// 노트를 만드는 데 필요한 이 기기의 기록
public struct NoteSource: Sendable, Equatable { public var files: [PaperFile] = [], marks: [String: [Mark]] = [:], pairs: PairFile?, past: [PastMemo] = []; public init() {}; init(files: [PaperFile], marks: [String: [Mark]], pairs: PairFile?, past: [PastMemo]) { (self.files, self.marks, self.pairs, self.past) = (files, marks, pairs, past) } }
/// 다 만든 노트와 두 언어의 글
public struct Note: Sendable { public var rows: [NoteRow] = [], texts: [Lang: Document] = [:], pairs: [Pair] = [], past: [PastMemo] = [], missing = 0, /** 짝 파일을 썼는지 */ given = false; public init() {}; init(rows: [NoteRow], texts: [Lang: Document], pairs: [Pair], past: [PastMemo], missing: Int, given: Bool) { (self.rows, self.texts, self.pairs, self.past, self.missing, self.given) = (rows, texts, pairs, past, missing, given) } }
public struct Box: Sendable, Equatable { public var page: Int, rect: CGRect; public init(page: Int, rect: CGRect) { (self.page, self.rect) = (page, rect) } }

extension Store {
  static func source(_ db: Database, _ paper: String) throws -> NoteSource {
    let files = try all(db, .file, PaperFile.init).filter { $0.paperId == paper }.sorted { $0.id < $1.id }
    let past = try Row_.fetchAll(db, sql: "select id, data from record where kind = 'past' and json_extract(data, '$.paperId') = ?", arguments: [paper]).compactMap { r -> PastMemo? in let f = try JSON(text: r["data"]); return PastMemo(id: r["id"], mark: f["markId"].string ?? "", memo: f["memo"].string ?? "", at: f["updatedAt"].double ?? 0) }.sorted { $0.at > $1.at }
    return NoteSource(files: files, marks: try Dictionary(uniqueKeysWithValues: files.map { ($0.id, try marks(db, file: $0.id)) }), pairs: try fields(db, .pairs, paper)?["file"].flatMap(PairFile.init), past: past)
  }
  public func source(of paper: String) throws -> NoteSource { try db.read { try Self.source($0, paper) } }
  public func observeSource(of paper: String) -> AsyncValueObservation<NoteSource> { ValueObservation.tracking(regions: Self.watched) { try Self.source($0, paper) }.removeDuplicates().values(in: db) }

  /// 이 파일의 글. 한 번 읽으면 이 기기에 저장해 두고, 나누는 규칙이 바뀌면 다시 읽는다.
  func text(of file: PaperFile, _ pdf: PDFDocument) throws -> Document {
    if let t = try db.read({ try String.fetchOne($0, sql: "select data from text where file = ? and version = ?", arguments: [file.id, Document.version]) }), let d = try? JSONDecoder().decode(Document.self, from: Data(t.utf8)) { return d }
    let d = Document.read(pdf).document; try save(d, for: file.id); return d
  }
  func save(_ d: Document, for file: String) throws {
    let t = String(decoding: try JSONEncoder().encode(d), as: UTF8.self)
    try db.write { try $0.execute(sql: "insert into text values (?, ?, ?) on conflict (file) do update set version = excluded.version, data = excluded.data", arguments: [file, Document.version, t]) }
  }
  /// 방금 넣은 PDF의 번역이나 원문으로 보이는 논문 가운데 가장 잘 맞는 것. sure면 묻지 않고 묶어도 된다.
  public func twin(of file: PaperFile) throws -> (paper: Paper, sure: Bool)? {
    let lib = try library(); guard let pdf = PDFDocument(url: url(of: file)) else { return nil }
    let mine = try text(of: file, pdf); var best: (paper: Paper, like: Likeness)?
    for f in lib.files where f.lang != file.lang && f.paperId != file.paperId && has(f) {
      guard let p = lib.papers.first(where: { $0.id == f.paperId }), p.langs.count == 1, let other = PDFDocument(url: url(of: f)) else { continue }
      let l = likeness(mine, try text(of: f, other)); if l.isSame, l.score > best?.like.score ?? 0 { best = (p, l) }
    }
    return best.map { ($0.paper, $0.like.isSure) }
  }

  // MARK: 원문과 번역 묶기

  /// 되돌리는 데 필요한 것: 옮긴 기록과 사라진 논문
  public struct Bundle: Sendable { var from: String, into: String, moved: [(Kind, String)], pairs: Fields? }
  public enum BundleError: Error { case lang, kept }

  /// 따로 넣은 원문과 번역을 한 논문으로 묶는다. 원문 쪽 논문의 제목과 폴더가 남는다.
  public func bundle(_ from: String, into: String) throws -> Bundle {
    try db.write { db in
      let files = try Self.all(db, .file, PaperFile.init), a = Set(files.filter { $0.paperId == from }.map(\.lang)), b = Set(files.filter { $0.paperId == into }.map(\.lang)), kept = try Self.kept(db), t = now()
      guard !a.isEmpty, !b.isEmpty, a.isDisjoint(with: b) else { throw BundleError.lang }
      // 한쪽만 이 기기에 보관하던 것이면 묶는 순간 서버로 올라가거나 지워진다
      guard kept.contains(from) == kept.contains(into) else { throw BundleError.kept }
      var moved = try Self.move(db, from, into, t)
      // 사라지는 논문에 이어 둔 연결도 데려온다. 두 논문끼리 이은 것은 묶이면서 뜻이 없어진다.
      for (id, f) in try Self.all(db, .link, { ($0, $1) }) where f["from"]?.string == from || f["to"]?.string == from {
        var f = f; let end = f["from"]?.string == from ? "from" : "to"
        if f["from"]?.string == into || f["to"]?.string == into { f["deletedAt"] = .number(t) } else { f[end] = .string(into) }
        f["updatedAt"] = .number(t); try Self.put(db, .link, id, f); moved.append((.link, id))
      }
      if var p = try Self.fields(db, .paper, from) { p["deletedAt"] = .number(t); p["updatedAt"] = .number(t); try Self.put(db, .paper, from, p) }
      return Bundle(from: from, into: into, moved: moved, pairs: nil)
    }
  }
  public func undo(_ b: Bundle) throws {
    try db.write { db in
      let t = now()
      for (kind, id) in b.moved where kind == .link { if var f = try Self.fields(db, kind, id) { if Merge.same(f["deletedAt"], nil) { f[f["from"]?.string == b.into ? "from" : "to"] = .string(b.from) } else { f["deletedAt"] = .null }; f["updatedAt"] = .number(t); try Self.put(db, kind, id, f) } }
      for (kind, id) in b.moved where kind != .link { if var f = try Self.fields(db, kind, id) { f["paperId"] = .string(b.from); f["updatedAt"] = .number(t); try Self.put(db, kind, id, f) } }
      if var p = try Self.fields(db, .paper, b.from) { p["deletedAt"] = .null; p["updatedAt"] = .number(t); try Self.put(db, .paper, b.from, p) }
      if let p = b.pairs { try Self.put(db, .pairs, b.into, p) }
    }
  }
  /// 묶음을 푼다. 번역본은 새 논문이 되고, 표시는 직접 칠한 PDF 쪽에 남는다. 돌려주는 값은 새 논문이다.
  public func separate(_ paper: String) throws -> String? {
    try db.write { db in
      let files = try Self.all(db, .file, PaperFile.init).filter { $0.paperId == paper }
      guard var p = try Self.fields(db, .paper, paper), let ko = files.first(where: { $0.lang == .ko }), files.contains(where: { $0.lang == .en }) else { return nil }
      let id = UUID().uuidString.lowercased(), t = now(), title = p["title"]?.string ?? ""
      var q = p; q["title"] = .string(title + " (번역)"); q["lang"] = "ko"; q["createdAt"] = .number(t); q["updatedAt"] = .number(t); try Self.put(db, .paper, id, q)
      if try Self.kept(db).contains(paper) { try db.execute(sql: "insert or ignore into kept values (?)", arguments: [id]) }
      p["lang"] = "en"; p["updatedAt"] = .number(t); try Self.put(db, .paper, paper, p)
      _ = try Self.move(db, paper, id, t, file: ko.id)
      return id
    }
  }
  /// 파일과 거기 딸린 표시, 밀려난 메모를 다른 논문으로 옮긴다.
  private static func move(_ db: Database, _ from: String, _ to: String, _ t: Double, file: String? = nil) throws -> [(Kind, String)] {
    var out: [(Kind, String)] = []
    for r in try Row_.fetchAll(db, sql: "select kind, id, data from record where kind in ('file', 'mark', 'past') and json_extract(data, '$.paperId') = ?", arguments: [from]) {
      guard let kind = Kind(rawValue: r["kind"]) else { continue }
      let id: String = r["id"]; var f = try JSON(text: r["data"]).object
      if let file { let own = kind == .file ? id : kind == .mark ? f["fileId"]?.string : f["markId"]?.string.map { String($0.prefix(36)) }; if own != file { continue } }
      f["paperId"] = .string(to); f["updatedAt"] = .number(t); try put(db, kind, id, f); out.append((kind, id))
    }
    return out
  }
  /// 짝 파일을 이 논문에 둔다. 다른 기기에도 전해진다.
  public func setPairs(_ paper: String, _ data: Data) throws -> PairFile? {
    guard let json = try? JSON(data: data), let file = PairFile(json) else { return nil }
    try db.write { try Self.put($0, .pairs, paper, ["file": json]) }; return file
  }

  /// 짝 파일의 문장을 PDF에서 얼마나 찾았는지. 원문과 번역이 모두 있어야 안다.
  public func pairReport(_ paper: String) throws -> (found: Int, missing: Int)? {
    let s = try source(of: paper); guard let file = s.pairs, let a = s.files.first(where: { $0.lang == .en }), let b = s.files.first(where: { $0.lang == .ko }), let x = PDFDocument(url: url(of: a)), let y = PDFDocument(url: url(of: b)) else { return nil }
    let r = locate(file, try text(of: a, x).sentences, try text(of: b, y).sentences); return (r.pairs.count, r.missing)
  }

  // MARK: 되돌린 메모와 내보내기

  /// 밀려난 메모를 되살리고, 지금 메모를 그 자리에 둔다. 돌려주는 값은 바꾸기 전 내용이다.
  public func restore(_ past: PastMemo) throws -> Content? {
    let was = try setMemo(past.mark, past.memo)
    try db.write { db in if var f = try Self.fields(db, .past, past.id) { f["memo"] = .string(was?["contents"].string ?? ""); f["updatedAt"] = .number(now()); try Self.put(db, .past, past.id, f) } }
    return was
  }
  public func links(of paper: String) throws -> [NoteLink] {
    try db.read { db in
      try Self.all(db, .link) { ($0, $1) }.compactMap { _, f in
        guard let a = f["from"]?.string, let b = f["to"]?.string, a == paper || b == paper else { return nil }
        return NoteLink(relation: (f["relation"]?.string.flatMap(Relation.init) ?? .cite).name, title: try Self.fields(db, .paper, a == paper ? b : a)?["title"]?.string ?? "", reason: f["reason"]?.string ?? "")
      }
    }
  }
  /// 표시와 메모를 담은 PDF. 미리보기 같은 다른 앱에서도 보인다.
  public func annotated(_ file: PaperFile) throws -> Data? {
    guard let doc = PDFDocument(url: url(of: file)) else { return nil }
    for m in try marks(file: file.id) { if let p = doc.page(at: m.page), let a = m.annotation(on: p) { a.contents = m.memo.isEmpty ? nil : m.memo; a.isReadOnly = false; a.modificationDate = Date(timeIntervalSince1970: m.created / 1000); p.addAnnotation(a) } }
    return doc.dataRepresentation()
  }
}

/// 논문 한 편을 읽고 노트를 만드는 일. PDF를 다시 읽는 일이 섞여 있어 화면과 따로 돌린다.
public actor Study {
  private let store: Store
  private var maps: [String: TextMap] = [:], spots: [String: (Mark, [Int])] = [:], known: (key: [String], file: PairFile?, pairs: [Pair], missing: Int)?
  public init(store: Store) { self.store = store }

  private func map(_ f: PaperFile) -> TextMap? {
    if let m = maps[f.id] { return m }
    guard store.has(f), let pdf = PDFDocument(url: store.url(of: f)), let d = try? store.text(of: f, pdf) else { return nil }
    let m = TextMap(d, pdf); maps[f.id] = m; return m
  }
  /// 지금 기록으로 노트를 새로 만든다. 바뀌지 않은 것은 다시 찾지 않는다.
  public func note(_ s: NoteSource) -> Note {
    var texts: [Lang: Document] = [:], ids: [Lang: String] = [:], list: [Spot] = []
    for f in s.files where texts[f.lang] == nil { if let m = map(f) { texts[f.lang] = m.document; ids[f.lang] = f.id } }
    for f in s.files {
      for m in s.marks[f.id] ?? [] {
        var at: [Int] = []; if let old = spots[m.id], old.0.rects == m.rects, old.0.shape == m.shape { at = old.1 } else if let map = maps[f.id] { at = map.sentences(under: m); spots[m.id] = (m, at) }
        list.append(Spot(mark: m, lang: f.lang, sentences: at))
      }
    }
    var pairs: [Pair] = [], missing = 0
    if let a = texts[.en], let b = texts[.ko] {
      let key = [ids[.en]!, ids[.ko]!]
      if let k = known, k.key == key, k.file == s.pairs { (pairs, missing) = (k.pairs, k.missing) } else { let r = PaperKit.pairs(a.sentences, b.sentences, file: s.pairs); (pairs, missing) = (r.pairs, r.missing); known = (key, s.pairs, pairs, missing) }
    }
    return Note(rows: noteRows(list, texts.mapValues(\.sentences), pairs), texts: texts, pairs: pairs, past: s.past, missing: missing, given: s.pairs != nil)
  }
  /// 문장이 놓인 줄마다의 상자
  public func places(_ sentences: [Int], in file: PaperFile) -> [Box] {
    guard let m = map(file) else { return [] }
    return sentences.compactMap { m.document.sentences[safe: $0] }.flatMap { m.rects($0) }.map { Box(page: $0.page, rect: $0.rect) }
  }
}
