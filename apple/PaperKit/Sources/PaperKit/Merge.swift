import Foundation

/// 웹 앱의 src/sync/merge.ts와 같은 규칙. 한쪽을 고치면 다른 쪽도 고친다.
public enum Kind: String, Sendable, CaseIterable { case paper, file, folder, mark, link, pairs, anno, past, summary, talk, ask }
public struct Row: Sendable, Equatable {
  public var kind: Kind, id: String, data: Fields, rev: Double
  public init(kind: Kind, id: String, data: Fields, rev: Double) { (self.kind, self.id, self.data, self.rev) = (kind, id, data, rev) }
  init?(_ j: JSON) {
    guard let k = j["kind"].string.flatMap(Kind.init), let id = j["id"].string else { return nil }
    self.init(kind: k, id: id, data: j["data"].object, rev: j["rev"].double ?? 0)
  }
}
public struct Change: Sendable, Equatable {
  public var kind: Kind, id: String, fields: Fields = [:], at: [String: Double] = [:], record: Fields? = nil, forget: Double? = nil
  var json: JSON {
    if let forget { return ["kind": .string(kind.rawValue), "id": .string(id), "forget": .number(forget)] }
    if let record { return ["kind": .string(kind.rawValue), "id": .string(id), "record": .object(record)] }
    return ["kind": .string(kind.rawValue), "id": .string(id), "fields": .object(fields), "at": .object(at.mapValues { .number($0) })]
  }
}

public enum Merge {
  /// 빠진 값과 null은 같은 뜻으로 본다.
  public static func same(_ a: JSON?, _ b: JSON?) -> Bool {
    switch (a ?? .null, b ?? .null) {
    case (.array(let x), .array(let y)): x.count == y.count && zip(x, y).allSatisfy { same($0, $1) }
    case (.object(let x), .object(let y)): Set(x.keys).union(y.keys).allSatisfy { same(x[$0], y[$0]) }
    case (let x, let y): x == y
    }
  }
  /// 마지막으로 맞춘 뒤 이 기기에서 바뀐 항목. 고친 시각만 달라진 것은 변경으로 치지 않는다.
  public static func diff(_ local: Fields, _ base: Fields?) -> Fields? {
    var out: Fields = [:]
    for k in Set(local.keys).union((base ?? [:]).keys) where k != "updatedAt" && k != "gone" && !same(local[k], base?[k]) { out[k] = local[k] ?? .null }
    if out.isEmpty { return nil }
    if let at = local["updatedAt"] { out["updatedAt"] = at }
    return out
  }
  public static func stamps(_ fields: Fields, now: Double) -> [String: Double] {
    let all = fields["updatedAt"]?.double ?? now
    return Dictionary(uniqueKeysWithValues: fields.map { k, v in (k, k.hasPrefix("place:") ? v["at"].double ?? now : k == "openedAt" ? v.double ?? now : all) })
  }
  // MARK: 주석. PDF 엔진이 매긴 판 번호(n, session)로 견준다. data가 null이면 지운 것이다.

  static func newer(_ a: JSON, _ b: JSON) -> Int {
    let x = a["rev"], y = b["rev"], n = (x["n"].double ?? 0) - (y["n"].double ?? 0)
    if n != 0 { return n > 0 ? 1 : -1 }
    let s = x["session"].string ?? "", t = y["session"].string ?? ""
    // 웹 앱과 같은 차례가 되게 UTF-16으로 견준다
    return s == t ? 0 : s.utf16.lexicographicallyPrecedes(t.utf16) ? -1 : 1
  }
  public struct Settled: Sendable, Equatable { public var record: JSON, clash = false, lost: String? = nil }
  /// 같은 주석의 두 기록에서 남길 것을 정한다. 한쪽이 지웠으면 고친 쪽을 살리고, 둘 다 고쳤으면 나중에 고친 쪽을 남긴다.
  static func settle(local: JSON?, base: JSON?, server: JSON) -> Settled {
    guard let local else { return Settled(record: server) }
    let order = newer(local, server)
    if order == 0 { return Settled(record: server) }
    let touched = base.map { newer(local, $0) != 0 } ?? true, theirs = base.map { newer(server, $0) != 0 } ?? true
    if !touched || !theirs { return Settled(record: order > 0 ? local : server) }
    func content(_ r: JSON) -> JSON { var d = r["data"].object; d["modifiedAt"] = nil; return r["data"] == .null ? .null : .object(d) }
    if same(content(local), content(server)) { return Settled(record: order > 0 ? local : server) }
    let gone = (local["data"] == .null, server["data"] == .null), a = local["data"]["modifiedAt"].string ?? "", b = server["data"]["modifiedAt"].string ?? ""
    let mine = gone.1 ? true : gone.0 ? false : a != b ? a > b : order > 0
    let win = mine ? local : server, lose = mine ? server : local, memo = (lose["data"]["contents"].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var out = win.object
    out["rev"] = ["n": .number(max(local["rev"]["n"].double ?? 0, server["rev"]["n"].double ?? 0) + 1), "session": win["rev"]["session"]]
    return Settled(record: .object(out), clash: true, lost: memo.isEmpty || memo == (win["data"]["contents"].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) ? nil : memo)
  }

  /// 서버의 값에, 아직 보내지 않은 이 기기의 변경을 얹는다.
  public static func merge(local: Fields?, base: Fields?, server: Fields) -> Fields {
    guard let local else { return server }
    guard let base else { return (local["updatedAt"]?.double ?? 0) > (server["updatedAt"]?.double ?? 0) ? server.merging(local) { $1 } : local.merging(server) { $1 } }
    return server.merging(diff(local, base) ?? [:]) { $1 }
  }
}
