import CryptoKit
import Foundation

public enum ServerError: Error, Equatable {
  case offline, credentials, key, schema, signedOut, address, other(String)
  /// 다음에 할 일이 보이는 말
  public var text: String {
    switch self {
    case .offline: "서버에 연결하지 못했습니다. 인터넷 연결과 프로젝트 주소를 확인해 주세요."
    case .credentials: "이메일이나 비밀번호가 맞지 않습니다."
    case .key: "공개 키가 맞지 않습니다. Supabase의 API Keys 화면에서 다시 복사해 주세요."
    case .schema: "Supabase에 필요한 표가 없습니다. schema.sql을 SQL Editor에서 실행해 주세요."
    case .signedOut: "로그인이 끝났습니다. 다시 로그인해 주세요."
    case .address: "프로젝트 주소가 맞지 않습니다. https://로 시작하는 주소를 넣어 주세요."
    case .other(let m): "동기화하지 못했습니다. \(m)"
    }
  }
}
public struct Session: Codable, Sendable, Equatable { public var url: URL, key: String, access: String, refresh: String, expires: Double, user: String, email: String }

/// 로그인 정보를 두는 곳. 앱에서는 키체인, 시험에서는 메모리를 쓴다.
public protocol Vault: Sendable { func load() -> Session?; func save(_ s: Session?) }

/// Supabase에서 이 앱이 쓰는 것만 부른다: 로그인, rpc 두 개, PDF 보관함
public actor Server {
  public private(set) var session: Session
  private let vault: Vault, http: URLSession
  private var refreshing: Task<Void, Error>?

  public init(session: Session, vault: Vault, http: URLSession = Server.http) { (self.session, self.vault, self.http) = (session, vault, http) }
  public static let http: URLSession = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 20; c.waitsForConnectivity = false; c.httpCookieStorage = nil; return URLSession(configuration: c) }()

  public static func signIn(url: String, key: String, email: String, password: String, vault: Vault) async throws -> Server {
    let address = url.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: ["/"])
    guard let u = URL(string: address), let host = u.host(), u.scheme == "https" || (u.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)) else { throw ServerError.address }
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    let s = try await token(url: u, key: key, grant: "password", body: ["email": .string(email.trimmingCharacters(in: .whitespaces)), "password": .string(password)], http: http)
    vault.save(s)
    return Server(session: s, vault: vault)
  }
  private static func token(url: URL, key: String, grant: String, body: JSON, http: URLSession) async throws -> Session {
    var r = URLRequest(url: url.appending(path: "auth/v1/token").appending(queryItems: [.init(name: "grant_type", value: grant)]))
    r.httpMethod = "POST"; r.httpBody = body.data
    r.setValue(key, forHTTPHeaderField: "apikey"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let j = try JSON(data: try await send(r, http))
    guard let a = j["access_token"].string, let f = j["refresh_token"].string, let id = j["user"]["id"].string else { throw ServerError.other("로그인 응답을 읽지 못했습니다.") }
    return Session(url: url, key: key, access: a, refresh: f, expires: Date().timeIntervalSince1970 + (j["expires_in"].double ?? 3600), user: id, email: j["user"]["email"].string ?? "")
  }
  /// 갱신 표는 한 번만 쓸 수 있다. 여러 요청이 겹쳐도 한 번만 갱신한다.
  private func renew() async throws {
    if let refreshing { return try await refreshing.value }
    let old = session, t = Task { [http, vault] in
      do {
        let s = try await Self.token(url: old.url, key: old.key, grant: "refresh_token", body: ["refresh_token": .string(old.refresh)], http: http)
        vault.save(s); self.set(s)
      } catch ServerError.credentials { throw ServerError.signedOut }
    }
    refreshing = t; defer { refreshing = nil }
    try await t.value
  }
  private func set(_ s: Session) { session = s }

  private func call(_ path: String, _ method: String, body: Data? = nil, file: URL? = nil, type: String = "application/json") async throws -> Data {
    if session.expires - Date().timeIntervalSince1970 < 60 { try await renew() }
    for attempt in 0...1 {
      var r = URLRequest(url: session.url.appending(path: path)); r.httpMethod = method
      r.setValue(session.key, forHTTPHeaderField: "apikey"); r.setValue("Bearer \(session.access)", forHTTPHeaderField: "Authorization"); r.setValue(type, forHTTPHeaderField: "Content-Type")
      if file != nil { r.timeoutInterval = 300 } else { r.httpBody = body }
      do { return try await Self.send(r, http, file: file) } catch ServerError.signedOut where attempt == 0 { try await renew() }
    }
    throw ServerError.signedOut
  }
  private static func send(_ r: URLRequest, _ http: URLSession, file: URL? = nil) async throws -> Data {
    let data: Data, reply: URLResponse
    do { if let file { (data, reply) = try await http.upload(for: r, fromFile: file) } else { (data, reply) = try await http.data(for: r) } } catch let e as URLError { if e.code == .cancelled { throw CancellationError() }; throw ServerError.offline }
    let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
    if (200..<300).contains(status) { return data }
    let j = (try? JSON(data: data)) ?? .null, code = j["error_code"].string ?? j["code"].string ?? j["statusCode"].string ?? "", message = j["msg"].string ?? j["message"].string ?? j["error_description"].string ?? "오류 \(status)"
    // 보관함은 진짜 상태를 본문에 적기도 한다
    let deep = j["statusCode"].string.flatMap(Int.init) ?? status
    switch true {
    case code == "email_not_confirmed": throw ServerError.other("이메일 확인이 끝나지 않았습니다. Supabase의 Authentication에서 사용자를 확인됨으로 바꿔 주세요.")
    case code == "invalid_credentials" || code == "refresh_token_not_found" || code == "refresh_token_already_used": throw ServerError.credentials
    case message.localizedCaseInsensitiveContains("api key"): throw ServerError.key
    case status == 401 || code == "PGRST301" || code == "PGRST303" || message.contains("exp\" claim"): throw ServerError.signedOut
    case code == "PGRST202" || code == "42883": throw ServerError.schema
    case deep == 409 || message.localizedCaseInsensitiveContains("already exists"): throw ServerError.other("409")
    case deep == 404: throw ServerError.other("404")
    case status >= 500: throw ServerError.offline
    default: throw ServerError.other(message)
    }
  }

  func pull(since: Double) async throws -> (rows: [Row], last: Double) {
    let j = try JSON(data: try await call("rest/v1/rpc/pull", "POST", body: (["since": .number(since), "lim": 500] as JSON).data))
    // 모양이 다른 답을 "빈 서버"로 잘못 보지 않는다
    guard case .array(let rows) = j["rows"], let last = j["last"].double else { throw ServerError.other("서버의 답을 읽지 못했습니다.") }
    return (rows.compactMap(Row.init), last)
  }
  /// 서버가 받는 종류. 예전 schema.sql을 실행한 서버면 비어 있다.
  func kinds() async throws -> Set<String> {
    do { return Set(try JSON(data: try await call("rest/v1/rpc/kinds", "POST", body: Data("{}".utf8))).array.compactMap(\.string)) } catch ServerError.schema { return [] }
  }
  func push(_ changes: [Change]) async throws -> [Row] {
    try JSON(data: try await call("rest/v1/rpc/push", "POST", body: (["changes": .array(changes.map(\.json))] as JSON).data)).array.compactMap(Row.init)
  }
  private func path(_ sha: String) -> String { "\(session.user)/\(sha).pdf" }
  func upload(_ sha: String, _ file: URL) async throws {
    do { _ = try await call("storage/v1/object/papers/\(path(sha))", "POST", file: file, type: "application/pdf") } catch ServerError.other("409") { /* 이미 있다 */ }
  }
  /// 보내는 기기가 아직 올리지 않았으면 nil
  func download(_ sha: String) async throws -> Data? {
    do { return try await call("storage/v1/object/authenticated/papers/\(path(sha))", "GET") } catch ServerError.other("404") { return nil }
  }
  func remove(_ shas: [String]) async throws { _ = try await call("storage/v1/object/papers", "DELETE", body: (["prefixes": .array(shas.map { .string(path($0)) })] as JSON).data) }
  public func signOut() async { _ = try? await call("auth/v1/logout?scope=local", "POST"); vault.save(nil) }
}
public func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

/// 로그인 정보를 자료 폴더에 두고 이 Mac의 나만 읽게 한다.
/// 인증서 없이 서명한 Mac 앱은 새로 설치할 때마다 키체인이 암호를 묻는다. 같은 폴더에 논문과 메모가 이미 있으므로 지키는 정도는 같다.
public struct LoginFile: Vault {
  let url: URL
  public init(folder: URL) { url = folder.appending(path: "login.json") }
  public func load() -> Session? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) } }
  public func save(_ s: Session?) {
    guard let s, let d = try? JSONEncoder().encode(s) else { try? FileManager.default.removeItem(at: url); return }
    writeSecret(d, to: url)
  }
}
/// 처음부터 나만 읽을 수 있는 파일로 만든 뒤 바꿔치기한다
func writeSecret(_ d: Data, to url: URL) {
  let next = url.appendingPathExtension("new")
  try? FileManager.default.removeItem(at: next)
  guard FileManager.default.createFile(atPath: next.path, contents: d, attributes: [.posixPermissions: 0o600]) else { return }
  if rename(next.path, url.path) != 0 { try? FileManager.default.removeItem(at: next) }
}
/// 정식으로 서명하는 iPad 앱에서 쓴다.
public struct Keychain: Vault {
  let service: String
  public init(service: String = "io.github.jys1025.papernotes") { self.service = service }
  private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "supabase"] }
  public func load() -> Session? {
    var out: CFTypeRef?
    guard SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
    return try? JSONDecoder().decode(Session.self, from: d)
  }
  public func save(_ s: Session?) {
    guard let s, let d = try? JSONEncoder().encode(s) else { SecItemDelete(query as CFDictionary); return }
    if SecItemUpdate(query as CFDictionary, [kSecValueData as String: d] as CFDictionary) == errSecItemNotFound {
      SecItemAdd(query.merging([kSecValueData as String: d, kSecAttrLabel as String: "Paper Notes", kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]) { $1 } as CFDictionary, nil)
    }
  }
}
public final class MemoryVault: Vault, @unchecked Sendable {
  private let lock = NSLock(); private var s: Session?
  public init() {}
  public func load() -> Session? { lock.withLock { s } }
  public func save(_ n: Session?) { lock.withLock { s = n } }
}
