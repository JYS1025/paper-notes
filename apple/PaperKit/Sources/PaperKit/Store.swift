import Foundation
import GRDB

/// 이 기기의 자료. 기록마다 지금 값(data)과 서버와 마지막으로 맞춘 값(base)을 두고, 둘이 다르면 보낼 것이 있다는 뜻이다.
public final class Store: Sendable {
  /// 읽기와 쓰기가 서로 기다리지 않는다. 쓰기를 기다리는 동안 화면이 멈추지 않게 하려는 것이다.
  public let db: DatabasePool, folder: URL
  public var pdfs: URL { folder.appending(path: "pdf", directoryHint: .isDirectory) }

  public init(folder: URL) throws {
    self.folder = folder
    try FileManager.default.createDirectory(at: folder.appending(path: "pdf"), withIntermediateDirectories: true)
    db = try DatabasePool(path: folder.appending(path: "library.sqlite").path)
    var m = DatabaseMigrator()
    m.registerMigration("1") { db in
      // without rowid로 만들면 SQLite가 변경을 알리지 않아 화면이 바뀌지 않는다
      try db.execute(sql: """
        create table record (kind text not null, id text not null, data text not null, base text, primary key (kind, id));
        create table kept (paper text primary key);
        create table meta (key text primary key, value text not null);
        """)
    }
    // PDF에서 읽은 글. 이 기기에서만 쓰고 서버에 보내지 않는다.
    m.registerMigration("2") { try $0.execute(sql: "create table text (file text primary key, version integer not null, data text not null)") }
    // 예전에 요약과 대화를 두던 표. 6에서 record로 옮겼고, 원래 자료는 지우지 않는다.
    m.registerMigration("3") { try $0.execute(sql: "create table summary (paper text primary key, data text not null)") }
    m.registerMigration("4") { try $0.execute(sql: "create table talk (paper text primary key, data text not null)") }
    // AI가 제안한 관계. 받아들이기 전에는 이 기기에만 둔다.
    m.registerMigration("5") { try $0.execute(sql: "create table hint (id text primary key, data text not null)") }
    // 요약과 대화도 iPad에서 볼 수 있게 다른 기록과 같은 표에 둔다
    m.registerMigration("6") { db in
      func read<T: Decodable>(_ table: String, _ type: T.Type) throws -> [(String, T)] { try Row_.fetchAll(db, sql: "select paper, data from \(table)").compactMap { r in let t: String = r["data"]; return (try? JSONDecoder().decode(T.self, from: Data(t.utf8))).map { (r["paper"], $0) } } }
      for (paper, s) in try read("summary", Summary.self) where !s.parts.isEmpty { var f = s.fields(paper); f["updatedAt"] = .number(s.at); try Self.put(db, .summary, paper, f) }
      for (paper, t) in try read("talk", Talk.self) where !t.turns.isEmpty { var f = t.fields(paper); f["updatedAt"] = .number(t.turns.map(\.at).max() ?? 0); try Self.put(db, .talk, paper, f) }
    }
    try m.migrate(db)
  }
  public static func standard() throws -> Store { try Store(folder: .applicationSupportDirectory.appending(path: "PaperNotes", directoryHint: .isDirectory)) }

  // MARK: 읽기

  static func fields(_ db: Database, _ kind: Kind, _ id: String, column: String = "data") throws -> Fields? {
    try String.fetchOne(db, sql: "select \(column) from record where kind = ? and id = ?", arguments: [kind.rawValue, id]).map { try JSON(text: $0).object }
  }
  static func all<T>(_ db: Database, _ kind: Kind, _ make: (String, Fields) -> T) throws -> [T] {
    try Row_.fetchAll(db, sql: "select id, data from record where kind = ? and json_extract(data, '$.deletedAt') is null", arguments: [kind.rawValue]).map { make($0["id"], try JSON(text: $0["data"]).object) }
  }
  public func library() throws -> Library { try db.read { try Self.library($0) } }
  static func library(_ db: Database) throws -> Library {
    var out = Library(papers: try all(db, .paper, Paper.init), folders: try all(db, .folder, Folder.init), files: try all(db, .file, PaperFile.init)), here = Set(out.papers.map(\.id))
    out.links = try all(db, .link, PaperLink.init).filter { here.contains($0.from) && here.contains($0.to) }.sorted { $0.id < $1.id }
    let counts = try Row_.fetchAll(db, sql: "select json_extract(data, '$.paperId') p, count(*) n from record where kind = 'mark' and json_extract(data, '$.deletedAt') is null group by 1").reduce(into: [String: Int]()) { if let p = $1["p"] as String? { $0[p] = $1["n"] } }
    let kept = try Set(String.fetchAll(db, sql: "select paper from kept")), names = Dictionary(uniqueKeysWithValues: out.folders.map { ($0.id, $0.name) })
    for i in out.papers.indices {
      let id = out.papers[i].id
      out.papers[i].marks = counts[id] ?? 0; out.papers[i].keptHere = kept.contains(id)
      out.papers[i].langs = Set(out.files.filter { $0.paperId == id }.map(\.lang)); out.papers[i].folderNames = out.papers[i].folderIds.compactMap { names[$0] }.joined(separator: ", ")
    }
    return out
  }
  /// 지켜볼 표를 미리 정해 둔다. 그래야 바뀐 값을 다시 읽는 일이 저장을 붙잡지 않는다. 그러지 않으면 메모 하나를 저장할 때마다 화면이 열어 둔 탭이 모두 다시 읽기를 기다린다.
  static let watched: [any DatabaseRegionConvertible] = [Table("record"), Table("kept")]
  /// 자료가 바뀔 때마다 새 목록을 준다.
  public func observe() -> AsyncValueObservation<Library> { ValueObservation.tracking(regions: Self.watched) { try Self.library($0) }.removeDuplicates().values(in: db) }
  /// 메모나 칠한 문장에 이 말이 든 논문들
  public func papersMentioning(_ text: String) throws -> Set<String> {
    let like = "%" + text.replacing("\\", with: "\\\\").replacing("%", with: "\\%").replacing("_", with: "\\_") + "%"
    return try db.read { try Set(String.fetchAll($0, sql: "select distinct json_extract(data, '$.paperId') from record where kind = 'mark' and json_extract(data, '$.deletedAt') is null and (json_extract(data, '$.memo') like ?1 escape '\\' or json_extract(data, '$.quote') like ?1 escape '\\')", arguments: [like])) }
  }
  public func url(of file: PaperFile) -> URL { pdfs.appending(path: "\(file.sha256).pdf") }
  public func has(_ file: PaperFile) -> Bool { FileManager.default.fileExists(atPath: url(of: file).path) }

  // MARK: 고치기

  static func put(_ db: Database, _ kind: Kind, _ id: String, _ data: Fields) throws {
    try db.execute(sql: "insert into record (kind, id, data) values (?, ?, ?) on conflict (kind, id) do update set data = excluded.data", arguments: [kind.rawValue, id, JSON.object(data).text])
  }
  /// 항목 몇 개만 고친다. null을 주면 값을 지운다.
  public func patch(_ kind: Kind, _ id: String, _ change: Fields, touch: Bool = true) throws {
    try db.write { db in
      guard var f = try Self.fields(db, kind, id) else { return }
      f.merge(change) { $1 }
      if touch { f["updatedAt"] = .number(now()) }
      try Self.put(db, kind, id, f)
    }
  }
  @discardableResult public func addFolder(name: String, parent: String?) throws -> String {
    let id = UUID().uuidString.lowercased(), t = now()
    try db.write { try Self.put($0, .folder, id, ["name": .string(name), "parentId": parent.map { .string($0) } ?? .null, "order": .number(t), "updatedAt": .number(t)]) }
    return id
  }
  public func setFolder(_ folder: String, on: Bool, papers: some Sequence<String>) throws {
    try db.write { db in
      for id in papers {
        guard var f = try Self.fields(db, .paper, id) else { continue }
        var ids = f["folderIds"]?.array.compactMap(\.string) ?? []
        if on == ids.contains(folder) { continue }
        if on { ids.append(folder) } else { ids.removeAll { $0 == folder } }
        f["folderIds"] = .array(ids.map { .string($0) }); f["updatedAt"] = .number(now())
        try Self.put(db, .paper, id, f)
      }
    }
  }

  static func meta(_ db: Database, _ key: String) throws -> JSON? { try String.fetchOne(db, sql: "select value from meta where key = ?", arguments: [key]).map { try JSON(text: $0) } }
  static func setMeta(_ db: Database, _ key: String, _ value: JSON?) throws {
    if let value { try db.execute(sql: "insert into meta values (?, ?) on conflict (key) do update set value = excluded.value", arguments: [key, value.text]) } else { try db.execute(sql: "delete from meta where key = ?", arguments: [key]) }
  }
}
typealias Row_ = GRDB.Row
