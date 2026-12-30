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
  func summarize(_ paper: String, _ d: Document, _ lang: Lang, notes: String = "") {
    guard tasks[paper] == nil else { return }; works[paper] = Work()
    tasks[paper] = Task {
      do {
        let (text, cut) = await Task.detached { Digest.input(d) }.value; var got = "", drawn = Date.distantPast
        let name = try await hear(Digest.instructions + (notes.isEmpty ? "" : Digest.withNotes), [ChatMessage(.user, text + notes)]) {
          got = $0; if Date().timeIntervalSince(drawn) > 0.12 { drawn = .now; works[paper]?.parts = Digest.parts(got, d, done: false) }
        }
        let s = Summary(parts: Digest.parts(got, d), lang: lang, model: name, at: now(), cut: cut); guard !s.isEmpty else { throw ChatError.badReply }
        try store.setSummary(s, of: paper); saved[paper] = s; works[paper] = nil
      } catch { works[paper] = Task.isCancelled || error is CancellationError ? nil : Work(error: error as? ChatError ?? .other(error.localizedDescription)) }
      tasks[paper] = nil; await sync()
    }
  }
  func stop(_ paper: String) { tasks[paper]?.cancel() }
  func erase(_ paper: String) { try? store.setSummary(nil, of: paper); saved[paper] = nil; works[paper] = nil }

  /// 함께 보낼 표시와 메모. 켜지 않았으면 비어 있다.
  func notes(of d: Desk) -> String { sendsNotes ? d.source.map { Digest.notes(d.note, $0.0) } ?? "" : "" }

  // MARK: 묻기

  func loadTalk(_ paper: String) { if talks[paper] == nil, let t = try? store.talk(of: paper) { talks[paper] = t } }
  func isAsking(_ paper: String) -> Bool { answers[paper].map { $0.error == nil } ?? false }
  func ask(_ paper: String, _ text: String, quote: String?, _ d: Document, _ lang: Lang, notes: String) {
    guard !isAsking(paper) else { return }; loadTalk(paper); add(Turn(who: .me, text: text, quote: quote), to: paper, lang); answer(paper, d, lang, notes: notes)
  }
  private func add(_ t: Turn, to paper: String, _ lang: Lang) { var k = talks[paper] ?? Talk(lang: lang); k.lang = lang; k.turns.append(t); talks[paper] = k; try? store.setTalk(k, of: paper) }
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
  func forget(_ paper: String) { talks[paper] = nil; asking[paper]?.cancel(); answers[paper] = nil; try? store.setTalk(nil, of: paper) }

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

/// 논문 탭의 오른쪽에 뜨는 AI 요약. 문장을 누르면 근거가 된 곳으로 간다.
struct SummaryPanel: View {
  @Environment(AppModel.self) private var model
  let desk: Desk, id: String, kept: Bool
  private var ai: Assistant { model.ai }
  var body: some View {
    let work = ai.works[id], busy = ai.isWorking(id), saved = ai.saved[id], parts = busy ? work?.parts ?? [] : saved?.parts ?? []
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if busy { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(parts.isEmpty ? "논문을 읽고 있습니다" : "쓰고 있습니다").foregroundStyle(Theme.label2); Spacer(); Button("멈추기") { ai.stop(id) }.buttonStyle(CapsuleStyle()) }.padding(.bottom, 6) }
        if let e = work?.error, !busy { Trouble(error: e, title: "요약을 만들지 못했습니다") { make() }.padding(.bottom, 14) }
        if parts.isEmpty { if !busy { start } } else {
          ForEach(Array(parts.enumerated()), id: \.offset) { k, p in
            Text(p.title).font(.system(size: 13, weight: .bold)).padding(.top, k == 0 ? 2 : 20).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            ForEach(Array(p.lines.enumerated()), id: \.offset) { _, l in SummaryLine(line: l, pages: pages(l, saved?.lang), live: !busy) { desk.show($0, from: saved?.lang ?? .en) } }
          }
          if !busy, let saved { foot(saved).padding(.top, 20) }
        }
      }.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
    }
    .onAppear { ai.load(id) }.modifier(ClaudeWatch())
  }
  private func pages(_ l: Summary.Line, _ lang: Lang?) -> [Int?] { guard let d = lang.flatMap({ desk.note.texts[$0] }) else { return l.proofs.map { _ in nil } }; return l.proofs.map { Digest.locate($0, in: d).map { d.sentences[$0].page + 1 } } }

  /// 아직 요약이 없을 때
  @ViewBuilder private var start: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("AI 요약").font(.title2)
      if Gate.shuts(ai, kept) { Gate(kept: kept) } else {
        say("논문을 읽고 문제, 방법, 결과, 한계를 정리합니다. 문장마다 근거가 된 곳으로 갈 수 있습니다.")
        NotesToggle(count: desk.note.rows.count)
        Button("요약 만들기") { make() }.buttonStyle(CapsuleStyle(prime: true)).disabled(!desk.ready || desk.note.texts.isEmpty)
        say("단추를 누르면 논문의 글을 \(ai.engine.firm)에 보냅니다.").font(.callout12); PlanLine()
      }
    }.padding(.top, 6)
  }
  private func say(_ t: String) -> some View { Text(t).foregroundStyle(Theme.label2).fixedSize(horizontal: false, vertical: true) }
  private func make() { if let (l, d) = desk.source { ai.summarize(id, d, l, notes: ai.notes(of: desk)) } }
  private func foot(_ s: Summary) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Rectangle().fill(Theme.separator).frame(height: 0.5)
      say("AI가 쓴 글이라 틀릴 수 있습니다. 중요한 내용은 근거 문장에서 확인하세요." + (s.cut ? " 논문이 길어 앞부분만 읽고 썼습니다." : ""))
      say("\(s.model), \(Date(timeIntervalSince1970: s.at / 1000).formatted(date: .abbreviated, time: .shortened))")
      HStack(spacing: 6) {
        Button("복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s.markdown, forType: .string) }.buttonStyle(CapsuleStyle())
        Button("다시 만들기") { make() }.buttonStyle(CapsuleStyle()).disabled(!ai.isOn || kept || !desk.ready)
        Button("지우기") { ai.erase(id) }.buttonStyle(CapsuleStyle())
      }
      if ai.isOn { if !kept { NotesToggle(count: desk.note.rows.count) }; PlanLine() }
    }.font(.callout12)
  }
}
private struct SummaryLine: View {
  let line: Summary.Line, pages: [Int?], live: Bool, go: (Summary.Proof) -> Void
  @State private var hover = false
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(line.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
      if live {
        if line.proofs.isEmpty { Text("근거 문장 없음").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.label3) } else { ProofChips(items: Array(zip(line.proofs, pages)).map { ($0, $1) }, lit: hover, go: go) }
      }
    }
    .padding(.vertical, 7).padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading).background(hover && live && !line.proofs.isEmpty ? Theme.fill : .clear, in: .rect(cornerRadius: 8)).padding(.horizontal, -8).onHover { hover = $0 }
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
  var body: some View { @Bindable var ai = model.ai; Toggle("내 표시와 메모도 보내기" + (count > 0 ? " (\(count)개)" : ""), isOn: $ai.sendsNotes).toggleStyle(.checkbox).font(.callout12).help("켜면 칠한 문장과 메모도 AI에 보내 요약과 답에 반영합니다") }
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
/// 근거가 된 쪽으로 가는 작은 단추들
struct ProofChips: View {
  let items: [(proof: Summary.Proof, page: Int?)], lit: Bool, go: (Summary.Proof) -> Void
  var body: some View {
    HStack(spacing: 4) {
      ForEach(Array(items.enumerated()), id: \.offset) { _, p in
        Button { go(p.proof) } label: { Text(p.page.map { "\($0)쪽" } ?? "근거").monospacedDigit().padding(.horizontal, 8).frame(height: 20) }.buttonStyle(RoundStyle(on: lit, tinted: false, shape: Capsule())).foregroundStyle(Theme.blueText).help(p.proof.text).accessibilityLabel("\(p.page.map { "\($0)쪽의 " } ?? "")근거 문장 보기")
      }
    }.font(.system(size: 11, weight: .medium)).padding(.leading, -8)
  }
}

/// 설정의 AI
struct AISettings: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    let ai = model.ai; @Bindable var bound = model.ai
    Form {
      Section {
        Picker("요약과 답을 맡길 AI", selection: $bound.engine) { ForEach(Assistant.Engine.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
        Toggle("내 표시와 메모도 함께 보내기", isOn: $bound.sendsNotes)
      }
      if ai.engine == .claude { claude(ai, $bound.claudeModel) } else { chatgpt(ai, $bound.model) }
      Section {} footer: {
        Text("요약을 만들거나, 묻거나, 관계를 찾을 때만 논문의 글을 \(ai.engine.firm)에 보냅니다. 표시와 메모는 위에서 켰을 때만 보내고, ‘이 기기에만 보관’한 논문은 보내지 않습니다. 요약과 대화, 받아들이지 않은 관계는 이 Mac에만 있습니다.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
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
