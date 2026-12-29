import Foundation
import Testing
@testable import PaperKit

/// 가짜 Claude Code(tests/server/claude.mjs)로 시험한다. node가 없으면 불러 보는 시험은 건너뛴다.
private let fake = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../tests/server/claude.mjs").standardizedFileURL
private let hasNode = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].contains { FileManager.default.isExecutableFile(atPath: $0) }
private struct Stage {
  let dir = FileManager.default.temporaryDirectory.appending(path: "claude-" + UUID().uuidString), claude: ClaudeCode
  init(_ mode: String = "ok", script: String = "답 [[1]]\n둘째 줄", auth: String = "claude.ai") throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); let bin = dir.appending(path: "claude"); try FileManager.default.copyItem(at: fake, to: bin); claude = ClaudeCode(binary: bin); try set(mode, script, auth)
  }
  func set(_ mode: String, _ script: String, _ auth: String = "claude.ai") throws { try JSONSerialization.data(withJSONObject: ["mode": mode, "script": script, "auth": auth]).write(to: dir.appending(path: "mode.json")) }
  func asks() throws -> [JSON] { try String(contentsOf: dir.appending(path: "asks.jsonl"), encoding: .utf8).split(separator: "\n").map { try JSON(data: Data($0.utf8)) } }
  func ask(_ m: [ChatMessage] = [.init(.user, "논문")]) async -> (text: String, model: String, error: ChatError?) {
    var text = "", model = ""; do { for try await s in claude.reply(model: "sonnet", instructions: "규칙", messages: m) { switch s { case .more(let t): text += t; case .whole(let t): text = t; case .model(let n): model = n } }; return (text, model, nil) } catch { return (text, model, error as? ChatError ?? .other("\(error)")) }
  }
  func clean() { try? FileManager.default.removeItem(at: dir) }
}

@Suite struct ClaudeTests {
  @Test func readsTheLinesClaudeCodeWrites() {
    func r(_ s: String) -> ClaudeCode.Line? { ClaudeCode.read(Data(s.utf8)) }
    #expect(r(#"{"type":"system","subtype":"init","tools":[],"model":"claude-sonnet-5-6"}"#) == .said(.model("Claude Sonnet 5.6")))
    #expect(r(#"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"안녕"}}}"#) == .said(.more("안녕")))
    #expect(r(#"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"음"}}}"#) == nil)
    // 2.1.358이 로그인 없이 실제로 낸 줄
    #expect(r(#"{"type":"assistant","message":{"model":"<synthetic>","content":[{"type":"text","text":"Not logged in · Please run /login"}]},"error":"authentication_failed","api_error":"no_credential"}"#) == .trouble(.claudeSignedOut))
    #expect(r(#"{"type":"result","subtype":"success","is_error":true,"result":"Not logged in · Please run /login"}"#) == .failed("Not logged in · Please run /login"))
    #expect(r(#"{"type":"result","subtype":"success","is_error":false,"result":"끝"}"#) == .end("끝")); #expect(r("글자") == nil && r(#"{"type":"system","subtype":"status"}"#) == nil)
    #expect(ClaudeCode.sort("rate_limit", "You've hit your weekly limit · resets Mon") == .claudeLimit("You've hit your weekly limit · resets Mon")); #expect(ClaudeCode.sort("rate_limit", "Request rejected (429)") == .claudeBusy)
    #expect(["claude-opus-5-6", "claude-haiku-4-5-20251001", "claude-opus-5", "claude-opus-5-6[1m]", "다른 것"].map(ClaudeCode.name) == ["Claude Opus 5.6", "Claude Haiku 4.5", "Claude Opus 5", "Claude Opus 5.6", "다른 것"])
  }
  @Test func passesNoKeysAndTurnsEverythingOff() {
    let e = ClaudeCode.surroundings(URL(filePath: "/x/bin/claude"), ["HOME": "/h", "ANTHROPIC_API_KEY": "k", "ANTHROPIC_AUTH_TOKEN": "t", "CLAUDE_CODE_OAUTH_TOKEN": "o", "CLAUDECODE": "1", "PATH": "/evil"])
    #expect(Set(e.keys) == ["HOME", "PATH"] && e["PATH"]!.hasPrefix("/x/bin:"))
    let a = ClaudeCode.arguments("", "규칙"); #expect(!a.contains("--model") && a[a.firstIndex(of: "--tools")! + 1] == "" && a[a.firstIndex(of: "--setting-sources")! + 1] == "" && a.contains("--no-session-persistence") && !a.contains("--bare"))
  }
  @Test func packsTheConversationIntoOnePrompt() {
    #expect(ClaudeCode.prompt([.init(.user, "논문")]) == "논문")
    let p = ClaudeCode.prompt([.init(.user, "논문"), .init(.user, "q1"), .init(.assistant, "a1"), .init(.user, "q2")])
    #expect(p.hasPrefix("<논문>\n논문\n</논문>") && p.contains("<지난 대화>\n독자: q1\n\n너: a1\n</지난 대화>") && p.contains("<이번 물음>\nq2\n</이번 물음>")); #expect(!ClaudeCode.prompt([.init(.user, "논문"), .init(.user, "q")]).contains("지난 대화"))
  }
  @Test func saysWhenItIsNotInstalled() async {
    let c = ClaudeCode(binary: URL(filePath: "/없는/claude")); #expect(await c.state() == .missing)
    do { for try await _ in c.reply(model: "", instructions: "", messages: [.init(.user, "x")]) {}; Issue.record("실패해야 한다") } catch { #expect(error as? ChatError == .noClaude) }
  }
  @Test(.enabled(if: hasNode)) func answersAndReportsTheModel() async throws {
    let s = try Stage(); defer { s.clean() }; #expect(await s.claude.state() == .ready("claude.ai"))
    let long = String(repeating: "가나다라 ", count: 60_000), r = await s.ask([.init(.user, long)]); #expect(r.text == "답 [[1]]\n둘째 줄" && r.model == "Claude Sonnet 5.6" && r.error == nil)
    let a = try s.asks()[0]; #expect(a["input"].string == long && a["env"].array.allSatisfy { !($0.string ?? "").contains("ANTHROPIC") }); #expect(a["cwd"].string?.hasSuffix("PaperNotesClaude") == true)
  }
  @Test(.enabled(if: hasNode), arguments: [("signedout", ChatError.claudeSignedOut), ("limit", .claudeLimit("You've hit your session limit · resets 3:45pm")), ("busy", .claudeBusy), ("cut", .badReply), ("broken", .other("error: unknown option '--tools'"))])
  func tellsWhatWentWrong(_ mode: String, _ want: ChatError) async throws { let s = try Stage(mode, script: String(repeating: "긴 답 ", count: 40)); defer { s.clean() }; #expect(await s.ask().error == want) }
  @Test(.enabled(if: hasNode)) func knowsTheLoginState() async throws { let s = try Stage("signedout"); defer { s.clean() }; #expect(await s.claude.state() == .signedOut); try s.set("ok", "x", "api_key"); let now = await s.claude.state(); #expect(now == .ready("api_key") && !now.usesPlan) }
  @Test(.enabled(if: hasNode)) func stoppingEndsTheProcess() async throws {
    let s = try Stage("slow", script: String(repeating: "긴 답 ", count: 400)); defer { s.clean() }
    let t = Task { await s.ask() }; var pid: Int32 = 0; for _ in 0..<60 where pid == 0 { try await Task.sleep(for: .milliseconds(50)); pid = Int32((try? s.asks().first?["pid"].int) ?? 0) }
    #expect(pid > 0 && kill(pid, 0) == 0); t.cancel(); _ = await t.value; var gone = false; for _ in 0..<60 where !gone { try await Task.sleep(for: .milliseconds(50)); gone = kill(pid, 0) != 0 }; #expect(gone)
  }
  @Test(.enabled(if: hasNode)) func twoAtOnceDoNotWaitForEachOther() async throws {
    let slow = try Stage("slow", script: String(repeating: "긴 답 ", count: 150)), fast = try Stage(); defer { slow.clean(); fast.clean() }
    let long = Task { await slow.ask() }; try await Task.sleep(for: .milliseconds(300)); let t = ContinuousClock.now; #expect(await fast.ask().error == nil); #expect(ContinuousClock.now - t < .seconds(2)); long.cancel(); _ = await long.value
  }
}
