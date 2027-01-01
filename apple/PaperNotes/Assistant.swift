import AppKit
import PaperKit
import SwiftUI

/// AI에 부탁하는 일. 계정 연결과, 논문마다 만드는 중이거나 만들어 둔 요약을 맡는다.
@MainActor @Observable final class Assistant {
  /// 만드는 중인 요약. 탭을 옮겨도 멈추지 않는다.
  struct Work { var parts: [Summary.Part] = [], error: ChatError? }
  /// 받는 중인 답. 다 받으면 대화에 넣는다.
  struct Answer { var text = "", error: ChatError? }
  /// 요약과 답을 맡길 AI
  enum Engine: String, CaseIterable { case chatgpt = "ChatGPT", claude = "Claude"
    var firm: String { self == .claude ? "Anthropic" : "OpenAI" }
    var usage: URL { URL(string: self == .claude ? "https://claude.ai/settings/usage" : "https://chatgpt.com/settings/usage")! }
  }
  /// 관계 찾기 한 번. left는 자리가 모자라 견주지 못한 논문 수
  struct Search { var count: Int, found: Int? = nil, left = 0, error: ChatError? = nil }
  static let claudeGuide = URL(string: "https://code.claude.com/docs/en/setup")!
  /// Claude Code가 받는 모델 이름. 늘 그 종류의 최신 모델을 쓴다.
  static let claudeModels = [("", "기본값"), ("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku")]

  private(set) var login = ChatLogin()
  /// 브라우저에서 로그인하기를 기다리는 중
  private(set) var waiting = false
  private(set) var error = ""
  private(set) var models: [ChatModel] = []
  private(set) var works: [String: Work] = [:]
  private(set) var saved: [String: Summary] = [:]
  private(set) var answers: [String: Answer] = [:]
  private(set) var talks: [String: Talk] = [:]
  private(set) var searches: [String: Search] = [:]
  /// AI가 제안했고 아직 받아들이거나 넘기지 않은 관계
  private(set) var hints: [Hint] = []
  /// 내 표시와 메모도 함께 보낼지. 켜기 전에는 보내지 않는다.
  var sendsNotes = UserDefaults.standard.bool(forKey: "aiNotes") { didSet { UserDefaults.standard.set(sendsNotes, forKey: "aiNotes") } }
  var model = UserDefaults.standard.string(forKey: "aiModel") ?? "" { didSet { UserDefaults.standard.set(model, forKey: "aiModel") } }
  var engine = UserDefaults.standard.string(forKey: "aiEngine").flatMap(Engine.init) ?? .chatgpt { didSet { UserDefaults.standard.set(engine.rawValue, forKey: "aiEngine") } }
  var claudeModel = UserDefaults.standard.string(forKey: "aiClaudeModel") ?? "" { didSet { UserDefaults.standard.set(claudeModel, forKey: "aiClaudeModel") } }
  /// 이 Mac에 있는 Claude Code의 상태. 아직 보지 않았으면 비어 있다.
  private(set) var claude: ClaudeCode.State?
  private(set) var checking = false
  @ObservationIgnored private let code: ClaudeCode
  @ObservationIgnored var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
  /// 처음 연결했을 때 한 번 알린다
  @ObservationIgnored var tell: (String) -> Void = { _ in }
  @ObservationIgnored private let chat: ChatGPT
  @ObservationIgnored private let store: Store
  @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var seeking: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var asking: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var signing: Task<Void, Never>?

  init(store: Store, site: ChatGPT.Site = .openai, code: ClaudeCode = ClaudeCode()) {
    self.store = store; self.code = code; let v = ChatFile(folder: store.folder); chat = ChatGPT(vault: v, site: site); login = v.load() ?? ChatLogin(); loadHints()
  }
  var hasChatGPT: Bool { login.isOn && login.hasPlan }
  /// 고른 AI를 지금 쓸 수 있는지
  var isOn: Bool { engine == .claude ? claude?.isReady == true : hasChatGPT }
  /// 설치와 로그인을 다시 본다. 터미널에서 마치고 돌아왔을 때도 부른다.
  func checkClaude() async { guard !checking else { return }; checking = true; claude = await code.state(); checking = false }
  var modelName: String { models.first { $0.id == model }?.name ?? model }

  // MARK: 계정

  /// 브라우저를 열고 돌아오기를 기다린다. consent를 켜면 요금제 사용을 다시 묻는다.
  func signIn(consent: Bool = false) {
    guard !waiting else { return }; waiting = true; error = ""
    signing = Task {
      do {
        let bell = try await Doorbell.open(), a = await chat.begin(port: bell.port, consent: consent); open(a.url)
        try await chat.finish(try await bell.ring(), a); await sync(); await loadModels(); NSApp.activate()
        if hasChatGPT, !UserDefaults.standard.bool(forKey: "aiWelcomed") { UserDefaults.standard.set(true, forKey: "aiWelcomed"); tell("ChatGPT 요금제를 쓰고 있습니다. 요약처럼 AI에 부탁하는 일은 내 ChatGPT 요금제의 사용량에서 빠집니다. 사용량은 설정의 AI에서 볼 수 있습니다.") }
      } catch is CancellationError {} catch { self.error = Self.words(error); NSApp.activate() }
      waiting = false; signing = nil
    }
  }
  func cancelSignIn() { signing?.cancel() }
  func signOut() async {
    (Array(tasks.values) + Array(asking.values) + Array(seeking.values)).forEach { $0.cancel() }
    let sure = await chat.signOut(); await sync(); models = []
    error = sure ? "" : "이 Mac에서는 로그아웃했지만 OpenAI에 알리지 못했습니다. ChatGPT 설정에서 Paper Notes의 연결을 끊어 주세요."
  }
  private func sync() async { login = await chat.login }
  func loadModels() async {
    guard hasChatGPT else { return }
    do { models = try await chat.models(); if !models.contains(where: { $0.id == model }) { model = models.first?.id ?? "" }; error = models.isEmpty ? "이 계정에서 쓸 수 있는 모델이 없습니다." : "" } catch { self.error = Self.words(error) }
    await sync()
  }
  static func words(_ e: Error) -> String { (e as? ChatError)?.text ?? e.localizedDescription }

  // MARK: 요약

  func load(_ paper: String) { if saved[paper] == nil, let s = try? store.summary(of: paper) { saved[paper] = s } }
  func isWorking(_ paper: String) -> Bool { tasks[paper] != nil }
  /// 보내기 전에 로그인과 모델이 갖춰졌는지 본다
  private func ready() async throws -> String { if models.isEmpty { await loadModels() }; guard hasChatGPT else { throw login.isOn ? ChatError.noPlan : ChatError.signedOut }; guard !model.isEmpty else { throw ChatError.busy }; return model }
  /// 고른 AI에 보내고, 글이 올 때마다 지금까지 받은 글을 알린다. 끝나면 답한 모델의 이름을 준다.
  private func hear(_ instructions: String, _ messages: [ChatMessage], _ got: (String) -> Void) async throws -> String {
    var all = ""
    switch engine {
    case .chatgpt:
      let using = try await ready(), name = modelName
      for try await piece in chat.reply(model: using, instructions: instructions, messages: messages) { all += piece; got(all) }
      try Task.checkCancellation(); return name
    case .claude:
      var name = "Claude"
      do {
        for try await s in code.reply(model: claudeModel, instructions: instructions, messages: messages) { switch s { case .model(let m): name = m; case .more(let t): all += t; got(all); case .whole(let t): all = t; got(all) } }
      } catch { if error as? ChatError == .claudeSignedOut { claude = .signedOut } else if error as? ChatError == .noClaude { claude = .missing }; throw error }
      try Task.checkCancellation(); return name
    }
  }
  /// 요약 문서를 만든다. note를 주면 내 표시와 메모를 함께 보고 쓰고, 의문에는 답하거나 연구 질문으로 발전시킨다.
  func summarize(_ paper: String, _ d: Document, _ lang: Lang, note: Note? = nil, undo: UndoManager? = nil) {
    guard tasks[paper] == nil else { return }; works[paper] = Work(); load(paper); let kept = saved[paper]
    tasks[paper] = Task {
      do {
        let (text, cut, mine, asks) = await Task.detached { () -> (String, Bool, String, [Digest.Question]) in let (t, c) = Digest.input(d), b = note.map { Digest.brief($0, lang, kept: kept) }; return (t, c, b?.text ?? "", b?.questions ?? []) }.value
        var got = "", drawn = Date.distantPast
        let name = try await hear(Digest.instructions + (mine.isEmpty ? "" : Digest.rules(asks: !asks.isEmpty)), [ChatMessage(.user, text + mine)]) {
          got = $0; if Date().timeIntervalSince(drawn) > 0.12 { drawn = .now; works[paper]?.parts = Digest.parts(got, d, asks: asks, done: false) }
        }
        let new = Summary(parts: Digest.parts(got, d, asks: asks), lang: lang, model: name, at: now(), cut: cut, noted: !mine.isEmpty).numbered(); guard !new.isEmpty else { throw ChatError.badReply }
        // 만드는 동안 고친 줄도 남도록 지금 문서에 옮겨 담는다
        put(saved[paper]?.renewed(by: new) ?? new, of: paper, "요약 만들기", undo); works[paper] = nil
      } catch { works[paper] = Task.isCancelled || error is CancellationError ? nil : Work(error: error as? ChatError ?? .other(error.localizedDescription)) }
      tasks[paper] = nil; await sync()
    }
  }
  /// 요약 문서를 고친다. ⌘Z로 되돌릴 수 있다.
  func edit(_ paper: String, _ name: String, _ undo: UndoManager?, _ change: (inout Summary) -> Void) { guard var s = saved[paper] else { return }; change(&s); put(s, of: paper, name, undo) }
  private func put(_ s: Summary?, of paper: String, _ name: String, _ undo: UndoManager?) {
    let was = saved[paper]; guard s != was else { return }
    do { try store.setSummary(s, of: paper, was: was) } catch { tell("요약을 저장하지 못했습니다. \(error.localizedDescription)"); return }
    saved[paper] = s; nonisolated(unsafe) let again = undo
    undo?.registerUndo(withTarget: self) { a in MainActor.assumeIsolated { a.put(was, of: paper, name, again) } }; undo?.setActionName(name)
  }
  func stop(_ paper: String) { tasks[paper]?.cancel() }
  func erase(_ paper: String, undo: UndoManager? = nil) { put(nil, of: paper, "요약 지우기", undo); works[paper] = nil }

  /// 함께 보낼 표시와 메모. 켜지 않았으면 비어 있다.
  func notes(of d: Desk) -> String { sendsNotes ? d.source.map { Digest.notes(d.note, $0.0) } ?? "" : "" }

  // MARK: 묻기

  func loadTalk(_ paper: String) { if talks[paper] == nil, let t = try? store.talk(of: paper) { talks[paper] = t } }
  func isAsking(_ paper: String) -> Bool { answers[paper].map { $0.error == nil } ?? false }
  func ask(_ paper: String, _ text: String, quote: String?, _ d: Document, _ lang: Lang, notes: String) {
    guard !isAsking(paper) else { return }; loadTalk(paper); add(Turn(who: .me, text: text, quote: quote), to: paper, lang); answer(paper, d, lang, notes: notes)
  }
  private func add(_ t: Turn, to paper: String, _ lang: Lang) { do { talks[paper] = try store.add(t, of: paper, lang) } catch { var k = talks[paper] ?? Talk(lang: lang); k.turns.append(t); talks[paper] = k; tell("대화를 저장하지 못했습니다. \(error.localizedDescription)") } }
  private func clear(_ paper: String) { do { try store.setTalk(nil, of: paper) } catch { tell("대화를 저장하지 못했습니다. \(error.localizedDescription)") } }
  /// 마지막 물음에 답을 받는다. 실패했을 때 다시 부르면 같은 물음을 보낸다.
  func answer(_ paper: String, _ d: Document, _ lang: Lang, notes: String) {
    guard !isAsking(paper), let turns = talks[paper]?.turns, turns.last?.who == .me else { return }; answers[paper] = Answer()
    asking[paper] = Task {
      var got = "", drawn = Date.distantPast
      do {
        let messages = await Task.detached { Inquiry.messages(Digest.input(d).text + notes, turns) }.value
        let name = try await hear(Inquiry.instructions, messages) { got = $0; if Date().timeIntervalSince(drawn) > 0.08 { drawn = .now; answers[paper]?.text = got } }
        guard !got.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ChatError.badReply }
        add(Turn(who: .ai, text: got, proofs: Inquiry.proofs(got, d), by: name), to: paper, lang); answers[paper] = nil
      } catch {
        // 멈추면 그때까지 받은 답을 남긴다. 대화를 지워서 멈췄으면 남기지 않는다.
        if Task.isCancelled || error is CancellationError { if !got.isEmpty, talks[paper] != nil { add(Turn(who: .ai, text: got, proofs: Inquiry.proofs(got, d), stopped: true), to: paper, lang) }; answers[paper] = nil } else { answers[paper] = Answer(error: error as? ChatError ?? .other(error.localizedDescription)) }
      }
      asking[paper] = nil; await sync()
    }
  }
  func hush(_ paper: String) { asking[paper]?.cancel() }
  func forget(_ paper: String) { talks[paper] = nil; asking[paper]?.cancel(); answers[paper] = nil; clear(paper) }

  // MARK: iPad의 부탁

  /// iPad에서 보낸 요약과 물음에 이 Mac이 답할지
  var helps = UserDefaults.standard.object(forKey: "aiHelps") as? Bool ?? true { didSet { UserDefaults.standard.set(helps, forKey: "aiHelps"); link?.listen(helps); if helps { take() } } }
  /// 서버와 오가는 일은 동기화가 맡는다
  struct Link { var device: String, fetch: (PaperFile) -> Void, send: () async -> Void, listen: (Bool) -> Void }
  @ObservationIgnored var link: Link? { didSet { link?.listen(helps); take() } }
  @ObservationIgnored private var helping: [String: Task<Void, Never>] = [:]
  private struct Refusal: Error { var text: String; init(_ t: String) { text = t } }

  /// 다른 기기에서 고친 요약과 대화를 화면에 얹고, 새 부탁이 있으면 맡는다
  func heard(_ new: [(kind: Kind, id: String)]) {
    for (kind, id) in new {
      if kind == .summary { let s = try? store.summary(of: id); if saved[id] != s { saved[id] = s } } else if kind == .talk { let t = try? store.talk(of: id); if talks[id] != t { talks[id] = t } }
    }
    if new.contains(where: { $0.kind == .ask }) { take() }
  }
  private func take() {
    guard let link else { return }
    for a in (try? store.asks()) ?? [] where helping[a.id] == nil && (a.state == .wait || a.state == .work && a.by == link.device) && !store.isKept(a.paper) {
      helping[a.id] = Task {
        await help(a, link); helping[a.id] = nil
        // 답하는 사이 다시 부탁했으면 이어서 한다
        if let b = try? store.ask(a.id), b.at != a.at { take() }
      }
    }
  }
  private func help(_ a: Ask, _ link: Link) async {
    let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "iPad의 부탁에 답하기"); defer { ProcessInfo.processInfo.endActivity(awake) }
    let p = a.paper, store = store
    func say(_ s: Ask.State, text: String = "", parts: [Summary.Part]? = nil, error: String = "") -> Bool { let ok = (try? store.report(a, s, by: link.device, text: text, parts: parts, error: error)) ?? false; Task { await link.send() }; return ok }
    guard helps else { _ = say(.fail, error: "Mac 앱 설정의 AI에서 ‘iPad의 부탁에 답하기’가 꺼져 있습니다."); return }
    guard say(.work) else { return }
    do {
      if engine == .claude, claude?.isReady != true { while checking { try? await Task.sleep(for: .milliseconds(100)) }; await checkClaude() }
      guard isOn else { throw Refusal("Mac 앱에 \(engine.rawValue)가 연결되어 있지 않습니다. Mac 앱 설정의 AI에서 연결해 주세요.") }
      let (lang, d) = try await text(of: p, link), source = try store.source(of: p), note = a.noted ? await Study(store: store).note(source) : nil
      switch a.what {
      case .summary:
        load(p); let was = saved[p]?.at; if !isWorking(p) { summarize(p, d, lang, note: note.flatMap { $0.rows.isEmpty ? nil : $0 }) }
        while isWorking(p) { try? await Task.sleep(for: .milliseconds(1300)); if isWorking(p), !say(.work, parts: works[p]?.parts ?? []) { stop(p); return } }
        if let e = works[p]?.error { works[p] = nil; throw e }; if saved[p]?.at == was { throw Refusal("Mac에서 멈췄습니다.") }
      case .ask:
        talks[p] = try store.talk(of: p); answers[p] = isAsking(p) ? answers[p] : nil
        if !isAsking(p), talks[p]?.turns.last?.who == .me { answer(p, d, lang, notes: note.map { Digest.notes($0, lang) } ?? "") }
        while isAsking(p) { try? await Task.sleep(for: .milliseconds(1300)); if isAsking(p), !say(.work, text: answers[p]?.text ?? "") { hush(p); return } }
        if let e = answers[p]?.error { answers[p] = nil; throw e }; if talks[p]?.turns.last?.who == .me { throw Refusal("Mac에서 멈췄습니다.") }
      }
      _ = say(.done)
    } catch { _ = say(.fail, error: (error as? Refusal)?.text ?? Self.words(error)) }
  }
  /// 논문의 글. PDF가 이 Mac에 없으면 받을 때까지 기다린다.
  private func text(of paper: String, _ link: Link) async throws -> (Lang, Document) {
    let store = store
    for k in 0..<60 {
      let files = try store.source(of: paper).files
      if let f = files.first(where: { $0.lang == .en }) ?? files.first { if store.has(f) { if let x = try await Task.detached(operation: { try store.document(of: paper) }).value { return x }; break } else if k % 10 == 0 { link.fetch(f) } }
      try await Task.sleep(for: .seconds(1.5))
    }
    throw Refusal("Mac에서 이 논문의 PDF를 읽지 못했습니다. Mac 앱에서 논문이 열리는지 확인해 주세요.")
  }

  // MARK: 관계 찾기

  func loadHints() { hints = ((try? store.hints()) ?? []).filter { !$0.passed } }
  func isSeeking(_ key: String) -> Bool { seeking[key] != nil }
  /// 논문들의 고른 글을 보내 관계를 찾는다. focus를 주면 그 논문과 다른 논문 사이만 본다.
  func seek(_ key: String, _ papers: [Paper], focus: String?, links: [PaperLink]) {
    // 이 기기에만 보관한 논문은 여기서 한 번 더 거른다
    let papers = papers.filter { !$0.keptHere }; guard seeking[key] == nil, papers.count > 1, focus == nil || papers.contains(where: { $0.id == focus }) else { return }
    searches[key] = Search(count: papers.count)
    seeking[key] = Task { [store] in
      do {
        let sent = try await Task.detached { () throws -> Relate.Sent in
          var sources: [Relate.Source] = []
          for p in papers { try Task.checkCancellation(); if let (l, d) = try store.document(of: p.id) { sources.append(.init(id: p.id, title: p.title, about: [p.authors, p.year].filter { !$0.isEmpty }.joined(separator: ", "), lang: l, doc: d)) } }
          return Relate.input(sources, focus: focus, links: links)
        }.value
        try Task.checkCancellation(); guard sent.sources.count > 1, focus == nil || sent.sources[0].id == focus else { throw ChatError.other("글을 읽을 수 있는 논문이 두 편 이상 있어야 합니다.") }
        var got = ""; let name = try await hear(Relate.instructions, [ChatMessage(.user, sent.text)]) { got = $0 }
        guard !got.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ChatError.badReply }
        let new = Relate.read(got, sent, focus: focus, links: links, passed: try store.hints().filter(\.passed), model: name)
        try store.replaceHints(among: Set(sent.sources.map(\.id)), focus: focus, with: new); loadHints(); searches[key] = Search(count: sent.sources.count, found: new.count, left: sent.left)
      } catch { searches[key] = Task.isCancelled || error is CancellationError ? nil : Search(count: papers.count, error: error as? ChatError ?? .other(error.localizedDescription)) }
      seeking[key] = nil; await sync()
    }
  }
  func stopSeeking(_ key: String) { seeking[key]?.cancel() }
  /// 넘긴 제안은 다시 찾아도 나오지 않는다
  func pass(_ h: Hint) throws { var h = h; h.passed = true; try store.setHint(h); loadHints() }
  func drop(_ h: Hint) throws { try store.dropHint(h.id); loadHints() }
}

/// ChatGPT 계정을 연결하는 단추와 기다리는 동안의 모습
struct ConnectButton: View {
  let ai: Assistant
  var body: some View {
    if ai.waiting {
      HStack(spacing: 8) { ProgressView().controlSize(.small); Text("브라우저에서 로그인해 주세요").foregroundStyle(Theme.label2); Button("취소") { ai.cancelSignIn() }.buttonStyle(CapsuleStyle()) }
    } else { Button(ai.login.isOn && !ai.login.hasPlan ? "요금제 사용 허용하기" : "ChatGPT로 계속하기") { ai.signIn(consent: ai.login.isOn) }.buttonStyle(CapsuleStyle(prime: true)) }
  }
}

/// AI를 쓰기 전에 필요한 것: 보내도 되는 논문인지, 계정이 연결됐는지
struct Gate: View {
  @Environment(AppModel.self) private var model
  let kept: Bool
  static func shuts(_ ai: Assistant, _ kept: Bool) -> Bool { kept || !ai.isOn }
  var body: some View {
    let ai = model.ai
    VStack(alignment: .leading, spacing: 12) {
      if kept { Text("‘이 기기에만 보관’한 논문은 AI에 보내지 않습니다. 쓰려면 논문 메뉴에서 이 설정을 꺼 주세요.") }
      else {
        EnginePicker()
        if ai.engine == .claude { ClaudeSetup() } else {
          Text(ai.login.isOn ? "ChatGPT에 로그인했지만 요금제 사용은 허용하지 않았습니다. 허용하면 요약하고 물어볼 수 있습니다." : "내 ChatGPT 요금제로 논문을 요약하고 논문에 대해 묻습니다. Plus나 Pro가 필요하고, 로그인은 브라우저에서 합니다.")
          ConnectButton(ai: ai); if !ai.error.isEmpty { Text(ai.error).foregroundStyle(Theme.red) }
        }
      }
    }.foregroundStyle(Theme.label2).fixedSize(horizontal: false, vertical: true)
  }
}
struct EnginePicker: View {
  @Environment(AppModel.self) private var model
  var body: some View { @Bindable var ai = model.ai; Pill(label: "요약과 답을 맡길 AI", options: Assistant.Engine.allCases.map { ($0, $0.rawValue) }, value: $ai.engine) }
}
/// Claude Code를 쓰기 전에 사용자가 터미널에서 할 일. 앱은 로그인을 받지 않는다.
struct ClaudeSetup: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    let ai = model.ai
    VStack(alignment: .leading, spacing: 12) {
      switch ai.claude {
      case nil: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Claude Code를 찾고 있습니다") }
      case .missing: Text("이 Mac에 설치된 Claude Code를 불러 씁니다. 아직 찾지 못했습니다. 터미널에서 설치하고 로그인한 뒤 돌아와 주세요.")
      case .signedOut: Text("Claude Code는 있지만 로그인되어 있지 않습니다. 터미널에서 claude를 실행해 로그인한 뒤 돌아와 주세요.")
      case .ready: Text("Claude Code를 쓸 준비가 됐습니다.")
      }
      if ai.claude?.isReady == false { HStack(spacing: 10) { Button("다시 확인") { Task { await ai.checkClaude() } }.buttonStyle(CapsuleStyle(prime: true)).disabled(ai.checking); if ai.claude == .missing { Link("설치 방법", destination: Assistant.claudeGuide).foregroundStyle(Theme.blueText) } } }
    }.fixedSize(horizontal: false, vertical: true).modifier(ClaudeWatch())
  }
}
/// Claude를 골랐으면 상태를 보고, 터미널에 다녀오면 다시 본다
struct ClaudeWatch: ViewModifier {
  @Environment(AppModel.self) private var model
  func body(content: Content) -> some View {
    let ai = model.ai
    content.task(id: ai.engine) { if ai.engine == .claude, ai.claude == nil { await ai.checkClaude() } }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if ai.engine == .claude, ai.claude?.isReady != true { Task { await ai.checkClaude() } } }
  }
}
/// 내 표시와 메모를 함께 보낼지 고른다
struct NotesToggle: View {
  @Environment(AppModel.self) private var model
  let count: Int
  var body: some View { @Bindable var ai = model.ai; Toggle("내 표시와 메모도 보내기" + (count > 0 ? " (\(count)개)" : ""), isOn: $ai.sendsNotes).toggleStyle(.checkbox).font(.callout12).help("켜면 칠한 문장과 메모도 AI에 보내 답에 반영합니다") }
}
/// 지금 쓰는 AI. 눌러서 바꾼다.
struct PlanLine: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    @Bindable var ai = model.ai
    HStack(spacing: 6) {
      Menu { Picker("요약과 답을 맡길 AI", selection: $ai.engine) { ForEach(Assistant.Engine.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline) } label: {
        HStack(spacing: 3) { Text(ai.engine == .claude && ai.claude?.usesPlan == false ? "Claude Code 사용 중" : "\(ai.engine.rawValue) 요금제 사용 중"); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)) }.foregroundStyle(Theme.label2).contentShape(.rect)
      }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("요약과 답을 맡길 AI 바꾸기")
      Link("사용량 관리", destination: ai.engine.usage).foregroundStyle(Theme.blueText)
    }.font(.callout12).lineLimit(1)
  }
}
/// 무엇이 안 됐고 다음에 무엇을 하면 되는지
struct Trouble: View {
  @Environment(AppModel.self) private var model
  let error: ChatError, title: String, again: () -> Void
  private var limit: Bool { if case .claudeLimit = error { true } else { error == .limit } }
  var body: some View {
    let ai = model.ai
    VStack(alignment: .leading, spacing: 8) {
      Text(limit ? "사용 한도에 닿았습니다" : title).font(.headline)
      Text(error == .limit ? "남은 사용량과 이 앱에 정해 둔 한도는 ChatGPT 설정에서 볼 수 있습니다." : error.text).foregroundStyle(Theme.label2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 10) {
        if error == .signedOut || error == .noPlan { ConnectButton(ai: ai) } else if error != .notEligible { Button("다시 해 보기", action: again).buttonStyle(CapsuleStyle()) }
        if limit { Link("사용량 관리", destination: ai.engine.usage).foregroundStyle(Theme.blueText) }
      }
    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.fill, in: .rect(cornerRadius: 12))
  }
}
/// 문장 끝에 작고 흐리게 붙는 출처. 글의 흐름을 끊지 않게 같은 줄에 두고, 같은 쪽의 근거는 하나로 묶는다.
struct Sources: Equatable {
  struct Group: Equatable { var label: String, proofs: [Summary.Proof] }
  private(set) var groups: [Group] = []
  init(_ proofs: [Summary.Proof], _ pages: [Int?]) {
    for (k, p) in proofs.enumerated() { let page = k < pages.count ? pages[k] : nil, label = page.map { "\($0)쪽" } ?? "근거"; if let g = groups.firstIndex(where: { $0.label == label }) { groups[g].proofs.append(p) } else { groups.append(Group(label: label, proofs: [p])) } }
  }
  /// lit이면 누를 수 있다는 것이 보이게 파랗게 한다
  func text(size: CGFloat, lit: Bool) -> Text {
    var out = AttributedString()
    for (k, g) in groups.enumerated() {
      // 앞 낱말과 떨어져 혼자 다음 줄로 넘어가지 않게 줄이 나뉘지 않는 빈칸을 쓴다
      var gap = AttributedString("\u{00A0}"), a = AttributedString(g.label); gap.font = .system(size: size * 0.72); a.font = .system(size: size * 0.72, weight: .medium); a.foregroundColor = lit ? Theme.blueText : Theme.label3; a.link = URL(string: "proof:\(k)"); out += gap; out += a
    }
    return Text(out)
  }
  func open(_ url: URL) -> [Summary.Proof]? { url.scheme == "proof" ? Int(url.absoluteString.dropFirst(6)).flatMap { groups.indices.contains($0) ? groups[$0].proofs : nil } : nil }
}
extension View {
  /// 글 속의 출처를 누르면 그 근거로 간다
  func opens(_ s: Sources, _ go: @escaping ([Summary.Proof]) -> Void) -> some View { environment(\.openURL, OpenURLAction { u in if let p = s.open(u) { go(p) }; return .handled }) }
}

/// 설정의 AI
struct AISettings: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    let ai = model.ai; @Bindable var bound = model.ai
    Form {
      Section {
        Picker("요약과 답을 맡길 AI", selection: $bound.engine) { ForEach(Assistant.Engine.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
        Toggle("물을 때 내 표시와 메모도 함께 보내기", isOn: $bound.sendsNotes)
      }
      Section {
        Toggle("iPad의 부탁에 답하기", isOn: $bound.helps)
        if model.sync.phase == .out { Text("동기화에 로그인하면 쓸 수 있습니다.").foregroundStyle(.secondary) }
        else if !model.sync.opened { Label("Supabase의 SQL Editor에서 새 schema.sql을 한 번 실행해야 합니다.", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
        else { Text("iPad에서 요약이나 답을 부탁하면 이 Mac이 위에서 고른 AI로 만들어 보냅니다. 이 앱이 켜져 있고 Mac이 깨어 있어야 합니다.").foregroundStyle(.secondary) }
      }
      if ai.engine == .claude { claude(ai, $bound.claudeModel) } else { chatgpt(ai, $bound.model) }
      Section {} footer: {
        Text("요약을 만들거나, 묻거나, 관계를 찾을 때만 논문의 글을 \(ai.engine.firm)에 보냅니다. 표시와 메모는 물을 때 위에서 켰거나, 메모를 반영해 요약을 만들 때만 보내고, ‘이 기기에만 보관’한 논문은 보내지 않습니다. 요약과 대화는 동기화할 때 내 Supabase에도 저장되고, 받아들이지 않은 관계는 이 Mac에만 있습니다.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
      }
    }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true).task { if ai.models.isEmpty { await ai.loadModels() } }.modifier(ClaudeWatch())
  }
  private func chatgpt(_ ai: Assistant, _ pick: Binding<String>) -> some View {
    Section("ChatGPT 요금제") {
      if ai.login.isOn {
        LabeledContent("계정", value: ai.login.email)
        if ai.login.hasPlan {
          if ai.models.isEmpty { LabeledContent("모델") { if ai.error.isEmpty { ProgressView().controlSize(.small) } else { Button("다시 불러오기") { Task { await ai.loadModels() } } } } } else { Picker("모델", selection: pick) { ForEach(ai.models) { Text($0.name).tag($0.id) } } }
          LabeledContent("사용량") { Link("ChatGPT에서 관리", destination: Assistant.Engine.chatgpt.usage) }
        } else { LabeledContent("요금제") { ConnectButton(ai: ai) } }
        HStack { Spacer(); Button("연결 끊기") { Task { await ai.signOut() } } }
      } else {
        Text("요약처럼 AI에 부탁하는 일을 내 ChatGPT 요금제에 포함된 사용량으로 합니다. Plus나 Pro가 필요합니다.").foregroundStyle(.secondary)
        HStack { Spacer(); ConnectButton(ai: ai) }
      }
      if !ai.error.isEmpty { Label(ai.error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
    }
  }
  private func claude(_ ai: Assistant, _ pick: Binding<String>) -> some View {
    Section("Claude Code") {
      if case .ready(let how) = ai.claude {
        LabeledContent("로그인", value: how == "claude.ai" ? "Claude 요금제" : "요금제가 아닌 방식 (\(how))")
        if how != "claude.ai" { Label("이 방식은 요금제와 따로 요금이 나올 수 있습니다.", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
        Picker("모델", selection: pick) { ForEach(Assistant.claudeModels, id: \.0) { Text($0.1).tag($0.0) } }
        LabeledContent("사용량") { Link("Claude에서 관리", destination: Assistant.Engine.claude.usage) }
        Text("이 Mac에 설치된 Claude Code를 불러 씁니다. 로그인과 로그아웃은 Claude Code에서 합니다.").foregroundStyle(.secondary)
      } else { ClaudeSetup().foregroundStyle(.secondary) }
    }
  }
}
