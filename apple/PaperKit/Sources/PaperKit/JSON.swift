import Foundation

/// 서버와 주고받는 기록의 값. 이 앱이 모르는 항목도 그대로 지키려고 형식을 정하지 않고 다룬다.
public enum JSON: Hashable, Sendable {
  case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

  public init(_ any: Any?) {
    switch any {
    case let n as NSNumber: self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
    case let s as String: self = .string(s)
    case let a as [Any]: self = .array(a.map { JSON($0) })
    case let o as [String: Any]: self = .object(o.mapValues { JSON($0) })
    default: self = .null
    }
  }
  public init(data: Data) throws { self.init(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) }
  public init(text: String) throws { try self.init(data: Data(text.utf8)) }

  var any: Any {
    switch self {
    case .null: NSNull()
    case .bool(let b): b
    // 시각과 번호가 소수점 없이 나가게 한다
    case .number(let n): n.rounded() == n && abs(n) < 9e15 ? NSNumber(value: Int64(n)) : NSNumber(value: n)
    case .string(let s): s
    case .array(let a): a.map(\.any)
    case .object(let o): o.mapValues(\.any)
    }
  }
  /// 항목 차례가 늘 같아서, 글자만 견주어도 값이 같은지 알 수 있다.
  public var data: Data { (try? JSONSerialization.data(withJSONObject: any, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("null".utf8) }
  public var text: String { String(decoding: data, as: UTF8.self) }

  public subscript(_ key: String) -> JSON { if case .object(let o) = self { o[key] ?? .null } else { .null } }
  public var string: String? { if case .string(let s) = self { s } else { nil } }
  public var double: Double? { if case .number(let n) = self { n } else { nil } }
  public var int: Int? { double.map { Int($0) } }
  public var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
  public var array: [JSON] { if case .array(let a) = self { a } else { [] } }
  public var object: [String: JSON] { if case .object(let o) = self { o } else { [:] } }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
  public init(stringLiteral v: String) { self = .string(v) }
  public init(integerLiteral v: Int) { self = .number(Double(v)) }
  public init(booleanLiteral v: Bool) { self = .bool(v) }
  // nil 리터럴은 일부러 받지 않는다. JSON?의 nil과 JSON의 null이 말없이 섞인다.
  public init(arrayLiteral v: JSON...) { self = .array(v) }
  public init(dictionaryLiteral v: (String, JSON)...) { self = .object(Dictionary(v, uniquingKeysWith: { $1 })) }
}

public typealias Fields = [String: JSON]
/// 1970년부터 센 밀리초. 웹 앱과 같은 단위다.
public func now() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }
