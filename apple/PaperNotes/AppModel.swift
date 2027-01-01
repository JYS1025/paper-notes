import AppKit
import PaperKit
import SwiftUI

/// 창 위에 띄우는 시트
enum SheetKind: Identifiable, Equatable {
  case info(String), folder(Folder?), add(folder: String?), translation(String), link(PaperLink?, paper: String)
  var id: String { switch self { case .info(let p): "info-\(p)"; case .folder(let f): "folder-\(f?.id ?? "")"; case .add: "add"; case .translation(let p): "tr-\(p)"; case .link(let l, let p): "link-\(l?.id ?? p)" } }
}
/// 잠깐 떴다 사라지는 알림. 되돌릴 수 있으면 단추가 붙는다.
struct Toast: Identifiable { let id = UUID(); var text: String, undo: (@MainActor () -> Void)? = nil }

@MainActor @Observable final class AppModel {
  static let shared = AppModel()
  let store: Store, sync: Sync, ai: Assistant
  private(set) var library = Library()
  private(set) var loaded = false
  var sheet: SheetKind?
  /// 넣는 중인 PDF 수
  private(set) var adding = 0
  var notice: String?
  var toast: Toast?
  /// 방금 넣은 PDF와, 그 원문이나 번역으로 보이는 논문. 묶을지 묻는다.
  var twins: [(paper: String, other: Paper)] = []
  @ObservationIgnored var shownFolder: String?
  let graph = GraphState()
  /// 라이브러리에 전체 그래프를 보이라는 요청
  var showsGraph = false
  /// 논문이 열리면 보여 줄 표시. 그래프의 근거 문장을 눌렀을 때 쓴다.
  var wanted: [String: String] = [:]
  /// 논문을 연 뒤 보여 줄 근거 문장
  var wantedProof: [String: Evidence] = [:]
  @ObservationIgnored private lazy var study = Study(store: store)

  // 탭
  /// 열어 둔 논문들. 창 위에 이 차례로 늘어선다.
  private(set) var tabs: [String] = []
  /// 지금 보는 탭. nil이면 라이브러리다.
  private(set) var tab: String?
  /// 닫은 탭들. 마지막에 닫은 것부터 다시 연다.
  private(set) var closed: [String] = []
  /// 한 번이라도 본 탭의 화면. 돌아왔을 때 읽던 자리가 그대로 남는다.
  private(set) var desks: [String: Desk] = [:]
  /// 최근에 본 차례. 너무 많이 열어 두면 오래 안 본 것부터 화면을 거둔다.
  @ObservationIgnored private var used: [String] = []
  /// 논문을 고르는 작은 창을 띄우라는 요청
  var asksOpen = false
  /// 이 창이 앞에 있는지. 설정 창이 앞이면 메뉴의 논문 항목을 끈다.
  var isFront = false
  /// 라이브러리에서 고른 논문들
  var selection: Set<String> = []
  @ObservationIgnored let libraryUndo = UndoManager()
  private(set) var undoState = UndoState()
  struct UndoState: Equatable { var undo: String?, redo: String? }

  /// 어디까지 읽었는지를 기기마다 적어 두려고 쓰는 이름
  let device: String = {
    if let d = UserDefaults.standard.string(forKey: "device") { return d }
    let d = String(UUID().uuidString.lowercased().prefix(8)); UserDefaults.standard.set(d, forKey: "device"); return d
  }()

  private init() {
    // 한 번도 바꾸지 않은 설정의 값
    UserDefaults.standard.register(defaults: ["showsNote": true, "scrollTogether": true, "showsMirrors": true, "doneInNote": true, "asksResume": true, "sideLibrary": true, "sidePaper": false])
    var folder: URL?
    #if DEBUG
    folder = TestHook.folder
    #endif
    do { store = try folder.map { try Store(folder: $0) } ?? .standard() } catch { fatalError("자료를 열지 못했습니다: \(error)") }
    sync = Sync(store: store, vault: LoginFile(folder: store.folder))
    #if DEBUG
    ai = Assistant(store: store, site: TestHook.site ?? .openai, code: TestHook.code ?? ClaudeCode())
    #else
    ai = Assistant(store: store)
    #endif
  }
  func start() {
    guard !loaded else { return }
    library = (try? store.library()) ?? Library(); loaded = true
    Task { [store] in do { for try await l in store.observe() { library = l; prune() } } catch { notice = "자료를 읽지 못했습니다. \(error.localizedDescription)" } }
    restoreTabs(); watchUndo(); ai.tell = { [weak self] in self?.notice = $0 }
    ai.link = .init(device: device, fetch: { [sync] in sync.want($0) }, send: { [sync] in await sync.round() }, listen: { [sync] in sync.listens = $0 }); sync.heard = { [ai] in ai.heard($0) }; sync.start()
  }

  // MARK: 탭

  /// 논문을 연다. 이미 열려 있으면 그 탭으로 간다. 새 탭은 보던 탭 바로 옆에 놓는다.
  func open(_ id: String, behind: Bool = false) {
    guard paper(id) != nil else { return }
    if !tabs.contains(id) { let at = tab.flatMap(tabs.firstIndex).map { $0 + 1 } ?? tabs.count; tabs.insert(id, at: at); closed.removeAll { $0 == id } }
    if behind { keepTabs() } else { show(id) }
  }
  func show(_ id: String?) {
    if let id { guard tabs.contains(id) else { return }; if desks[id] == nil { wake(id) }; used.removeAll { $0 == id }; used.append(id); rest() }
    // 쓰던 글 칸을 먼저 끝내서 메모가 저장되게 한다
    if tab != id, let w = NSApp.mainWindow, w.firstResponder is NSText { w.makeFirstResponder(nil) }
    tab = id; keepTabs(); refreshUndo()
    if let r = desk?.active, desk?.mode == .read { DispatchQueue.main.async { r.focus() } }
  }
  func closeTab(_ id: String) {
    guard let i = tabs.firstIndex(of: id) else { return }
    if tab == id { show(tabs.count > 1 ? tabs[i + 1 < tabs.count ? i + 1 : i - 1] : nil) }
    tabs.remove(at: i)
    closed.removeAll { $0 == id }; closed.append(id); used.removeAll { $0 == id }; desks.removeValue(forKey: id)?.stop(); keepTabs()
  }
  func reopenTab() { while let id = closed.popLast() { if paper(id) != nil { open(id); return } } }
  func moveTab(_ id: String, to: Int) { if let i = tabs.firstIndex(of: id), tabs.indices.contains(to) { tabs.insert(tabs.remove(at: i), at: to); keepTabs() } }

  /// 논문의 화면을 만든다. 처음 볼 때 한 번 한다.
  private func wake(_ id: String) {
    guard let p = paper(id) else { return }
    let d = Desk(paper: id, lang: p.lang, store: store), here = p.places[device]
    d.moved = { [weak self] l, n in guard let self else { return }; attempt { try store.patch(.paper, id, ["place:\(device)": ["name": "Mac", "lang": .string(l.rawValue), "page": .number(Double(n)), "at": .number(now())]], touch: false) } }
    d.pick = { [weak self, weak d] l in d?.read(l); guard let self else { return }; attempt { try store.patch(.paper, id, ["lang": .string(l.rawValue)]) } }
    let on = UserDefaults.standard
    // 다 읽은 논문은 노트부터 보여 준다
    if p.status == .done, on.bool(forKey: "doneInNote"), wanted[id] == nil, wantedProof[id] == nil { d.mode = .note }
    // 다른 기기에서 더 나중에 읽었으면 그 자리로 갈지 묻는다
    if on.bool(forKey: "asksResume"), let far = p.places.filter({ $0.key != device }).values.max(by: { $0.at < $1.at }), far.at > here?.at ?? 0, far.page > 0, far.lang != here?.lang || far.page != here?.page, p.langs.contains(far.lang) { d.resume = far }
    desks[id] = d; d.start()
    var f: Fields = ["openedAt": .number(now())]
    if p.status == .todo { f["status"] = "reading"; f["updatedAt"] = .number(now()) }
    attempt { try store.patch(.paper, id, f, touch: false) }
  }
  private func rest() { while used.count > 12 { desks.removeValue(forKey: used.removeFirst())?.stop() } }
  /// 논문이 없어진 탭을 닫는다. 다른 기기에서 지웠을 때 일어난다.
  private func prune() {
    for id in tabs where paper(id) == nil {
      if tab == id { toast = Toast(text: "보던 논문을 다른 기기에서 지우거나 묶어서 탭을 닫았습니다.") }
      closeTab(id)
    }
    let left = selection.filter { paper($0) != nil }; if left != selection { selection = left }
  }
  /// 묶어서 없어지는 논문의 탭을 남는 논문의 탭으로 바꾼다
  private func swapTab(_ from: String, _ into: String) {
    guard let i = tabs.firstIndex(of: from) else { return }
    let was = tab == from; library = (try? store.library()) ?? library
    if tabs.contains(into) { closeTab(from) } else { tabs[i] = into; used.removeAll { $0 == from }; desks.removeValue(forKey: from)?.stop(); keepTabs() }
    if was { show(into) }
  }

  private static var tabKey: String {
    #if DEBUG
    "tabs" + (TestHook.folder?.lastPathComponent ?? "")
    #else
    "tabs"
    #endif
  }
  /// 앱을 다시 켜도 탭이 남게 적어 둔다
  private func keepTabs() { UserDefaults.standard.set(["open": tabs, "now": [tab ?? ""]], forKey: Self.tabKey) }
  private func restoreTabs() {
    guard let was = UserDefaults.standard.dictionary(forKey: Self.tabKey) as? [String: [String]] else { return }
    tabs = (was["open"] ?? []).filter { paper($0) != nil }; if let t = was["now"]?.first, tabs.contains(t) { show(t) }
  }

  // MARK: 되돌리기 메뉴

  /// 글을 쓰는 중이면 그 글 칸의, 아니면 지금 탭의 되돌리기를 본다
  var undoNow: UndoManager { (NSApp.keyWindow?.firstResponder as? NSTextView)?.undoManager ?? undo }
  func refreshUndo() {
    let u = undoNow, s = UndoState(undo: u.canUndo ? u.undoMenuItemTitle : nil, redo: u.canRedo ? u.redoMenuItemTitle : nil)
    if s != undoState { undoState = s }
  }
  private func watchUndo() {
    for n in [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange, NSText.didBeginEditingNotification, NSText.didEndEditingNotification, NSWindow.didBecomeKeyNotification] {
      NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in DispatchQueue.main.async { AppModel.shared.refreshUndo() } }
    }
  }

  // MARK: 논문

  func paper(_ id: String) -> Paper? { library.papers.first { $0.id == id } }
  func files(of id: String) -> [PaperFile] { library.files.filter { $0.paperId == id }.sorted { $0.lang.rawValue < $1.lang.rawValue } }

  /// 저장에 실패하면 조용히 넘기지 않고 알린다.
  func attempt(_ work: () throws -> Void) { do { try work() } catch { notice = "저장하지 못했습니다. \(error.localizedDescription)" } }

  func add(_ urls: [URL], folder: String? = nil, to paper: String? = nil, open: Bool = false) {
    let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }, json = urls.first { $0.pathExtension.lowercased() == "json" }
    if pdfs.isEmpty, let json, let paper { Task { await pair(paper, json) }; return }
    guard !pdfs.isEmpty else { notice = "PDF 파일을 넣어 주세요."; return }
    adding += pdfs.count
    Task { [store] in
      var failed: [String] = [], known = 0, joined = 0, last: String?, present: Lang?, target = paper
      for u in pdfs {
        let r = await Task.detached { () -> Result<AddResult, Error> in
          let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
          return Result { try store.add(try Data(contentsOf: u), name: u.lastPathComponent, folder: folder, to: paper) }
        }.value
        adding -= 1
        switch r { 
        case .success(.added(let p, let twin, let sure)):
          last = p; target = target ?? p
          // 확실한 짝은 바로 묶고 되돌릴 수 있게 알린다. 애매하면 묻는다.
          if let twin {
            if sure || json != nil { if let into = bundle(p, twin.id, undo: libraryUndo) { joined += 1; last = into; if target == p { target = into } } } else { twins.append((p, twin)) }
          }
        case .success(.duplicate(let p)): last = p; target = target ?? p; known += 1
        case .failure(AddError.present(let l)): present = l
        case .failure: failed.append(u.lastPathComponent) }
      }
      if let json, let target { await pair(target, json) }
      if let present { notice = present == .ko ? "이 논문에는 번역 PDF가 이미 있습니다. 넣으려는 PDF가 원문인지 확인해 주세요." : "이 논문에는 원문 PDF가 이미 있습니다. 넣으려는 PDF가 번역본인지 확인해 주세요." }
      if !failed.isEmpty { notice = "‘\(failed.joined(separator: "’, ‘"))’을 열지 못했습니다. PDF 파일인지, 암호가 걸려 있는지 확인해 주세요." }
      else if known > 0 && !open { notice = pdfs.count == 1 ? "이미 라이브러리에 있는 PDF입니다." : "\(known)개는 이미 라이브러리에 있어서 넣지 않았습니다." }
      if joined > 1 { toast = Toast(text: "원문과 번역 \(joined)쌍을 묶었습니다. ⌘Z로 하나씩 되돌릴 수 있습니다.") }
      if open, let last { self.open(last) }
    }
  }
  /// 번역을 만들 때 함께 받은 문장 짝(pairs.json)을 읽는다
  func pair(_ paper: String, _ url: URL) async {
    let r = await Task.detached { [store] () -> Result<(found: Int, missing: Int)?, Error> in
      let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      return Result { guard try store.setPairs(paper, Data(contentsOf: url)) != nil else { throw CocoaError(.fileReadCorruptFile) }; return try store.pairReport(paper) }
    }.value
    notice = switch r {
    case .success(let n?): "문장 짝 \(n.found)개를 읽었습니다." + (n.missing > 0 ? " \(n.missing)개는 PDF에서 찾지 못했습니다." : "")
    case .success: "짝 파일을 넣었습니다. 원문과 번역 PDF가 모두 있어야 짝을 맞출 수 있습니다."
    case .failure: "짝 파일을 읽지 못했습니다. pairs.json의 형식을 확인해 주세요."
    }
  }
  /// 두 논문을 한 편으로 묶는다. 원문 쪽 논문이 남고, 그 번호를 돌려준다.
  @discardableResult func bundle(_ a: String, _ b: String, undo: UndoManager?) -> String? {
    let into = files(of: a).contains { $0.lang == .en } ? a : b, from = into == a ? b : a
    do {
      let u = try store.bundle(from, into: into); swapTab(from, into)
      // 묶으면서 보던 탭이 바뀌었으면 바뀐 탭에 되돌리기를 남긴다
      let undo = undo == nil || undo === libraryUndo ? undo : self.undo; nonisolated(unsafe) let again = undo
      undo?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.attempt { try m.store.undo(u) }; again?.registerUndo(withTarget: m) { m in MainActor.assumeIsolated { m.bundle(from, into, undo: again) } } } }; undo?.setActionName("원문과 번역 묶기")
      toast = Toast(text: "‘\(paper(into)?.title ?? "")’의 원문과 번역을 묶었습니다.") { [self] in
        toast = nil; if let undo, undo.undoActionName == "원문과 번역 묶기" { undo.undo() } else { attempt { try store.undo(u) } }
      }
      return into
    } catch Store.BundleError.kept { notice = "한 편만 ‘이 기기에만 보관’으로 되어 있어 묶지 않았습니다. 두 편의 설정을 같게 맞춘 뒤 다시 묶어 주세요." } catch { notice = "묶지 못했습니다. 원문 PDF와 번역 PDF가 하나씩 있는지 확인해 주세요." }
    return nil
  }
  func separate(_ paper: String, undo: UndoManager?) {
    attempt {
      guard let id = try store.separate(paper) else { return }; nonisolated(unsafe) let again = undo
      undo?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.bundle(id, paper, undo: again) } }; undo?.setActionName("원문과 번역 따로 두기")
    }
  }
  // MARK: 연결

  func connect(_ l: PaperLink, was: PaperLink?, undo: UndoManager?) throws {
    try store.put(l); nonisolated(unsafe) let again = undo
    undo?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { if let was { m.attempt { try m.connect(was, was: l, undo: again) } } else { m.disconnect(l.id, undo: again) } } }; undo?.setActionName(was == nil ? "연결 추가" : "연결 고치기")
  }
  /// AI의 제안을 연결로 받아들인다. 이때부터 다른 기기에도 전해진다.
  func accept(_ h: Hint, undo: UndoManager?) {
    attempt { do { try connect(h.link, was: nil, undo: undo) } catch Store.LinkError.repeated {}; try ai.drop(h) }
  }
  func pass(_ h: Hint) { attempt { try ai.pass(h) } }
  /// 두 논문이 모두 있고 아직 같은 관계로 잇지 않은 제안
  func hints(among ids: Set<String>, focus: String? = nil) -> [Hint] {
    ai.hints.filter { h in ids.contains(h.from) && ids.contains(h.to) && (focus == nil || h.touches(focus!)) && !library.links.contains { $0.relation == h.relation && $0.from == h.from && $0.to == h.to } }
  }
  func disconnect(_ id: String, undo: UndoManager?) { mark(.link, [id], .number(now()), undo); undo?.setActionName("연결 끊기") }
  /// 이 논문들의 노트. 근거 문장을 고르고 보여 주는 데 쓴다.
  func noteRows(of papers: [String]) async -> [(paper: String, rows: [NoteRow])] {
    var out: [(paper: String, rows: [NoteRow])] = []
    for p in papers { if let s = try? store.source(of: p) { out.append((p, await study.note(s).rows)) } }
    return out
  }
  /// 표시가 있는 논문을 열어 그 자리를 보여 준다
  func reveal(_ mark: String) { guard let f = library.files.first(where: { mark.hasPrefix($0.id) }) else { return }; wanted[f.paperId] = mark; open(f.paperId) }
  func reveal(_ e: Evidence) { guard paper(e.paper) != nil else { return }; wantedProof[e.paper] = e; open(e.paper) }

  func set(_ status: Status, _ ids: Set<String>) { attempt { for id in ids { try store.patch(.paper, id, ["status": .string(status.rawValue)]) } } }
  func keep(_ ids: Set<String>, _ on: Bool) { attempt { for id in ids { try store.setKept(id, on) } } }
  func delete(_ kind: Kind, _ ids: Set<String>) {
    guard !ids.isEmpty else { return }
    // 지운 논문의 탭도 닫는다. 라이브러리로 돌아가 거기서 되돌릴 수 있게 한다.
    if kind == .paper { if let t = tab, ids.contains(t) { show(nil) }; tabs.filter(ids.contains).forEach { closeTab($0) }; selection.subtract(ids) }
    mark(kind, ids, .number(now()), libraryUndo); libraryUndo.setActionName(kind == .folder ? "폴더 삭제" : "논문 삭제")
    toast = Toast(text: kind == .folder ? "폴더를 삭제했습니다. 논문은 그대로 있습니다." : "논문 \(ids.count)편을 삭제했습니다.") { [self] in mark(kind, ids, .null, libraryUndo); toast = nil }
  }
  private func mark(_ kind: Kind, _ ids: Set<String>, _ at: JSON, _ undo: UndoManager?) {
    attempt { for id in ids { try store.patch(kind, id, ["deletedAt": at]) } }
    // 되돌리면 다시 실행할 수 있게 반대 일을 또 등록한다
    nonisolated(unsafe) let again = undo
    undo?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.mark(kind, ids, at == .null ? .number(Date().timeIntervalSince1970 * 1000) : .null, again) } }
  }
}
