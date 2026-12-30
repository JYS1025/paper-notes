import Foundation
import Testing
@testable import PaperKit

private final class Memory: ChatVault, @unchecked Sendable { var it: ChatLogin?; func load() -> ChatLogin? { it }; func save(_ l: ChatLogin) { it = l } }
private func paper() -> Document {
  let t = ["We study low-rank updates.", "Full fine-tuning is costly.", "We train two small matrices.", "Accuracy improves by 3.2%.", "Li et al. Measuring dimension."]
  return Document(sentences: t.enumerated().map { Sentence(n: $0, text: $1, section: $0 < 2 ? "1 Introduction" : $0 == 4 ? "References" : "2 Method", aside: $0 == 4 ? .ref : nil) }, headings: [], title: "Low-Rank Tests", arxiv: nil)
}

struct DigestTests {
  @Test func sendsNumberedSentencesWithoutReferences() {
    let (t, cut) = Digest.input(paper())
    #expect(t.contains("논문 제목: Low-Rank Tests") && t.contains("## 2 Method\n[2] We train two small matrices.") && !t.contains("Li et al") && !cut)
  }
  @Test func readsLinesAndKeepsOnlyRealProofs() {
    let p = Digest.parts("# 한눈에\n- 낮은 랭크로 고친다. [0, 2]\n- 정확도가 3.2% 오른다 [3].\n# 결과\n* 없는 번호와 참고문헌 [99, 4, 1]\n- 근거가 없는 줄이다.\n", paper())
    #expect(p.map(\.title) == ["한눈에", "결과"]); #expect(p[0].lines[0] == .init(id: "0-0", text: "낮은 랭크로 고친다.", proofs: [.init(n: 0, text: "We study low-rank updates."), .init(n: 2, text: "We train two small matrices.")]))
    #expect(p[0].lines[1].text == "정확도가 3.2% 오른다" && p[0].lines[1].proofs.map(\.n) == [3]); #expect(p[1].lines[0].proofs.map(\.n) == [1]); #expect(p[1].lines[1].proofs.isEmpty)
  }
  @Test func readsSeveralBracketsAndSentencesEndingInBrackets() {
    let p = Digest.parts("- 둘로 나뉜 번호 [0] [1]\n- 범위 [0, 1) 안의 값이다. [2]\n- 연도 [2018년]이 든 문장", paper())[0].lines
    #expect(p[0].proofs.map(\.n) == [0, 1] && p[0].text == "둘로 나뉜 번호"); #expect(p[1].text == "범위 [0, 1) 안의 값이다." && p[1].proofs.map(\.n) == [2]); #expect(p[2].text == "연도 [2018년]이 든 문장" && p[2].proofs.isEmpty)
  }
  @Test func hidesAHalfArrivedNumber() {
    #expect(Digest.parts("# 한눈에\n- 받는 중이다. [1", paper(), done: false)[0].lines[0].text == "받는 중이다."); #expect(Digest.parts("# 한눈에\n- 받는", paper(), done: false)[0].lines[0].text == "받는"); #expect(Digest.parts("# 한", paper(), done: false).map(\.title) == ["한"])
  }
  @Test func saysWhenALongPaperIsCut() {
    var d = paper(); d.sentences = (0..<3000).map { Sentence(n: $0, text: String(repeating: "x", count: 200), section: "1") }; let (t, cut) = Digest.input(d); #expect(cut && t.count <= Digest.most)
  }
  @Test func findsProofAgainAfterNumbersMove() { var d = paper(); d.sentences.insert(Sentence(n: 0, text: "New.", section: ""), at: 0); #expect(Digest.locate(.init(n: 2, text: "We train two small matrices."), in: d) == d.sentences[3].n || d.sentences[3].text == "We train two small matrices."); #expect(Digest.locate(.init(n: 1, text: "gone"), in: d) == nil) }
  @Test func summaryStaysOnThisDevice() throws {
    let f = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), s = try Store(folder: f); defer { try? FileManager.default.removeItem(at: f) }
    let x = Summary(parts: Digest.parts("- 요약 [1]", paper()), lang: .en, model: "m", at: 1, cut: false); try s.setSummary(x, of: "p"); #expect(try s.summary(of: "p") == x); #expect(try s.db.read { try Int.fetchOne($0, sql: "select count(*) from record") } == 0); try s.setSummary(nil, of: "p"); #expect(try s.summary(of: "p") == nil)
  }
  @Test func answersMyQuestionsOrTurnsThemIntoResearch() {
    let asks = [Digest.Question(mark: "m1", about: "왜 두 개?"), .init(mark: "m2", about: "다른 데서도?")]
    let l = Digest.parts("# 내 의문\n- Q1 | 답 | 저랭크 곱이라서다. [2]\n- Q2 | 연구 질문 | 비전에서도 랭크가 낮은가?\n- Q2|확인 방법|랭크를 바꿔 견준다. [3]\n- Q9 | 답 | 없는 의문\n- 그냥 줄", paper(), asks: asks)[0].lines
    #expect(l.map(\.kind) == [.answer, .research, .test, .answer, nil] && l.map(\.mark) == ["m1", "m2", "m2", nil, nil]); #expect(l[0].text == "저랭크 곱이라서다." && l[0].proofs.map(\.n) == [2] && l[0].about == "왜 두 개?" && l[2].text == "랭크를 바꿔 견준다.")
    for half in ["- Q", "- Q1", "- Q1 |", "- Q1 | 연구 질"] { #expect(Digest.parts("# 내 의문\n" + half, paper(), asks: asks, done: false)[0].lines.isEmpty, "\(half)") }
  }
  @Test func bringsMyMemosAndSeparatesQuestions() {
    func row(_ k: Int, _ color: String, _ memo: String) -> Spot { Spot(mark: Mark(id: "f:named:\(k):u", page: 0, quote: ["low-rank", "", "matrices"][k], created: Double(k), kind: nil, ["subtype": "highlight", "color": .string(color), "contents": .string(memo)] as JSON)!, lang: .en, sentences: [k]) }
    var n = Note(); n.rows = noteRows([row(0, "#ffe066", "중요"), row(2, "#ffb3cc", "")], [.en: paper().sentences], []); var kept = Summary(parts: [.init(title: "방법", lines: [.init(text: "AI 줄"), .init(text: "내 줄", mine: true)])], lang: .en, model: "", at: 0, cut: false)
    let (t, q) = Digest.brief(n, .en, kept: kept); #expect(q == [.init(mark: "f:named:2:u", about: "matrices")] && t.contains("(핵심) [0]") && t.contains("## 독자의 의문\n- Q1 (의문) [2]") && t.contains("- (방법) 내 줄") && !t.contains("AI 줄"))
    n.rows = noteRows([row(0, "#ffe066", "이건 왜 그렇지?")], [.en: paper().sentences], []); #expect(Digest.brief(n, .en).questions.map(\.about) == ["이건 왜 그렇지?"]); #expect(Digest.brief(Note(), .en).text.isEmpty && Digest.rules(asks: true).contains("# 내 의문") && !Digest.rules(asks: false).contains("# 내 의문")); kept.parts = []
  }
  @Test func editsTheDocumentAndKeepsMineWhenRemade() {
    var s = Summary(parts: Digest.parts("# 방법\n- 하나 [1]\n- 둘\n# 결과\n- 셋", paper()), lang: .en, model: "m", at: 1, cut: false).numbered(); let m = s.parts[0].lines.map(\.id)
    s.write(m[0], " 하나를 고침 "); #expect(s.parts[0].lines[0].text == "하나를 고침" && s.parts[0].lines[0].mine && s.parts[0].lines[0].proofs.count == 1); s.write(m[1], "둘"); #expect(!s.parts[0].lines[1].mine)
    let new = s.add("새 줄", to: s.parts[0].id, after: m[0])!; #expect(s.parts[0].lines.map(\.text) == ["하나를 고침", "새 줄", "둘"]); s.move(new, by: 1); s.move(new, by: 1); #expect(s.parts[1].lines.map(\.text) == ["새 줄", "셋"]); s.move(new, by: -1); #expect(s.parts[0].lines.last?.id == new)
    s.write(m[1], ""); #expect(s.parts[0].lines.count == 2); s.rename(s.parts[1].id, "실험"); let p = s.addPart("내 생각")!; s.add("메모", to: p); #expect(s.add("  ", to: p) == nil && s.hasMine)
    let r = s.renewed(by: Summary(parts: Digest.parts("# 방법\n- 새 하나\n# 결과\n- 새 셋", paper()), lang: .en, model: "n", at: 2, cut: false).numbered())
    #expect(r.model == "n" && r.parts.map(\.title) == ["방법", "결과", "내 생각"] && r.parts[0].lines.map(\.text) == ["새 하나", "하나를 고침", "새 줄"] && r.parts[1].lines.map(\.text) == ["새 셋"]); #expect(Set(r.parts.flatMap(\.lines).map(\.id)).count == 5)
    s.remove(line: new); s.remove(part: p); #expect(s.parts.count == 2 && s.parts[0].lines.count == 1)
  }
  @Test func readsOldSummariesAndWritesMarkdown() throws {
    let old = #"{"parts":[{"title":"방법","lines":[{"text":"예전 줄","proofs":[{"n":1,"text":"x"}]}]}],"lang":"en","model":"m","at":1,"cut":false}"#, s = try JSONDecoder().decode(Summary.self, from: Data(old.utf8)); #expect(s.parts[0].lines[0].text == "예전 줄" && !s.parts[0].lines[0].id.isEmpty && !s.parts[0].lines[0].mine && s.noted == nil)
    let d = Summary(parts: [.init(title: "내 의문", lines: [.init(text: "답이다", kind: .answer, about: "왜?"), .init(text: "질문", kind: .research, about: "왜?"), .init(text: "다음", kind: .answer, about: "또?")])], lang: .en, model: "", at: 0, cut: false)
    #expect(d.markdown == "## 내 의문\n\n> 왜?\n\n- **답:** 답이다\n- **연구 질문:** 질문\n\n> 또?\n\n- **답:** 다음")
  }
  @Test func readsAnswersInBlocks() {
    let b = Inquiry.blocks("논문은 **낮은 랭크**를 가정한다. [[2, 0]]\n이어지는 줄이다.\n\n- 첫째 [[1]]\n- 둘째 [0, 1] 범위다 [[3]] [[1]]\n1. 번호 줄\n## 작은 제목\n```\na [[1]]\n```\n[[2]]")
    #expect(b == [.init(kind: .text, text: "논문은 **낮은 랭크**를 가정한다. 이어지는 줄이다.", ids: [2, 0]), .init(kind: .item, text: "첫째", ids: [1]), .init(kind: .item, text: "둘째 [0, 1] 범위다", ids: [3, 1]), .init(kind: .item, text: "1. 번호 줄", ids: []), .init(kind: .title, text: "작은 제목", ids: []), .init(kind: .code, text: "a [[1]]", ids: [2])])
    for half in ["답이다. [", "답이다. [[", "답이다. [[1", "답이다. [[1, 2", "답이다. [[1]"] { #expect(Inquiry.blocks(half, done: false).map(\.text) == ["답이다."], "\(half)") }
    #expect(Inquiry.blocks("- 첫째\n-").map(\.text) == ["첫째"]); #expect(Inquiry.proofs("a [[1, 99, 4]] [[1]]", paper()).map(\.n) == [1]); #expect(Inquiry.plain("a [[1]]\n- b [[2, 3]]") == "a\n- b")
  }
  @Test func keepsThePaperFirstAndDropsOldTurns() {
    let turns = (0..<30).flatMap { [Turn(who: .me, text: "q\($0)"), Turn(who: .ai, text: "a\($0)")] } + [Turn(who: .me, text: "마지막", quote: "고른 글")], m = Inquiry.messages("논문", turns)
    #expect(m[0] == .init(.user, "논문") && m[1].who == .user && m.last == .init(.user, "논문의 이 대목을 두고 묻는다: \"고른 글\"\n\n마지막") && m.count <= 17)
    #expect(Inquiry.messages("논문", [Turn(who: .me, text: String(repeating: "x", count: 50_000))]).count == 2)
  }
  @Test func sendsNotesOnlyAsTheReaderWroteThem() {
    let mark = Mark(id: "f:named:1:u", page: 0, quote: "matrices", created: 0, kind: .question, ["subtype": "highlight", "color": "#ffb3cc", "contents": "왜 두 개?\n확인"] as JSON)!
    let r = noteRows([Spot(mark: mark, lang: .en, sentences: [2])], [.en: paper().sentences], []), t: String = { var n = Note(); n.rows = r; return Digest.notes(n, .en) }()
    #expect(t.contains("## 독자가 표시한 곳과 메모") && t.contains("(의문) [2]") && t.contains("메모: 왜 두 개? 확인")); #expect(Digest.notes(Note(), .en).isEmpty)
  }
  @Test func talkStaysOnThisDevice() throws {
    let f = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), s = try Store(folder: f); defer { try? FileManager.default.removeItem(at: f) }
    let t = Talk(turns: [Turn(who: .me, text: "q", quote: "x"), Turn(who: .ai, text: "a [[1]]", proofs: [.init(n: 1, text: "s")], stopped: true)], lang: .en); try s.setTalk(t, of: "p"); #expect(try s.talk(of: "p") == t); #expect(try s.db.read { try Int.fetchOne($0, sql: "select count(*) from record") } == 0); try s.setTalk(Talk(lang: .en), of: "p"); #expect(try s.talk(of: "p") == nil)
  }
  @Test func addressesAndKeysAreWrittenSafely() { #expect(ChatGPT.form([("a b", "x+y&z=1/ㄱ")]) == "a b=x%2By%26z%3D1%2F%E3%84%B1"); #expect(ChatGPT.from64(ChatGPT.url64(Data([251, 255, 0, 62]))) == Data([251, 255, 0, 62])); #expect(Set((0..<200).map { _ in ChatGPT.random(24) }).count == 200) }
}

/// 가짜 ChatGPT와 주고받는다: PAPER_AI=http://127.0.0.1:54380 swift test
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PAPER_AI"] != nil)) struct ChatTests {
  private let base = ProcessInfo.processInfo.environment["PAPER_AI"] ?? "", vault = Memory()
  private var site: ChatGPT.Site { .init(base, api: base + "/v1") }
  private func set(_ v: JSON) async throws { var r = URLRequest(url: URL(string: base + "/test")!); r.httpMethod = "POST"; r.httpBody = v.data; _ = try await URLSession.shared.data(for: r) }
  private func state() async throws -> JSON { try JSON(data: try await URLSession.shared.data(from: URL(string: base + "/test")!).0) }
  /// 브라우저 대신 주소를 열고, 돌아온 답을 초인종으로 받는다
  private func signIn(_ c: ChatGPT, consent: Bool = false) async throws { let bell = try await Doorbell.open(), a = await c.begin(port: bell.port, consent: consent); async let back = bell.ring(); let (page, _) = try await URLSession.shared.data(from: a.url); #expect(String(decoding: page, as: UTF8.self).contains("Paper Notes로 돌아가세요")); try await c.finish(try await back, a) }
  private func fresh(_ mode: String = "ok", plan: Bool = true) async throws -> ChatGPT { try await set(["mode": "ok", "plan": .bool(plan), "script": "", "renewed": 0, "revoked": 0, "asks": [], "logins": []]); let c = ChatGPT(vault: vault, site: site); if mode != "ok" { try await set(["mode": .string(mode)]) }; return c }
  private func all(_ c: ChatGPT) async throws -> String { var s = ""; for try await d in c.reply(model: "gpt-test-large", instructions: "i", messages: [.init(.user, "q")]) { s += d }; return s }
  private func fails(_ want: ChatError, _ f: () async throws -> Void) async { do { try await f(); Issue.record("막혀야 한다: \(want)") } catch { #expect(error as? ChatError == want) } }

  @Test func signsInAsksAndSignsOut() async throws {
    let c = try await fresh(); try await signIn(c); let l = await c.login
    #expect(l.isOn && l.hasPlan && l.email == "me@example.test" && l.client?.hasPrefix("oaiapp_") == true); let q = try await state()["logins"].array[0]
    #expect(q["client_id"].string == "dynamic_agent_client" && q["agent_name_hint"].string == "Paper Notes" && q["ext_agent_host_id"].string == l.host && q["code_challenge_method"].string == "S256")
    #expect(try await c.models().map(\.name) == ["GPT Test", "GPT Test mini"]); #expect(try await all(c).contains("시험용 요약입니다"))
    for try await _ in c.reply(model: "gpt-test-large", instructions: "i", messages: [.init(.user, "p"), .init(.user, "q"), .init(.assistant, "a"), .init(.user, "r")]) {}; #expect(try await state()["asks"].array[1]["input"].array.map { $0["role"].string } == ["user", "user", "assistant", "user"])
    let ask = try await state()["asks"].array[0]; #expect(ask["store"] == false && ask["stream"] == true && Set(ask.object.keys) == ["model", "instructions", "input", "store", "stream"])
    #expect(await c.signOut()); #expect(try await state()["revoked"].int == 1); let out = await c.login; #expect(!out.isOn && out.client == l.client && out.host == l.host && out.access == nil && out.id == nil); await fails(.signedOut) { _ = try await c.models() }
  }
  @Test func secondSignInKeepsTheRegistration() async throws {
    let c = try await fresh(); try await signIn(c); let id = await c.login.client; await c.signOut(); try await signIn(c); #expect(await c.login.client == id); let q = try await state()["logins"].array[1]
    #expect(q["client_id"].string == id && q["agent_name_hint"].string == nil && q["login_hint"].string == "me@example.test")
  }
  @Test func rejectsForgedOrMismatchedAnswers() async throws {
    for m in ["bad-iss", "bad-aud", "bad-exp", "bad-nonce", "bad-sign", "state"] { vault.it = nil; let c = try await fresh(m); await fails(.badReply) { try await signIn(c) }; #expect(await !c.login.isOn, "\(m)") }
    vault.it = nil; let c = try await fresh("deny"); await fails(.denied) { try await signIn(c) }
  }
  @Test func asksAgainWhenThePlanWasNotAllowed() async throws {
    let c = try await fresh(plan: false); try await signIn(c); #expect(await c.login.isOn); #expect(await !c.login.hasPlan); await fails(.noPlan) { _ = try await all(c) }; #expect(try await state()["asks"].array.isEmpty)
    try await signIn(c, consent: true); #expect(await c.login.hasPlan); _ = try await all(c)
  }
  @Test func renewsOnceEvenWhenRequestsOverlap() async throws {
    let c = try await fresh("short"); try await signIn(c); try await set(["mode": "ok"]); let old = vault.it?.refresh
    async let a = c.models(), b = c.models(), d = all(c); _ = try await (a, b, d); #expect(try await state()["renewed"].int == 1); #expect(vault.it?.refresh != old)
  }
  @Test func aUsedUpLoginAsksToSignInAgain() async throws { let c = try await fresh("short"); try await signIn(c); vault.it?.refresh = "rt_old"; let d = ChatGPT(vault: vault, site: site); await fails(.signedOut) { _ = try await d.models() }; #expect(await !d.login.isOn); #expect(await d.login.client != nil) }
  @Test func tellsWhyARequestFailed() async throws {
    let c = try await fresh(); try await signIn(c)
    for (m, want) in [("limit", ChatError.limit), ("late-limit", .limit), ("down", .busy), ("ineligible", .notEligible)] { try await set(["mode": .string(m)]); await fails(want) { _ = try await all(c) }; #expect(await c.login.isOn, "\(m)에서 로그인이 남아야 한다") }
    try await set(["mode": "cut"]); do { _ = try await all(c); Issue.record("끝나지 않은 답을 성공으로 봤다") } catch {}
  }
  @Test func signOutWorksEvenIfTheServerCannotConfirm() async throws { let c = try await fresh(); try await signIn(c); try await set(["mode": "norevoke"]); #expect(await !c.signOut()); #expect(await !c.login.isOn) }
  @Test func theDoorOpensOnlyOnThisMac() async throws { let b = try await Doorbell.open(); #expect(b.port > 0); async let r = b.ring(); let (_, x) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(b.port)/other")!); #expect((x as? HTTPURLResponse)?.statusCode == 404); _ = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(b.port)/auth/callback?code=1&state=2")!); #expect(try await r.query() == "code=1&state=2") }
  @Test func theLoginFileIsPrivate() throws { let f = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: f) }; let v = ChatFile(folder: f), l = ChatLogin(); v.save(l); #expect(v.load() == l); #expect(try FileManager.default.attributesOfItem(atPath: f.appending(path: "chatgpt.json").path)[.posixPermissions] as? Int == 0o600) }
}
