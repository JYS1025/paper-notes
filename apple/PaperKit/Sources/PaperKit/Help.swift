import Foundation
import GRDB

/// 요약과 대화, iPad가 Mac에 하는 부탁을 기록으로 적는 법. 웹 앱의 src/lib/ai.ts와 같은 모양이다.
/// 두 기기에서 따로 고쳐도 합쳐지도록 줄과 말마다 한 항목(line:번호, turn:번호)으로 나눈다.
extension Kind {
  /// 새로 더한 종류. 서버가 받을 수 있을 때만 보낸다.
  public static let extra: Set<Kind> = [.summary, .talk, .ask]
}

extension Summary.Proof {
  var json: JSON { ["n": .number(Double(n)), "text": .string(text)] }
  static func list(_ j: JSON) -> [Self] { j.array.compactMap { p in p["n"].int.map { Self(n: $0, text: p["text"].string ?? "") } } }
}
private func text(_ s: String?) -> JSON { s.map { .string($0) } ?? .null }

extension Summary {
  func fields(_ paper: String) -> Fields {
    var f: Fields = ["paperId": .string(paper), "lang": .string(lang.rawValue), "model": .string(model), "at": .number(at), "cut": .bool(cut), "noted": noted.map { .bool($0) } ?? .null]
    f["order"] = .array(parts.map { ["id": .string($0.id), "title": .string($0.title), "mine": .bool($0.mine), "lines": .array($0.lines.map { .string($0.id) })] })
    for p in parts { for l in p.lines { f["line:\(l.id)"] = ["part": .string(p.id), "text": .string(l.text), "proofs": .array(l.proofs.map(\.json)), "mine": .bool(l.mine), "kind": text(l.kind?.rawValue), "mark": text(l.mark), "about": text(l.about)] } }
    return f
  }
  init?(_ f: Fields) {
    var left: [String: (part: String, line: Line)] = [:]
    for (k, v) in f where k.hasPrefix("line:") && v != .null {
      let id = String(k.dropFirst(5)); left[id] = (v["part"].string ?? "", Line(id: id, text: v["text"].string ?? "", proofs: Proof.list(v["proofs"]), mine: v["mine"].bool ?? false, kind: v["kind"].string.flatMap(Kind.init), mark: v["mark"].string, about: v["about"].string))
    }
    var parts = (f["order"]?.array ?? []).map { p in Part(id: p["id"].string ?? "", title: p["title"].string ?? "", lines: p["lines"].array.compactMap { $0.string.flatMap { left.removeValue(forKey: $0)?.line } }, mine: p["mine"].bool ?? false) }
    // 다른 기기가 차례를 바꾸는 동안 더한 줄은 제 묶음의 끝에 둔다
    for (_, x) in left.sorted(by: { $0.key < $1.key }) { if let k = parts.firstIndex(where: { $0.id == x.part }) ?? parts.indices.last { parts[k].lines.append(x.line) } }
    if parts.isEmpty { return nil }
    self.init(parts: parts, lang: f["lang"]?.string.flatMap(Lang.init) ?? .en, model: f["model"]?.string ?? "", at: f["at"]?.double ?? 0, cut: f["cut"]?.bool ?? false, noted: f["noted"]?.bool)
  }
}

extension Turn {
  var json: JSON { ["who": .string(who.rawValue), "text": .string(self.text), "quote": PaperKit.text(quote), "proofs": .array(proofs.map(\.json)), "at": .number(at), "stopped": .bool(stopped), "by": PaperKit.text(by)] }
  init(id: String, _ j: JSON) {
    self.init(who: j["who"].string.flatMap(Who.init) ?? .me, text: j["text"].string ?? "", quote: j["quote"].string, proofs: Summary.Proof.list(j["proofs"]), stopped: j["stopped"].bool ?? false, by: j["by"].string)
    self.id = id; at = j["at"].double ?? 0
  }
}
extension Talk {
  func fields(_ paper: String) -> Fields { turns.reduce(into: ["paperId": .string(paper), "lang": .string(lang.rawValue)]) { $0["turn:\($1.id)"] = $1.json } }
  init?(_ f: Fields) {
    let turns = f.compactMap { k, v in k.hasPrefix("turn:") && v != .null ? Turn(id: String(k.dropFirst(5)), v) : nil }.sorted { ($0.at, $0.who == .me ? 0 : 1, $0.id) < ($1.at, $1.who == .me ? 0 : 1, $1.id) }
    if turns.isEmpty { return nil }; self.init(turns: turns, lang: f["lang"]?.string.flatMap(Lang.init) ?? .en)
  }
}

/// iPad가 Mac에 하는 부탁. 논문마다 요약과 물음이 하나씩이고, 다시 부탁하면 같은 기록을 새로 쓴다.
public struct Ask: Sendable, Equatable, Identifiable {
  public enum What: String, Sendable { case summary, ask }
  /// wait는 Mac을 기다리는 중, work는 답하는 중, stop은 iPad에서 그만두라고 한 것이다
  public enum State: String, Sendable { case wait, work, done, fail, stop }
  public var id: String, paper: String, what: What, state: State, /** 내 표시와 메모도 함께 보낼지 */ noted: Bool, /** 맡은 Mac */ by: String, at: Double
  init?(id: String, _ f: Fields) {
    guard let p = f["paperId"]?.string, let w = f["what"]?.string.flatMap(What.init), let s = f["state"]?.string.flatMap(State.init) else { return nil }
    (self.id, paper, what, state, noted, by, at) = (id, p, w, s, f["noted"]?.bool ?? false, f["by"]?.string ?? "", f["at"]?.double ?? 0)
  }
}

extension Store {
  /// 지금 값에서 빠진 항목은 지운 것으로 적는다. 서버에 간 적 없는 기록이면 남기지 않는다.
  /// was는 고치기 전에 화면에 있던 값이다. 그사이 다른 기기에서 온 항목은 건드리지 않는다.
  private func write(_ kind: Kind, _ paper: String, _ new: Fields?, was: Fields? = nil) throws {
    try db.write { db in
      let old = try Self.fields(db, kind, paper) ?? [:], base = try String.fetchOne(db, sql: "select base from record where kind = ? and id = ?", arguments: [kind.rawValue, paper]).flatMap { try? JSON(text: $0).object }
      if new == nil && base == nil { try db.execute(sql: "delete from record where kind = ? and id = ?", arguments: [kind.rawValue, paper]); return }
      var f = new ?? ["paperId": .string(paper)]
      for k in Set(old.keys).union((base ?? [:]).keys) where k != "updatedAt" {
        if let was, new != nil, Merge.same(was[k], f[k]) { f[k] = old[k] } else if f[k] == nil, !Merge.same(base?[k], nil) { f[k] = .null }
      }
      // 다른 기기의 시계가 빨라도 방금 고친 것이 나중이 되게 한다
      f["updatedAt"] = .number(max(now(), (old["updatedAt"]?.double ?? 0) + 1)); try Self.put(db, kind, paper, f)
    }
  }
  public func summary(of paper: String) throws -> Summary? { try db.read { try Self.fields($0, .summary, paper).flatMap { Summary($0) } } }
  public func setSummary(_ s: Summary?, of paper: String, was: Summary? = nil) throws { try write(.summary, paper, s?.fields(paper), was: was?.fields(paper)) }
  public func talk(of paper: String) throws -> Talk? { try db.read { try Self.fields($0, .talk, paper).flatMap { Talk($0) } } }
  public func setTalk(_ t: Talk?, of paper: String) throws { try write(.talk, paper, t.flatMap { $0.turns.isEmpty ? nil : $0.fields(paper) }) }
  /// 말 하나만 더한다. 그사이 다른 기기에서 온 말은 그대로 둔다.
  public func add(_ t: Turn, of paper: String, _ lang: Lang) throws -> Talk {
    try db.write { db in
      var f = try Self.fields(db, .talk, paper) ?? ["paperId": .string(paper)], t = t
      // 기기의 시계가 달라도 답이 물음보다 앞서지 않게 한다
      if let last = Talk(f)?.turns.last, t.at <= last.at { t.at = last.at + 1 }
      f["lang"] = .string(lang.rawValue); f["turn:\(t.id)"] = t.json; f["updatedAt"] = .number(max(now(), (f["updatedAt"]?.double ?? 0) + 1)); try Self.put(db, .talk, paper, f); return Talk(f) ?? Talk(turns: [t], lang: lang)
    }
  }
  public func isKept(_ paper: String) -> Bool { (try? db.read { try Self.kept($0).contains(paper) }) ?? false }

  public func asks() throws -> [Ask] { try db.read { try Row_.fetchAll($0, sql: "select id, data from record where kind = 'ask'").compactMap { Ask(id: $0["id"], try JSON(text: $0["data"]).object) } } }
  public func ask(_ id: String) throws -> Ask? { try db.read { try Self.fields($0, .ask, id).flatMap { Ask(id: id, $0) } } }
  /// 부탁의 진행을 적는다. iPad가 그사이 그만두라고 했거나 다시 부탁했으면 건드리지 않고 false를 준다.
  @discardableResult public func report(_ a: Ask, _ state: Ask.State, by: String, text: String = "", parts: [Summary.Part]? = nil, error: String = "") throws -> Bool {
    try db.write { db in
      guard var f = try Self.fields(db, .ask, a.id), let was = Ask(id: a.id, f), was.at == a.at, was.state == .wait || was.state == .work else { return false }
      f["state"] = .string(state.rawValue); f["by"] = .string(by); f["beat"] = .number(now()); f["text"] = .string(text); f["error"] = .string(error)
      f["parts"] = parts.map { .array($0.map { ["title": .string($0.title), "lines": .array($0.lines.map { .string($0.text) })] }) } ?? .null
      f["updatedAt"] = .number(max(now(), (f["updatedAt"]?.double ?? 0) + 1)); try Self.put(db, .ask, a.id, f); return true
    }
  }
  #if DEBUG
  /// 시험에서 iPad를 대신해 부탁을 적는다
  public func place(_ what: Ask.What, _ paper: String, noted: Bool = false) throws -> String {
    let id = "\(paper):\(what.rawValue)"; try db.write { try Self.put($0, .ask, id, ["paperId": .string(paper), "what": .string(what.rawValue), "state": "wait", "noted": .bool(noted), "at": .number(now()), "by": "", "updatedAt": .number(now())]) }; return id
  }
  #endif

  // MARK: 서버가 새 종류를 받는지

  func opened(_ db: Database) throws -> Bool { try Self.meta(db, "kinds")?.bool ?? false }
  public func isOpened() -> Bool { (try? db.read { try opened($0) }) ?? false }
  /// 받게 되면 처음부터 다시 받는다. 예전 판의 앱이 모르고 지나친 기록이 있을 수 있다.
  func open() throws {
    try db.write { db in
      try Self.setMeta(db, "kinds", true)
      if var m = try Self.meta(db, "sync")?.object { m["cursor"] = 0; try Self.setMeta(db, "sync", .object(m)) }
    }
  }
}
