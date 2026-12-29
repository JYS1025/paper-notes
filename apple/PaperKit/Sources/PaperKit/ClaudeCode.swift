import Foundation
import Synchronization

/// 사용자가 직접 설치하고 로그인한 Claude Code를 불러 글을 주고받는다.
/// 앱은 Claude 로그인을 받지 않고, 로그인 정보를 읽지도 저장하지도 않는다.
/// 규격: https://code.claude.com/docs/en/headless, 조건: https://code.claude.com/docs/en/legal-and-compliance
public struct ClaudeCode: Sendable {
  public enum State: Sendable, Equatable {
    case missing, signedOut
    /// 로그인 방식. claude.ai면 요금제를 쓰고, 다른 값이면 API 요금이 나올 수 있다.
    case ready(String)
    public var isReady: Bool { if case .ready = self { true } else { false } }
    public var usesPlan: Bool { self == .ready("claude.ai") }
  }
  /// 답을 받는 동안 오는 것
  public enum Said: Sendable, Equatable { case model(String), more(String), /** 다 받은 글 */ whole(String) }

  let places: [URL]
  /// 파일을 주면 그것만 쓴다. 시험할 때 쓴다.
  public init(binary: URL? = nil, home: URL = .homeDirectory) { places = binary.map { [$0] } ?? Self.usual(home) }

  /// Finder에서 켠 앱은 터미널의 PATH를 모르므로 공식 설치 방법이 두는 자리를 차례로 본다
  static func usual(_ home: URL) -> [URL] {
    let nvm = home.appending(path: ".nvm/versions/node"), nodes = ((try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
    return [".local/bin/claude", ".claude/local/claude"].map { home.appending(path: $0) } + ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"].map { URL(filePath: $0) } + [".npm-global/bin/claude", ".bun/bin/claude", ".volta/bin/claude"].map { home.appending(path: $0) } + nodes.map { nvm.appending(path: "\($0)/bin/claude") }
  }
  var binary: URL? { places.first { FileManager.default.isExecutableFile(atPath: $0.path) } }

  /// 넘겨주는 환경. API 키가 있으면 요금제 대신 그 키로 요금이 나오므로 꼭 필요한 것만 골라 넘긴다.
  static func surroundings(_ bin: URL, _ from: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
    var out = from.filter { ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "CLAUDE_CONFIG_DIR", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "NODE_EXTRA_CA_CERTS"].contains($0.key) }
    out["PATH"] = [bin.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":"); return out
  }
  /// 도구, 설정, 확장, 기록을 모두 끄고 글만 주고받는다
  static func arguments(_ model: String, _ instructions: String) -> [String] {
    ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--system-prompt", instructions, "--tools", "", "--strict-mcp-config", "--disallowedTools", "mcp__*", "--setting-sources", "", "--no-session-persistence", "--disable-slash-commands", "--max-turns", "1"] + (model.isEmpty ? [] : ["--model", model])
  }
  /// 한 번에 글 하나만 보낼 수 있어 지난 말도 함께 묶는다
  static func prompt(_ m: [ChatMessage]) -> String {
    guard let first = m.first, m.count > 1, let last = m.last else { return m.first?.text ?? "" }
    let past = m.dropFirst().dropLast().map { ($0.who == .user ? "독자: " : "너: ") + $0.text }.joined(separator: "\n\n")
    return "<논문>\n\(first.text)\n</논문>\n\n" + (past.isEmpty ? "" : "<지난 대화>\n\(past)\n</지난 대화>\n\n") + "<이번 물음>\n\(last.text)\n</이번 물음>\n\n이번 물음에 답한다."
  }

  /// 설치와 로그인을 확인한다. 사용량은 쓰지 않는다.
  public func state() async -> State {
    guard let bin = binary, let run = try? Run(bin, ["auth", "status"], input: nil) else { return .missing }
    let late = Task { try? await Task.sleep(for: .seconds(15)); if !Task.isCancelled { run.stop() } }; defer { late.cancel() }
    var out = Data(); for await l in run.lines { out.append(l); out.append(10) }
    guard let j = try? JSON(data: out), j["loggedIn"].bool == true else { return .signedOut }
    return .ready(j["authMethod"].string ?? "")
  }

  public func reply(model: String, instructions: String, messages: [ChatMessage]) -> AsyncThrowingStream<Said, Error> {
    AsyncThrowingStream { out in
      let job = Task.detached { do { try await talk(model, instructions, messages) { out.yield($0) }; out.finish() } catch { out.finish(throwing: error) } }
      out.onTermination = { _ in job.cancel() }
    }
  }
  private func talk(_ model: String, _ instructions: String, _ messages: [ChatMessage], _ say: @Sendable (Said) -> Void) async throws {
    guard let bin = binary else { throw ChatError.noClaude }
    let run: Run; do { run = try Run(bin, Self.arguments(model, instructions), input: Data(Self.prompt(messages).utf8)) } catch { throw ChatError.other(error.localizedDescription) }
    defer { run.stop() }
    try await withTaskCancellationHandler {
      var trouble: ChatError?
      for await line in run.lines {
        switch Self.read(line) {
        case .said(let s): say(s)
        case .trouble(let e): trouble = e
        case .end(let text): try Task.checkCancellation(); if !text.isEmpty { say(.whole(text)) }; return
        case .failed(let text): try Task.checkCancellation(); throw trouble ?? Self.sort(nil, text)
        case nil: break
        }
      }
      try Task.checkCancellation(); let words = await run.complaint()
      throw trouble ?? (words.isEmpty ? .badReply : Self.sort(nil, words))
    } onCancel: { run.stop() }
  }

  // MARK: 받은 줄 읽기

  enum Line: Equatable { case said(Said), trouble(ChatError), end(String), failed(String) }
  static func read(_ line: Data) -> Line? {
    guard let j = try? JSON(data: line) else { return nil }
    switch j["type"].string {
    case "system": return j["subtype"].string == "init" ? j["model"].string.map { Line.said(.model(name($0))) } : nil
    case "stream_event": let d = j["event"]["delta"]; return d["type"].string == "text_delta" ? d["text"].string.map { Line.said(.more($0)) } : nil
    // 로그인이 풀렸거나 한도에 닿으면 답 대신 까닭이 온다
    case "assistant": return j["error"].string.map { Line.trouble(sort($0, j["message"]["content"].array.compactMap { $0["text"].string }.joined(separator: " "))) }
    // 실패해도 subtype은 success일 수 있어 is_error를 본다
    case "result": let text = j["result"].string ?? ""; return j["is_error"].bool == true || j["subtype"].string != "success" ? .failed(text) : .end(text)
    default: return nil
    }
  }
  static func sort(_ kind: String?, _ text: String) -> ChatError {
    let t = text.lowercased(), said = String(text.trimmed.prefix(300))
    if kind == "authentication_failed" || t.contains("/login") || t.contains("not logged in") { return .claudeSignedOut }
    if t.contains("hit your") || t.contains("usage limit") || t.contains("limit reached") { return .claudeLimit(said) }
    if ["rate_limit", "overloaded", "server_error"].contains(kind) || t.contains("overloaded") || t.contains("temporarily limiting") { return .claudeBusy }
    return .other(said)
  }
  /// claude-sonnet-5-6 → Claude Sonnet 5.6
  static func name(_ id: String) -> String {
    let p = id.split(separator: "[")[0].split(separator: "-"); guard p.count > 2, p[0] == "claude" else { return id }
    let n = p.dropFirst(2).prefix { $0.count < 3 && $0.allSatisfy(\.isNumber) }; return "Claude " + p[1].capitalized + (n.isEmpty ? "" : " " + n.joined(separator: "."))
  }
  /// 앱을 끝낼 때 돌던 것을 함께 끝낸다
  public static func stopAll() { Run.all.withLock { $0.values.forEach { $0.terminate() } } }
}

/// 돌고 있는 명령 하나
private final class Run: @unchecked Sendable {
  static let all = Mutex<[ObjectIdentifier: Process]>([:])
  let lines: AsyncStream<Data>
  private let process = Process(), gone = Mutex(false), errors = Mutex(Data()), told = DispatchGroup()
  init(_ bin: URL, _ arguments: [String], input: Data?) throws {
    // 이 폴더의 설정이나 안내 글을 읽지 않게 빈 폴더에서 돌린다
    let room = FileManager.default.temporaryDirectory.appending(path: "PaperNotesClaude"); try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
    let into = Pipe(), out = Pipe(), err = Pipe(), (stream, feed) = AsyncStream<Data>.makeStream(); lines = stream
    process.executableURL = bin; process.arguments = arguments; process.environment = ClaudeCode.surroundings(bin); process.currentDirectoryURL = room
    process.standardInput = input == nil ? FileHandle.nullDevice : into; process.standardOutput = out; process.standardError = err
    // 상대가 먼저 끝나도 앱이 꺼지지 않게 한다
    _ = fcntl(into.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    let id = ObjectIdentifier(process); process.terminationHandler = { _ in Run.all.withLock { _ = $0.removeValue(forKey: id) } }
    Run.all.withLock { $0[id] = process }
    do { try process.run() } catch { Run.all.withLock { _ = $0.removeValue(forKey: id) }; feed.finish(); throw error }
    let pour = into.fileHandleForWriting, from = out.fileHandleForReading, moan = err.fileHandleForReading
    if let input { Thread.detachNewThread { try? pour.write(contentsOf: input); try? pour.close() } }
    Thread.detachNewThread {
      var rest = Data()
      while let d = Self.next(from) { rest.append(d); while let i = rest.firstIndex(of: 10) { feed.yield(Data(rest[rest.startIndex..<i])); rest.removeSubrange(rest.startIndex...i) } }
      if !rest.isEmpty { feed.yield(rest) }; feed.finish()
    }
    told.enter(); Thread.detachNewThread { [self] in while let d = Self.next(moan) { errors.withLock { if $0.count < 20_000 { $0.append(d) } } }; told.leave() }
  }
  private static func next(_ h: FileHandle) -> Data? {
    var b = [UInt8](repeating: 0, count: 65536)
    while true { let n = read(h.fileDescriptor, &b, b.count); if n > 0 { return Data(b[0..<n]) }; if n < 0 && errno == EINTR { continue }; return nil }
  }
  func complaint() async -> String { await withCheckedContinuation { c in told.notify(queue: .global()) { c.resume() } }; return errors.withLock { String(decoding: $0, as: UTF8.self) } }
  func stop() {
    guard process.isRunning, gone.withLock({ let was = $0; $0 = true; return !was }) else { return }
    process.terminate(); DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [process] in if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
  }
}
