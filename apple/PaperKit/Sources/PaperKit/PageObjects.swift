import Foundation

/// PDF 파일에서 쪽마다의 객체 번호를 읽는다. 웹 앱의 주석 기록은 쪽을 이 번호로 가리키는데 PDFKit은 알려 주지 않는다.
/// 쪽 나무를 따라가는 데 필요한 만큼만 읽는다. 읽지 못하면 nil이고, 그때는 칠하지 않는다.
struct PageObjects {
  indirect enum Value { case null, number(Double), name(String), array([Value]), dict([String: Value]), ref(Int), other
    subscript(_ k: String) -> Value { if case .dict(let d) = self { d[k] ?? .null } else { .null } }
    var int: Int? { if case .number(let n) = self, n.magnitude < 1e15 { Int(n) } else { nil } }
    var ref: Int? { if case .ref(let n) = self { n } else { nil } }
    var name: String? { if case .name(let s) = self { s } else { nil } }
    var array: [Value] { if case .array(let a) = self { a } else { [] } }
  }
  private enum Spot { case at(Int), within(Int, Int) }

  private let b: [UInt8]
  private var i = 0, base = 0, spots: [Int: Spot] = [:], root: Int?, packed: [Int: [Int: Value]] = [:]

  static func numbers(_ data: Data, count: Int) -> [Int]? {
    var p = PageObjects(data)
    for rebuild in [false, true] {
      p.spots = [:]; p.root = nil; p.packed = [:]
      if rebuild { p.scan() } else { p.follow() }
      if let r = p.root, let top = p.load(r)["Pages"].ref { var out: [Int] = [], seen = Set<Int>(); p.walk(top, &out, &seen); if out.count == count { return out } }
    }
    return nil
  }
  private init(_ d: Data) { b = [UInt8](d); base = find("%PDF-", from: 0, to: 1024) ?? 0 }

  private mutating func walk(_ n: Int, _ out: inout [Int], _ seen: inout Set<Int>) {
    guard seen.insert(n).inserted, seen.count < 200_000 else { return }
    let node = load(n)
    if case .array(let kids) = deref(node["Kids"]) { for k in kids { if let r = k.ref { walk(r, &out, &seen) } } } else { out.append(n) }
  }
  private mutating func deref(_ v: Value) -> Value { if let r = v.ref { load(r) } else { v } }

  // MARK: 객체가 있는 자리

  private mutating func follow() {
    var from = max(0, b.count - 2048), last: Int?
    while let k = find("startxref", from: from, to: b.count) { last = k; from = k + 9 }
    guard let last else { return }
    i = last + 9; guard var next = parse().int else { return }
    var seen = Set<Int>(), more: [Int] = []
    while seen.insert(next).inserted, next >= 0, base + next < b.count {
      i = base + next; let t = table()
      if root == nil { root = t["Root"].ref }
      if let x = t["XRefStm"].int { more.append(x) }
      if let p = t["Prev"].int { more.append(p) }
      guard !more.isEmpty else { return }
      next = more.removeFirst()
    }
  }
  /// 자리표 하나를 읽고 꼬리말을 돌려준다. 새 것부터 읽으므로 먼저 나온 자리가 맞다.
  private mutating func table() -> Value {
    skip()
    if match("xref") {
      while true {
        skip(); if match("trailer") { return parse() }
        guard let first = parse().int, let n = parse().int, n >= 0, n < 10_000_000 else { return .null }
        for k in 0..<n {
          guard let at = parse().int, parse().int != nil else { return .null }
          skip(); if i >= b.count { return .null }
          if b[i] == 0x6E, at > 0 { put(first + k, .at(at)) }
          i += 1
        }
      }
    }
    guard parse().int != nil, parse().int != nil, matchNext("obj") else { return .null }
    let d = parse(); guard let s = stream(d) else { return d }
    let w = d["W"].array.map { $0.int ?? 0 }, size = d["Size"].int ?? 0; guard w.count >= 3, w.allSatisfy({ $0 >= 0 && $0 < 9 }), w.reduce(0, +) > 0 else { return d }
    var index = d["Index"].array.compactMap(\.int); if index.isEmpty { index = [0, size] }
    var p = 0
    func read(_ n: Int) -> Int { var v = 0; for _ in 0..<n { v = v << 8 | Int(s[p]); p += 1 }; return v }
    for k in stride(from: 0, to: index.count - 1, by: 2) {
      for n in index[k]..<(index[k] + max(0, index[k + 1])) {
        guard p + w[0] + w[1] + w[2] <= s.count else { return d }
        let type = w[0] == 0 ? 1 : read(w[0]), a = read(w[1]), c = read(w[2])
        if type == 1 { put(n, .at(a)) } else if type == 2 { put(n, .within(a, c)) }
      }
    }
    return d
  }
  private mutating func put(_ n: Int, _ s: Spot) { if spots[n] == nil { spots[n] = s } }

  /// 자리표가 깨진 파일은 처음부터 훑어 객체를 찾는다.
  private mutating func scan() {
    base = 0; var from = 0, packs: [Int] = []
    while let k = find(" obj", from: from, to: b.count) {
      from = k + 4; var s = k
      while s > 0, digit(b[s - 1]) { s -= 1 }; guard s < k, s > 0, white(b[s - 1]) else { continue }
      s -= 1; while s > 0, white(b[s - 1]) { s -= 1 }; let e = s; while s > 0, digit(b[s - 1]) { s -= 1 }
      guard s < e, let n = Int(String(decoding: b[s..<e], as: UTF8.self)) else { continue }
      spots[n] = .at(s)
      let v = load(n); if v["Type"].name == "Catalog" { root = n }; if v["Type"].name == "ObjStm" { packs.append(n) }
    }
    for p in packs { for (n, v) in unpack(p) { if spots[n] == nil { spots[n] = .within(p, 0) }; if v["Type"].name == "Catalog" { root = n } } }
  }

  private mutating func load(_ n: Int) -> Value {
    switch spots[n] {
    case .at(let o): guard o >= 0, o < b.count else { return .null }; i = base + o; guard i < b.count, parse().int == n, parse().int != nil, matchNext("obj") else { return .null }; return parse()
    case .within(let s, _): return unpack(s)[n] ?? .null
    case nil: return .null
    }
  }
  /// 압축된 객체 묶음을 푼다.
  private mutating func unpack(_ n: Int) -> [Int: Value] {
    if let p = packed[n] { return p }
    packed[n] = [:]
    guard case .at = spots[n] else { return [:] }
    let d = load(n); guard let count = d["N"].int, let first = d["First"].int, first >= 0, first < 1 << 30, let s = stream(d) else { return [:] }
    var q = PageObjects(Data(s)), heads: [(Int, Int)] = [], out: [Int: Value] = [:]; q.i = 0
    for _ in 0..<max(0, min(count, 100_000)) { guard let a = q.parse().int, let o = q.parse().int else { break }; heads.append((a, o)) }
    for (a, o) in heads where o >= 0 && o < s.count && first + o < s.count { q.i = first + o; out[a] = q.parse() }
    packed[n] = out; return out
  }
  /// 방금 읽은 사전 바로 뒤의 자료
  private mutating func stream(_ d: Value) -> [UInt8]? {
    skip(); guard match("stream") else { return nil }
    if i < b.count, b[i] == 13 { i += 1 }; if i < b.count, b[i] == 10 { i += 1 }
    let at = i; var n = d["Length"].int ?? deref(d["Length"]).int ?? -1
    if n < 0 || at + n > b.count { n = (find("endstream", from: at, to: b.count) ?? at) - at }
    let raw = Array(b[at..<(at + n)]), filters = d["Filter"].name.map { [$0] } ?? d["Filter"].array.compactMap(\.name)
    if filters.isEmpty { return raw }
    guard filters == ["FlateDecode"], raw.count > 2, let out = try? (Data(raw[2...]) as NSData).decompressed(using: .zlib) else { return nil }
    let parms = d["DecodeParms"].array.first ?? d["DecodeParms"], bytes = [UInt8](out as Data)
    guard let k = parms["Predictor"].int, k >= 10 else { return bytes }
    let w = max(1, (parms["Columns"].int ?? 1) * (parms["Colors"].int ?? 1) * (parms["BitsPerComponent"].int ?? 8) / 8); var row = [UInt8](repeating: 0, count: w), plain: [UInt8] = []; plain.reserveCapacity(bytes.count)
    for s in stride(from: 0, to: bytes.count - w, by: w + 1) {
      var next = row; let kind = bytes[s]
      for x in 0..<w {
        let v = bytes[s + 1 + x], left = x > 0 ? Int(next[x - 1]) : 0, up = Int(row[x]), corner = x > 0 ? Int(row[x - 1]) : 0
        let add = switch kind { case 1: left; case 2: up; case 3: (left + up) / 2; case 4: { let p = left + up - corner, a = abs(p - left), c = abs(p - up), e = abs(p - corner); return a <= c && a <= e ? left : c <= e ? up : corner }(); default: 0 }
        next[x] = v &+ UInt8(truncatingIfNeeded: add)
      }
      plain += next; row = next
    }
    return plain
  }

  // MARK: 글자 읽기

  private func white(_ c: UInt8) -> Bool { c == 32 || (9...13).contains(c) || c == 0 }
  private func digit(_ c: UInt8) -> Bool { (48...57).contains(c) }
  private func mark(_ c: UInt8) -> Bool { "()<>[]{}/%".utf8.contains(c) }
  private mutating func skip() { while i < b.count { if white(b[i]) { i += 1 } else if b[i] == 0x25 { while i < b.count, b[i] != 10, b[i] != 13 { i += 1 } } else { return } } }
  private mutating func match(_ s: String) -> Bool { let u = Array(s.utf8); guard i + u.count <= b.count, b[i..<(i + u.count)].elementsEqual(u) else { return false }; i += u.count; return true }
  private mutating func matchNext(_ s: String) -> Bool { skip(); return match(s) }
  private func find(_ s: String, from: Int, to: Int) -> Int? {
    let u = Array(s.utf8); var k = from; let end = min(to, b.count) - u.count
    while k <= end { if b[k] == u[0], b[k..<(k + u.count)].elementsEqual(u) { return k }; k += 1 }
    return nil
  }
  private mutating func parse(_ depth: Int = 0) -> Value {
    skip(); guard i < b.count, depth < 60 else { return .null }
    switch b[i] {
    case 0x2F: // 이름
      i += 1; var s: [UInt8] = []
      while i < b.count, !white(b[i]), !mark(b[i]) { if b[i] == 0x23, i + 2 < b.count, let v = UInt8(String(decoding: b[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) { s.append(v); i += 3 } else { s.append(b[i]); i += 1 } }
      return .name(String(decoding: s, as: UTF8.self))
    case 0x5B: i += 1; var a: [Value] = []; while true { skip(); if i >= b.count { return .array(a) }; if b[i] == 0x5D { i += 1; return .array(a) }; let s = i; a.append(parse(depth + 1)); if i == s { i += 1 } }
    case 0x3C where i + 1 < b.count && b[i + 1] == 0x3C:
      i += 2; var d: [String: Value] = [:]
      while true { skip(); if i >= b.count { return .dict(d) }; if b[i] == 0x3E { i += 2; return .dict(d) }; let s = i; if case .name(let k) = parse(depth + 1) { d[k] = parse(depth + 1) }; if i == s { i += 1 } }
    case 0x3C: while i < b.count, b[i] != 0x3E { i += 1 }; i += 1; return .other
    case 0x28: var n = 0; repeat { if b[i] == 0x5C { i += 1 } else if b[i] == 0x28 { n += 1 } else if b[i] == 0x29 { n -= 1 }; i += 1 } while n > 0 && i < b.count; return .other
    case let c where digit(c) || c == 0x2B || c == 0x2D || c == 0x2E:
      let v = number(); guard v >= 0, v.rounded() == v else { return .number(v) }
      // "12 0 R"은 다른 객체를 가리킨다
      let back = i; skip(); if i < b.count, digit(b[i]) { let g = number(); skip(); if g.rounded() == g, i < b.count, b[i] == 0x52, i + 1 == b.count || white(b[i + 1]) || mark(b[i + 1]) { i += 1; return .ref(Int(v)) } }
      i = back; return .number(v)
    default: let s = i; while i < b.count, !white(b[i]), !mark(b[i]) { i += 1 }; return b[s..<i].elementsEqual("null".utf8) ? .null : .other
    }
  }
  private mutating func number() -> Double { let s = i; while i < b.count, digit(b[i]) || b[i] == 0x2E || b[i] == 0x2D || b[i] == 0x2B { i += 1 }; return Double(String(decoding: b[s..<i], as: UTF8.self)) ?? 0 }
}
