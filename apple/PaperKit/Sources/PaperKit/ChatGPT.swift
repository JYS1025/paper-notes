import CryptoKit
import Foundation
import Network
import Security

/// 내 ChatGPT 요금제로 AI를 쓴다. 브라우저에서 로그인하고, 받은 표로 이 기기에서 바로 요청한다.
/// 규격: https://developers.openai.com/siwc/token-sharing-open-source
public enum ChatError: Error, Equatable {
  case offline, denied, signedOut, noPlan, notEligible, limit, busy, unsupported(String), badReply, port, other(String)
  // Claude Code를 불러 쓸 때
  case noClaude, claudeSignedOut, claudeLimit(String), claudeBusy
  /// 다음에 할 일이 보이는 말
  public var text: String {
    switch self {
    case .offline: "OpenAI에 연결하지 못했습니다. 인터넷 연결을 확인해 주세요."
    case .denied: "로그인을 마치지 않았습니다."
    case .signedOut: "ChatGPT 로그인이 끝났습니다. 다시 로그인해 주세요."
    case .noPlan: "ChatGPT 요금제 사용이 허용되지 않았습니다. 다시 로그인해 요금제 사용을 허용해 주세요."
    case .notEligible: "이 계정에서는 요금제를 다른 앱에 쓸 수 없습니다. ChatGPT Plus나 Pro인지 확인해 주세요."
    case .limit: "ChatGPT 사용 한도에 닿았습니다. 남은 사용량은 ChatGPT 설정에서 볼 수 있습니다."
    case .busy: "OpenAI가 지금 답하지 못합니다. 잠시 뒤 다시 해 보세요."
    case .unsupported(let what): "이 요청을 받지 않습니다. (\(what))"
    case .badReply: "답을 읽지 못했습니다."
    case .port: "로그인을 받을 자리를 열지 못했습니다. 잠시 뒤 다시 해 보세요."
    case .other(let m): "요청하지 못했습니다. \(m)"
    case .noClaude: "이 Mac에서 Claude Code를 찾지 못했습니다. 터미널에서 Claude Code를 설치하고 로그인해 주세요."
    case .claudeSignedOut: "Claude Code에 로그인되어 있지 않습니다. 터미널에서 claude를 실행해 로그인해 주세요."
    case .claudeLimit(let m): "Claude의 남은 사용량이 없습니다." + (m.isEmpty ? "" : " (\(m))")
    case .claudeBusy: "Claude가 지금 답하지 못합니다. 잠시 뒤 다시 해 보세요."
    }
  }
}
/// 로그인 하나. 로그아웃해도 기기 번호(host)와 등록 번호(client)는 남겨 다음 로그인에 다시 쓴다.
public struct ChatLogin: Codable, Sendable, Equatable {
  public var host: String, client: String?, email = "", subject = "", id: String?, access: String?, refresh: String?, expires = 0.0, scopes: [String] = []
  public init(host: String = "urn:uuid:" + UUID().uuidString.lowercased()) { self.host = host }
  public var isOn: Bool { refresh != nil }
  /// 요금제를 써도 된다는 허락까지 받았는지
  public var hasPlan: Bool { scopes.contains(ChatGPT.planScope) }
}
public protocol ChatVault: Sendable { func load() -> ChatLogin?; func save(_ l: ChatLogin) }
/// 자료 폴더에 두고 이 Mac의 나만 읽게 한다
public struct ChatFile: ChatVault {
  let url: URL
  public init(folder: URL) { url = folder.appending(path: "chatgpt.json") }
  public func load() -> ChatLogin? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ChatLogin.self, from: $0) } }
  public func save(_ l: ChatLogin) { if let d = try? JSONEncoder().encode(l) { writeSecret(d, to: url) } }
}
public struct ChatModel: Sendable, Equatable, Identifiable { public var id: String, name: String; public init(id: String, name: String) { (self.id, self.name) = (id, name) } }

/// 주고받은 말 한 번
public struct ChatMessage: Sendable, Equatable { public enum Who: String, Sendable { case user, assistant }; public var who: Who, text: String; public init(_ who: Who, _ text: String) { (self.who, self.text) = (who, text) } }

public actor ChatGPT {
  /// 요청을 보낼 곳. 시험에서는 가짜 서버로 바꾼다.
  public struct Site: Sendable {
    public var issuer: String, authorize: URL, token: URL, revoke: URL, keys: URL, api: URL
    public init(_ base: String, api: String) { let u = URL(string: base)!; (issuer, authorize, token, revoke, keys, self.api) = (base, u.appending(path: "api/accounts/authorize"), u.appending(path: "api/accounts/oauth/token"), u.appending(path: "api/accounts/oauth/revoke"), u.appending(path: ".well-known/jwks.json"), URL(string: api)!) }
    public static let openai = Site("https://auth.openai.com", api: "https://api.openai.com/v1")
  }
  /// 진행 중인 로그인 한 번. 돌아온 답이 이것과 맞아야만 받아들인다.
  public struct Attempt: Sendable { public var url: URL; let state: String, nonce: String, verifier: String, redirect: String, client: String? }
  static let planScope = "chatgpt.tokens.use.direct", scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct", resource = "https://api.openai.com/v1", newcomer = "dynamic_agent_client"

  public private(set) var login: ChatLogin
  private let vault: ChatVault, site: Site, http: URLSession
  private var refreshing: Task<Void, Error>?

  public init(vault: ChatVault, site: Site = .openai, http: URLSession = ChatGPT.http) {
    (self.vault, self.site, self.http) = (vault, site, http); login = vault.load() ?? ChatLogin()
  }
  public static let http: URLSession = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 120; c.timeoutIntervalForResource = 900; c.httpCookieStorage = nil; c.urlCache = nil; return URLSession(configuration: c) }()
  private func keep(_ l: ChatLogin) { login = l; vault.save(l) }

  // MARK: 로그인

  /// 브라우저에서 열 주소를 만든다. consent를 켜면 요금제 사용을 다시 묻는다.
  public func begin(port: UInt16, consent: Bool = false) -> Attempt {
    // 기기 번호는 첫 로그인 전에 적어 둔다
    vault.save(login)
    let verifier = Self.random(48), state = Self.random(24), nonce = Self.random(24), redirect = "http://127.0.0.1:\(port)/auth/callback"
    var q: [(String, String)] = [("client_id", login.client ?? Self.newcomer), ("ext_agent_host_id", login.host), ("response_type", "code"), ("redirect_uri", redirect), ("scope", Self.scopes), ("resource", Self.resource), ("state", state), ("nonce", nonce), ("code_challenge", Self.url64(Data(SHA256.hash(data: Data(verifier.utf8))))), ("code_challenge_method", "S256")]
    if login.client == nil { q.append(("agent_name_hint", "Paper Notes")) } else if !login.email.isEmpty { q.append(("login_hint", login.email)) }
    if consent { q.append(("prompt", "consent")) }
    return Attempt(url: URL(string: site.authorize.absoluteString + "?" + Self.form(q))!, state: state, nonce: nonce, verifier: verifier, redirect: redirect, client: login.client)
  }
  /// 브라우저가 돌려준 주소를 확인하고 표로 바꾼다
  public func finish(_ callback: URL, _ a: Attempt) async throws {
    let q = (URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []).reduce(into: [String: String]()) { $0[$1.name] = $1.value }
    guard q["state"] == a.state else { throw ChatError.badReply }
    if q["error"] != nil { throw ChatError.denied }
    guard let code = q["code"], let client = a.client ?? q["client_id"], client != Self.newcomer, q["client_id"] == nil || q["client_id"] == client else { throw ChatError.badReply }
    let r: JSON; do { r = try await token([("grant_type", "authorization_code"), ("client_id", client), ("code", code), ("code_verifier", a.verifier), ("redirect_uri", a.redirect), ("resource", Self.resource)]) } catch ChatError.signedOut { throw ChatError.other("로그인을 마치지 못했습니다. 다시 해 보세요.") }
    guard let id = r["id_token"].string, let access = r["access_token"].string, let refresh = r["refresh_token"].string else { throw ChatError.badReply }
    let claims = try await verify(id, client: client, nonce: a.nonce)
    guard let subject = claims["sub"].string else { throw ChatError.badReply }
    var l = ChatLogin(host: login.host); l.client = client; l.email = claims["email"].string ?? ""; l.subject = subject; l.id = id; l.access = access; l.refresh = refresh
    l.expires = Date().timeIntervalSince1970 + (r["expires_in"].double ?? 3600)
    // 허락한 범위는 답에 적힌 것만 믿는다. 답에 없으면 돌아온 주소의 것을 본다.
    l.scopes = (r["scope"].string ?? q["scope"] ?? "").split(whereSeparator: { $0 == " " || $0 == "+" }).map(String.init)
    keep(l)
  }
  /// 서명, 발급한 곳, 받는 앱, 유효 시간, 이번 로그인의 번호를 모두 확인한다
  private func verify(_ jwt: String, client: String, nonce: String) async throws -> JSON {
    let p = jwt.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard p.count == 3, let head = Self.from64(p[0]).flatMap({ try? JSON(data: $0) }), let body = Self.from64(p[1]).flatMap({ try? JSON(data: $0) }), let sign = Self.from64(p[2]), head["alg"].string == "RS256" else { throw ChatError.badReply }
    let keys = try JSON(data: try await send(URLRequest(url: site.keys)))["keys"].array
    guard let k = keys.first(where: { $0["kid"].string == head["kid"].string && $0["kty"].string == "RSA" }), let n = k["n"].string.flatMap(Self.from64), let e = k["e"].string.flatMap(Self.from64), let key = Self.rsa(n, e),
      SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data((p[0] + "." + p[1]).utf8) as CFData, sign as CFData, nil) else { throw ChatError.badReply }
    let audience = body["aud"].string.map { [$0] } ?? body["aud"].array.compactMap(\.string), t = Date().timeIntervalSince1970
    guard body["iss"].string == site.issuer, audience.contains(client), (body["exp"].double ?? 0) > t - 60, body["nonce"].string == nonce else { throw ChatError.badReply }
    return body
  }
  /// 서버 쪽 허락까지 거둔다. 거두었는지 확인하지 못했으면 false
  @discardableResult public func signOut() async -> Bool {
    var done = true
    if let refresh = login.refresh, let client = login.client {
      do { _ = try await send(post(site.revoke, [("token", refresh), ("token_type_hint", "refresh_token"), ("client_id", client)])) } catch { done = false }
    }
    forget(); return done
  }
  private func forget() { var l = ChatLogin(host: login.host); l.client = login.client; l.email = login.email; keep(l) }

  // MARK: 표

  private func post(_ u: URL, _ q: [(String, String)]) -> URLRequest { var r = URLRequest(url: u); r.httpMethod = "POST"; r.httpBody = Data(Self.form(q).utf8); r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type"); return r }
  private func token(_ q: [(String, String)]) async throws -> JSON { try JSON(data: try await send(post(site.token, q))) }
  /// 갱신 표는 쓸 때마다 바뀐다. 요청이 겹쳐도 한 번만 갱신한다.
  private func access(fresh: Bool = false) async throws -> String {
    guard login.isOn else { throw ChatError.signedOut }
    if !fresh, let a = login.access, login.expires - Date().timeIntervalSince1970 > 120 { return a }
    if refreshing == nil { refreshing = Task { defer { refreshing = nil }; try await renew() } }
    try await refreshing!.value
    guard let a = login.access else { throw ChatError.signedOut }; return a
  }
  private func renew() async throws {
    guard let refresh = login.refresh, let client = login.client else { throw ChatError.signedOut }
    do {
      let r = try await token([("grant_type", "refresh_token"), ("client_id", client), ("refresh_token", refresh), ("resource", Self.resource)])
      guard let a = r["access_token"].string else { throw ChatError.badReply }
      var l = login; l.access = a; l.refresh = r["refresh_token"].string ?? refresh; l.expires = Date().timeIntervalSince1970 + (r["expires_in"].double ?? 3600); if let s = r["scope"].string { l.scopes = s.split(separator: " ").map(String.init) }; if let i = r["id_token"].string { l.id = i }
      keep(l)
    } catch ChatError.signedOut { forget(); throw ChatError.signedOut }
  }

  // MARK: 요청

  /// 이 계정에서 고를 수 있는 모델. 서버가 준 차례를 지킨다.
  public func models() async throws -> [ChatModel] {
    let d = try await authorized { var r = URLRequest(url: self.site.api.appending(path: "models")); r.setValue("Bearer \($0)", forHTTPHeaderField: "Authorization"); return try await self.send(r) }
    return try JSON(data: d)["models"].array.filter { $0["visibility"].string == "list" }.compactMap { m in m["slug"].string.map { ChatModel(id: $0, name: m["display_name"].string ?? $0) } }
  }
  private func authorized<T: Sendable>(_ work: (String) async throws -> T) async throws -> T {
    guard login.isOn else { throw ChatError.signedOut }; guard login.hasPlan else { throw ChatError.noPlan }
    do { return try await work(try await access()) } catch ChatError.signedOut { return try await work(try await access(fresh: true)) }
  }
  /// 답을 받는 대로 조금씩 넘긴다. 끝났다는 신호까지 와야 성공이다.
  public nonisolated func reply(model: String, instructions: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { out in
      let t = Task { do { try await self.talk(model, instructions, messages) { out.yield($0) }; out.finish() } catch { out.finish(throwing: error) } }
      out.onTermination = { _ in t.cancel() }
    }
  }
  private func talk(_ model: String, _ instructions: String, _ messages: [ChatMessage], _ give: @Sendable (String) -> Void) async throws {
    let body: JSON = ["model": .string(model), "instructions": .string(instructions), "input": .array(messages.map { ["role": .string($0.who.rawValue), "content": .string($0.text)] }), "store": false, "stream": true]
    let bytes = try await authorized { token -> URLSession.AsyncBytes in
      var r = URLRequest(url: self.site.api.appending(path: "responses")); r.httpMethod = "POST"; r.httpBody = body.data; r.timeoutInterval = 300
      r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
      let (b, reply): (URLSession.AsyncBytes, URLResponse); do { (b, reply) = try await self.http.bytes(for: r) } catch let e as URLError { throw Self.tidy(e) }; let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
      if status == 200 { return b }
      var d = Data(); for try await x in b { d.append(x); if d.count > 65536 { break } }; throw Self.failure(status, d)
    }
    do {
      for try await line in bytes.lines where line.hasPrefix("data:") {
        guard let e = try? JSON(text: line.dropFirst(5).trimmingCharacters(in: .whitespaces)) else { continue }
        switch e["type"].string {
        case "response.output_text.delta": if let s = e["delta"].string { give(s) }
        case "response.completed": return
        case "response.failed", "error": let x = e["response"]["error"]; throw Self.failure(code: x["code"].string ?? e["code"].string ?? "", message: x["message"].string ?? e["message"].string ?? "", param: x["param"].string ?? "", status: 0)
        case "response.incomplete": throw ChatError.other("답이 중간에 끊겼습니다. 다시 해 보세요.")
        default: break
        }
      }
    } catch let e as URLError { throw Self.tidy(e) }
    try Task.checkCancellation(); throw ChatError.other("답이 끝까지 오지 않았습니다. 다시 해 보세요.")
  }
  private static func tidy(_ e: URLError) -> Error { e.code == .cancelled ? CancellationError() : ChatError.offline }
  private func send(_ r: URLRequest) async throws -> Data {
    let (d, reply): (Data, URLResponse); do { (d, reply) = try await http.data(for: r) } catch let e as URLError { throw Self.tidy(e) }
    let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
    if (200..<300).contains(status) { return d }; throw Self.failure(status, d)
  }
  private static func failure(_ status: Int, _ d: Data) -> ChatError {
    let j = (try? JSON(data: d)) ?? .null, e = j["error"]
    return failure(code: e["code"].string ?? e.string ?? j["code"].string ?? "", message: e["message"].string ?? j["error_description"].string ?? j["detail"].string ?? "", param: e["param"].string ?? "", status: status)
  }
  static func failure(code: String, message: String, param: String, status: Int) -> ChatError {
    switch code {
    case "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused", "subscription_sharing_invalid_user": return .signedOut
    case "subscription_sharing_usage_limit_exceeded": return .limit
    case "subscription_sharing_user_not_eligible": return .notEligible
    case "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context": return .noPlan
    case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable": return .busy
    case "subscription_sharing_unsupported_capability", "subscription_sharing_route_not_supported": return .unsupported(param.isEmpty ? code : param)
    default: break
    }
    switch status { case 401: return .signedOut; case 429: return .limit; case 500...: return .busy; default: return .other(message.isEmpty ? (code.isEmpty ? "오류 \(status)" : code) : String(message.prefix(200))) }
  }

  // MARK: 글자 다루기

  /// 추측할 수 없는 값. UInt8.random은 시스템의 보안 난수를 쓴다.
  static func random(_ n: Int) -> String { url64(Data((0..<n).map { _ in UInt8.random(in: .min ... .max) })) }
  static func url64(_ d: Data) -> String { d.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "") }
  static func from64(_ s: String) -> Data? { let t = s.replacing("-", with: "+").replacing("_", with: "/"); return Data(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4)) }
  static func form(_ q: [(String, String)]) -> String { let ok = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"); return q.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: ok)!)" }.joined(separator: "&") }
  /// n과 e로 적힌 공개 열쇠를 시스템이 읽는 모양(PKCS#1)으로 바꾼다
  static func rsa(_ n: Data, _ e: Data) -> SecKey? {
    func size(_ k: Int) -> [UInt8] { if k < 128 { return [UInt8(k)] }; var b: [UInt8] = [], k = k; while k > 0 { b.insert(UInt8(k & 255), at: 0); k >>= 8 }; return [0x80 | UInt8(b.count)] + b }
    func number(_ d: Data) -> [UInt8] { var b = Array(d.drop { $0 == 0 }); if b.first ?? 0 > 127 { b.insert(0, at: 0) }; return [2] + size(b.count) + b }
    let inside = number(n) + number(e); return SecKeyCreateWithData(Data([0x30] + size(inside.count) + inside) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
  }
}

/// 로그인을 마친 브라우저가 돌아올 자리. 이 Mac 안에서만 열리고 한 번 받으면 닫는다.
public final class Doorbell: @unchecked Sendable {
  private let listener: NWListener, line = DispatchQueue(label: "doorbell"); private var waiting: CheckedContinuation<URL, Error>?, early: Result<URL, Error>?
  public let port: UInt16

  /// 1455가 쓰이고 있으면 다른 자리를 연다
  public static func open() async throws -> Doorbell { for p in [1455, 0] as [UInt16] { if let d = try? await Doorbell(p) { return d } }; throw ChatError.port }
  private init(_ want: UInt16) async throws {
    let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: want) ?? .any); p.allowLocalEndpointReuse = true
    let l = try NWListener(using: p); listener = l; let q = line, pending = Pending()
    port = try await withCheckedThrowingContinuation { c in
      l.stateUpdateHandler = { s in switch s { case .ready: pending.once { c.resume(returning: l.port?.rawValue ?? 0) }; case .failed(let e): pending.once { c.resume(throwing: e) }; case .cancelled: pending.once { c.resume(throwing: ChatError.port) }; default: break } }
      l.newConnectionHandler = { x in pending.take(x) }; l.start(queue: q)
    }
    pending.give { [weak self] x in self?.answer(x) }
  }
  /// 브라우저가 돌아올 때까지 기다린다. 5분이 지나면 그만둔다.
  public func ring() async throws -> URL {
    let late = Task { try await Task.sleep(for: .seconds(300)); self.done(.failure(ChatError.denied)) }; defer { late.cancel(); listener.cancel() }
    return try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { c in line.async { if let e = self.early { c.resume(with: e) } else { self.waiting = c } } } } onCancel: { self.done(.failure(CancellationError())) }
  }
  private func done(_ r: Result<URL, Error>) { line.async { if let w = self.waiting { self.waiting = nil; w.resume(with: r) } else if self.early == nil { self.early = r } } }
  private func answer(_ x: NWConnection) {
    x.start(queue: line)
    x.receive(minimumIncompleteLength: 1, maximumLength: 16384) { d, _, _, _ in
      let first = String(decoding: d ?? Data(), as: UTF8.self).split(separator: "\r\n", maxSplits: 1).first?.split(separator: " ") ?? [], ok = first.count > 1 && first[0] == "GET" && first[1].hasPrefix("/auth/callback?"), url = ok ? URL(string: "http://127.0.0.1:\(self.port)\(first[1])") : nil
      let page = url == nil ? "" : "<!doctype html><html lang=\"ko\"><meta charset=\"utf-8\"><title>Paper Notes</title><body style=\"font:17px -apple-system,sans-serif;display:grid;place-items:center;height:90vh;color-scheme:light dark\"><p>Paper Notes로 돌아가세요. 이 창은 닫아도 됩니다.</p>"
      let head = "HTTP/1.1 \(url == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
      x.send(content: Data((head + page).utf8), completion: .contentProcessed { _ in x.cancel(); if let url { self.done(.success(url)) } })
    }
  }
  /// 준비되기 전에 온 연결을 잠깐 들고 있는다
  private final class Pending: @unchecked Sendable {
    private let lock = NSLock(); private var fired = false, held: [NWConnection] = [], to: ((NWConnection) -> Void)?
    func once(_ f: () -> Void) { lock.lock(); let go = !fired; fired = true; lock.unlock(); if go { f() } }
    func take(_ x: NWConnection) { lock.lock(); let t = to; if t == nil { held.append(x) }; lock.unlock(); t?(x) }
    func give(_ f: @escaping (NWConnection) -> Void) { lock.lock(); to = f; let h = held; held = []; lock.unlock(); h.forEach(f) }
  }
}
