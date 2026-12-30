import CoreGraphics
import Foundation
import GRDB

/// 두 논문이 이어진 까닭. 이름은 웹 앱의 src/views/Graph.tsx와 같다.
public enum Relation: String, Codable, Sendable, CaseIterable, Identifiable {
  case support, extend, contrast, same, cite
  public var id: String { rawValue }
  public var name: String { switch self { case .support: "근거가 됨"; case .extend: "확장함"; case .contrast: "다르게 봄"; case .same: "같은 문제"; case .cite: "인용함" } }
}
/// 논문 사이의 연결. from이 to를 확장하거나 인용한다.
public struct PaperLink: Identifiable, Sendable, Hashable {
  public var id: String, from: String, to: String, relation: Relation, reason: String
  /// 근거로 고른 표시들. 웹 앱은 모르는 항목이지만 그대로 지켜 준다.
  public var marks: [String]
  /// AI가 찾은 근거 문장과, AI의 제안에서 온 연결인지
  public var proofs: [Evidence], byAI: Bool
  public init(id: String = UUID().uuidString.lowercased(), from: String, to: String, relation: Relation, reason: String = "", marks: [String] = [], proofs: [Evidence] = [], byAI: Bool = false) { (self.id, self.from, self.to, self.relation, self.reason, self.marks, self.proofs, self.byAI) = (id, from, to, relation, reason, marks, proofs, byAI) }
  init(id: String, _ f: Fields) {
    self.init(id: id, from: f["from"]?.string ?? "", to: f["to"]?.string ?? "", relation: f["relation"]?.string.flatMap(Relation.init) ?? .cite, reason: f["reason"]?.string ?? "", marks: f["marks"]?.array.compactMap(\.string) ?? [],
      proofs: f["proofs"]?.array.compactMap { e in e["paper"].string.flatMap { p in e["text"].string.map { Evidence(paper: p, lang: e["lang"].string.flatMap(Lang.init) ?? .en, n: e["n"].int ?? 0, text: $0) } } } ?? [], byAI: f["by"]?.string == "ai")
  }
  public func other(than paper: String) -> String { from == paper ? to : from }
  public func touches(_ paper: String) -> Bool { from == paper || to == paper }
}

extension Store {
  public enum LinkError: Error { case itself, repeated }
  /// 연결을 넣거나 고친다. 같은 두 논문을 같은 관계로 두 번 잇지 않는다.
  public func put(_ l: PaperLink) throws {
    guard l.from != l.to, !l.from.isEmpty, !l.to.isEmpty else { throw LinkError.itself }
    try db.write { db in
      let all = try Self.all(db, .link, PaperLink.init)
      if all.contains(where: { $0.id != l.id && $0.relation == l.relation && $0.from == l.from && $0.to == l.to }) { throw LinkError.repeated }
      var f = try Self.fields(db, .link, l.id) ?? ["by": l.byAI ? "ai" : "me"]
      f["from"] = .string(l.from); f["to"] = .string(l.to); f["relation"] = .string(l.relation.rawValue); f["reason"] = .string(l.reason.trimmed); f["deletedAt"] = .null
      if !l.marks.isEmpty || f["marks"] != nil { f["marks"] = .array(l.marks.map { .string($0) }) }
      if !l.proofs.isEmpty || f["proofs"] != nil { f["proofs"] = .array(l.proofs.map { ["paper": .string($0.paper), "lang": .string($0.lang.rawValue), "n": .number(Double($0.n)), "text": .string($0.text)] }) }
      f["updatedAt"] = .number(now()); try Self.put(db, .link, l.id, f)
    }
  }
}

/// 그래프의 점을 놓는 규칙. 이어진 논문은 가까이, 같은 폴더의 논문은 모아 두고, 이름이 겹치지 않게 한다. 같은 자료면 늘 같은 모양이다.
public enum GraphLayout {
  public struct Node: Sendable, Equatable { public var id: String, group: String; public init(id: String, group: String) { (self.id, self.group) = (id, group) } }
  /// 이름표 하나가 차지하는 크기
  public static let cell = CGSize(width: 132, height: 74)

  /// near에 준 점은 그 근처에 두어, 논문 한 편이 늘어도 전체 모양이 흔들리지 않게 한다. fixed는 사용자가 끌어다 놓은 점이다.
  public static func place(_ nodes: [Node], _ edges: [(String, String)], near: [String: CGPoint] = [:], fixed: Set<String> = []) -> [String: CGPoint] {
    let n = nodes.count; guard n > 0 else { return [:] }
    let index = Dictionary(nodes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }), lines = edges.compactMap { a, b in index[a].flatMap { i in index[b].map { (i, $0) } } }.filter { $0 != $1 }
    var groups: [String] = []; for x in nodes where !groups.contains(x.group) { groups.append(x.group) }
    // 폴더마다 둥글게 자리를 잡고, 그 안에서 나선으로 편다
    let ring = groups.count > 1 ? 120 * Double(groups.count).squareRoot() + 30 * Double(n).squareRoot() : 0; var filled: [String: Int] = [:]
    var x = [Double](repeating: 0, count: n), y = x
    for (i, node) in nodes.enumerated() {
      if let p = near[node.id] { (x[i], y[i]) = (p.x, p.y); continue }
      let g = Double(groups.firstIndex(of: node.group)!) / Double(groups.count) * 2 * .pi - .pi / 2, k = Double(filled[node.group, default: 0]); filled[node.group, default: 0] += 1
      if let l = lines.first(where: { ($0.0 == i && near[nodes[$0.1].id] != nil) || ($0.1 == i && near[nodes[$0.0].id] != nil) }), let p = near[nodes[l.0 == i ? l.1 : l.0].id] { (x[i], y[i]) = (p.x + 90 * cos(k * 2.4 + 0.7), p.y + 70 * sin(k * 2.4 + 0.7)); continue }
      x[i] = ring * cos(g) + 62 * k.squareRoot() * cos(k * 2.399963); y[i] = 0.72 * ring * sin(g) + 48 * k.squareRoot() * sin(k * 2.399963)
    }
    let known = nodes.map { near[$0.id] != nil }, held = nodes.map { fixed.contains($0.id) }, settled = known.contains(true), rounds = n > 1 ? (settled ? 90 : 320) : 0
    for r in 0..<rounds {
      let heat = (settled ? 14.0 : 46.0) * pow(1 - Double(r) / Double(rounds), 1.5) + 0.4
      var fx = [Double](repeating: 0, count: n), fy = fx, sum: [String: (Double, Double, Double)] = [:]
      for i in 0..<n { let s = sum[nodes[i].group] ?? (0, 0, 0); sum[nodes[i].group] = (s.0 + x[i], s.1 + y[i], s.2 + 1) }
      for i in 0..<n {
        // 이름표가 옆으로 길어서 가로를 더 띄운다
        for j in (i + 1)..<max(i + 1, n) { let dx = (x[i] - x[j]) / 1.5, dy = y[i] - y[j], d = max(dx * dx + dy * dy, 25), f = 9800 / d; fx[i] += f * dx / d.squareRoot() * 1.5; fy[i] += f * dy / d.squareRoot(); fx[j] -= f * dx / d.squareRoot() * 1.5; fy[j] -= f * dy / d.squareRoot() }
        let s = sum[nodes[i].group]!; if groups.count > 1 { fx[i] += (s.0 / s.2 - x[i]) * 0.09; fy[i] += (s.1 / s.2 - y[i]) * 0.09 }
        fx[i] -= x[i] * 0.045; fy[i] -= y[i] * 0.06
      }
      for (a, b) in lines { let dx = x[b] - x[a], dy = y[b] - y[a], d = max((dx * dx + dy * dy).squareRoot(), 1), f = (d - 150) * 0.09; fx[a] += f * dx / d; fy[a] += f * dy / d; fx[b] -= f * dx / d; fy[b] -= f * dy / d }
      for i in 0..<n where !held[i] { let d = max((fx[i] * fx[i] + fy[i] * fy[i]).squareRoot(), 0.01), m = min(d, heat) * (known[i] ? 0.05 : 1); x[i] += fx[i] / d * m; y[i] += fy[i] / d * m }
    }
    // 마지막으로 이름이 겹친 점을 조금씩 떼어 놓는다
    for _ in 0..<80 {
      var moved = false
      for i in 0..<n { for j in (i + 1)..<max(i + 1, n) {
        let dx = x[j] - x[i], dy = y[j] - y[i], ox = cell.width - abs(dx), oy = cell.height - abs(dy); if ox <= 0 || oy <= 0 || (held[i] && held[j]) { continue }
        moved = true; let a = held[i] ? 0.0 : held[j] ? 1.0 : 0.5
        if ox / cell.width < oy / cell.height { let s = (dx < 0 ? -1.0 : 1.0) * (ox + 1); x[i] -= s * a; x[j] += s * (1 - a) } else { let s = (dy < 0 ? -1.0 : 1.0) * (oy + 1); y[i] -= s * a; y[j] += s * (1 - a) }
      } }
      if !moved { break }
    }
    return Dictionary(uniqueKeysWithValues: nodes.indices.map { (nodes[$0].id, CGPoint(x: x[$0].rounded(), y: y[$0].rounded())) })
  }
  /// 한 논문을 가운데에 두고 이어진 논문을 둘레에 놓는다
  public static func around(_ center: String, _ near: [String], in size: CGSize) -> [String: CGPoint] {
    var out = [center: CGPoint(x: size.width / 2, y: size.height / 2)]
    for (i, id) in near.enumerated() { let t = (near.count < 3 ? 0 : -Double.pi / 2 + 0.35) + Double(i) * 2 * .pi / Double(near.count), far = near.count > 10 && i % 2 == 1 ? 0.66 : 1.0; out[id] = CGPoint(x: size.width / 2 + cos(t) * min(size.width * 0.38, 420) * far, y: size.height / 2 + sin(t) * size.height * 0.37 * far) }
    return out
  }
}
