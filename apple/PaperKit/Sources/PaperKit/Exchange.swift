import Foundation
import GRDB

/// 서버와 견주고 합치는 일. 네트워크는 모른다. 웹 앱의 src/sync/sync.ts와 같은 규칙이다.
extension Store {
  /// 이 기록이 딸린 논문들
  static func papers(_ db: Database, _ kind: Kind, _ id: String, _ f: Fields) throws -> [String] {
    switch kind {
    case .paper, .pairs: [id]
    case .folder: []
    case .link: [f["from"]?.string, f["to"]?.string].compactMap { $0 }
    case .anno: try fields(db, .file, String(id.prefix(36)))?["paperId"]?.string.map { [$0] } ?? []
    case .file, .mark, .past, .summary, .talk, .ask: f["paperId"]?.string.map { [$0] } ?? []
    }
  }
  static func kept(_ db: Database) throws -> Set<String> { try Set(String.fetchAll(db, sql: "select paper from kept")) }

  /// 마지막으로 맞춘 뒤 바뀐 것을 모은다. '이 기기에만 보관'한 논문은 보내지 않고, 이미 보냈으면 서버에서 지운다.
  public func collect() throws -> [Change] { try db.read { try Self.collect($0) } }
  static func collect(_ db: Database) throws -> [Change] {
    let kept = try kept(db), t = now(), all = try meta(db, "kinds")?.bool ?? false; var out: [Change] = []
    let rows = try Row_.fetchAll(db, sql: "select kind, id, data, base from record where base is null or data <> base" + (kept.isEmpty ? "" : " or 1") + " order by case kind when 'paper' then 0 when 'file' then 1 when 'ask' then 3 else 2 end")
    for r in rows {
      guard let kind = Kind(rawValue: r["kind"]), all || !Kind.extra.contains(kind) else { continue }
      let id: String = r["id"], data = try JSON(text: r["data"]).object, base = try (r["base"] as String?).map { try JSON(text: $0).object }
      if !kept.isEmpty, !kept.isDisjoint(with: try papers(db, kind, id, data)) { if base != nil { out.append(Change(kind: kind, id: id, forget: t)) }; continue }
      if kind == .anno { if base == nil || Merge.newer(data["record"] ?? .null, base?["record"] ?? .null) > 0 { out.append(Change(kind: kind, id: id, record: data)) }; continue }
      if base == nil && !Merge.same(data["deletedAt"], nil) { continue }
      if let f = Merge.diff(data, base) { out.append(Change(kind: kind, id: id, fields: f, at: Merge.stamps(f, now: t))) }
    }
    return out
  }

  /// 받은 것을 얹는다. sent는 방금 보낸 변경이고, 그 항목은 서버의 판단을 따른다.
  func receive(_ rows: [PaperKit.Row], sent: [String: Change]? = nil, cursor: (user: String, rev: Double)? = nil) throws {
    var stale: [String] = []
    try db.write { db in
      let mine = Set(try Self.meta(db, "forgets")?.array.compactMap(\.double) ?? [])
      let unsent = rows.contains { $0.data["gone"] != nil } ? Set(try Self.collect(db).filter { $0.kind == .mark || $0.kind == .past }.flatMap { try Self.papers(db, $0.kind, $0.id, try Self.fields(db, $0.kind, $0.id) ?? [:]) }) : []
      // 주석은 표시 기록을 고칠 수 있으므로 나중에 얹는다
      for r in rows.filter({ $0.kind != .anno }) + rows.filter({ $0.kind == .anno }) {
        let local = try Self.fields(db, r.kind, r.id)
        if let gone = r.data["gone"]?.double {
          let kept = try Self.kept(db), own = try Self.papers(db, r.kind, r.id, local ?? [:])
          if sent != nil || mine.contains(gone) || !kept.isDisjoint(with: own) {
            try db.execute(sql: "update record set base = null where kind = ? and id = ?", arguments: [r.kind.rawValue, r.id])
          } else if r.kind == .paper && unsent.contains(r.id) {
            // 아직 보내지 못한 표시가 있으면 지우지 않고 이 기기에도 남긴다
            try db.execute(sql: "insert or ignore into kept values (?)", arguments: [r.id]); try db.execute(sql: "update record set base = null where kind = 'paper' and id = ?", arguments: [r.id])
          } else {
            if r.kind == .file, let sha = local?["sha256"]?.string { stale.append(sha); try db.execute(sql: "delete from text where file = ?", arguments: [r.id]) }
            try db.execute(sql: "delete from record where kind = ? and id = ?", arguments: [r.kind.rawValue, r.id])
          }
          continue
        }
        let base = try Self.fields(db, r.kind, r.id, column: "coalesce(base, 'null')").flatMap { $0.isEmpty ? nil : $0 }, wrote = sent?["\(r.kind.rawValue):\(r.id)"]?.fields
        if r.kind == .anno {
          // 방금 보낸 것이 그대로 돌아왔으면 겹친 변경이 아니다. 보낸 뒤에 더 고친 것이 이어진다.
          let theirs = r.data["record"] ?? .null, echo = sent?["anno:\(r.id)"]?.record.map { Merge.newer($0["record"] ?? .null, theirs) == 0 } ?? false
          let s = Merge.settle(local: local?["record"], base: echo ? theirs : base?["record"], server: theirs)
          var next = r.data; next["record"] = s.record
          if let mine = local?["resources"], s.record != theirs { next["resources"] = mine }
          if s.clash { try Self.follow(db, r.id, s) }
          try db.execute(sql: "insert into record values (?, ?, ?, ?) on conflict (kind, id) do update set data = excluded.data, base = excluded.base", arguments: [r.kind.rawValue, r.id, JSON.object(next).text, JSON.object(r.data).text])
          continue
        }
        let next = r.kind == .pairs ? r.data : Merge.merge(local: local, base: wrote.map { (base ?? [:]).merging($0) { $1 } } ?? base, server: r.data)
        try db.execute(sql: "insert into record values (?, ?, ?, ?) on conflict (kind, id) do update set data = excluded.data, base = excluded.base", arguments: [r.kind.rawValue, r.id, JSON.object(next).text, JSON.object(r.data).text])
        // 다른 기기에서 원문과 번역을 묶거나 풀었으면, 아직 보내지 않은 표시도 함께 옮긴다
        if r.kind == .file, let was = local?["paperId"], let to = next["paperId"], was != to {
          try db.execute(sql: "update record set data = json_set(data, '$.paperId', ?1, '$.updatedAt', ?2) where kind = 'mark' and json_extract(data, '$.fileId') = ?3 and json_extract(data, '$.paperId') <> ?1", arguments: [to.string, now(), r.id])
        }
      }
      if let cursor { try Self.setMeta(db, "sync", ["user": .string(cursor.user), "cursor": .number(cursor.rev), "at": .number(now())]) }
      let used = Set(try String.fetchAll(db, sql: "select json_extract(data, '$.sha256') from record where kind = 'file'"))
      stale.removeAll { used.contains($0) }
    }
    for sha in stale { try? FileManager.default.removeItem(at: pdfs.appending(path: "\(sha).pdf")) }
  }

  /// 어디까지 받았는지. 다른 계정으로 바뀌면 맞춘 기록을 버리고 처음부터 맞춘다. 이 기기의 자료는 그대로다.
  func cursor(for user: String) throws -> Double {
    try db.write { db in
      let m = try Self.meta(db, "sync")
      if m?["user"].string == user { return m?["cursor"].double ?? 0 }
      try db.execute(sql: "update record set base = null; delete from meta")
      try Self.setMeta(db, "sync", ["user": .string(user), "cursor": 0, "at": 0])
      return 0
    }
  }
  public func lastSync() -> Date? { (try? db.read { try Self.meta($0, "sync") })??["at"].double.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil } }
  func remember(forgets t: Double) throws { try db.write { try Self.setMeta($0, "forgets", .array(((try Self.meta($0, "forgets")?.array ?? []) + [.number(t)]).suffix(100))) } }

  /// '이 기기에만 보관'을 켜고 끈다. 켜면 서버와 다른 기기에서 지운다.
  public func setKept(_ paper: String, _ on: Bool) throws {
    try db.write { db in
      let shas = try String.fetchAll(db, sql: "select json_extract(data, '$.sha256') from record where kind = 'file' and json_extract(data, '$.paperId') = ?", arguments: [paper])
      if on {
        try db.execute(sql: "insert or ignore into kept values (?)", arguments: [paper])
        for s in shas { try Self.setMeta(db, "up:\(s)", nil); try Self.setMeta(db, "rm:\(s)", true) }
      } else {
        try db.execute(sql: "delete from kept where paper = ?", arguments: [paper])
        for s in shas { try Self.setMeta(db, "rm:\(s)", nil) }
        // 다시 맞출 때는 지금 시각으로 보내야 서버가 받아들인다
        try db.execute(sql: "update record set data = json_set(data, '$.updatedAt', ?1) where (kind = 'paper' and id = ?2) or (kind in ('file', 'mark', 'past', 'summary', 'talk', 'ask') and json_extract(data, '$.paperId') = ?2) or (kind = 'link' and ?2 in (json_extract(data, '$.from'), json_extract(data, '$.to')))", arguments: [Int64(now()), paper])
      }
    }
  }
}
