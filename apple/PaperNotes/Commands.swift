import AppKit
import PaperKit
import SwiftUI

extension Desk {
  /// 이 탭에서 누른 단축키. 메뉴는 펼치기 전까지 예전 상태일 수 있어 여기서 먼저 받는다.
  func press(_ e: NSEvent) -> Bool {
    let model = AppModel.shared, typing = NSApp.keyWindow?.firstResponder is NSText; guard model.desk === self, NSApp.keyWindow?.isMainWindow == true else { return false }
    // 글을 쓰는 중이면 되돌리기는 글 칸에 맡긴다
    if e.keyCode == 6, !typing {
      let mods = e.modifierFlags.intersection([.command, .control, .shift, .option])
      if mods == .command, undo.canUndo { undo.undo(); return true }
      if mods == [.command, .shift], undo.canRedo { undo.redo(); return true }
    }
    guard let c = Command.match(e), c.enabled(self) else { return false }
    c.run(self); return true
  }
}

/// 논문 탭에서 하는 일. 메뉴 막대, 단축키, 도움말의 단축키 표가 모두 이 목록을 본다.
@MainActor enum Command: String, CaseIterable, Identifiable {
  case read, note, links, digest, panel, summary, ask, original, translation, both, zoomIn, zoomOut, actual, fit
  case find, next, previous
  case back, forward, before, after, page
  case key, method, result, question, underline, memo, stick, erase

  nonisolated var id: String { rawValue }
  struct Key { var symbol: KeyEquivalent, mods: EventModifiers, code: UInt16, label: String }
  static let view: [Command] = [.read, .note, .links, .digest], pdf: [Command] = [.original, .translation, .both], zoom: [Command] = [.zoomIn, .zoomOut, .actual, .fit], finds: [Command] = [.find, .next, .previous], moves: [Command] = [.back, .forward], pages: [Command] = [.before, .after, .page], marks: [Command] = [.key, .method, .result, .question, .underline], memos: [Command] = [.memo, .stick]
  /// 도움말의 단축키 표에 쓰는 묶음
  static let groups: [(String, [Command])] = [("보기", view + [.panel, .summary, .ask] + pdf + zoom), ("이동", moves + [.page]), ("찾기", finds), ("표시", marks + memos + [.erase])]

  func title(_ d: Desk? = nil) -> String {
    switch self {
    case .read: "읽기"; case .note: "핵심 노트"; case .links: "연결"; case .digest: "AI 요약"; case .panel: d?.showsNote == true ? "옆 패널 가리기" : "옆 패널 보기"; case .summary: "옆에서 AI 요약 보기"; case .ask: "AI에 묻기"; case .original: "원문"; case .translation: "번역"; case .both: "원문과 번역 나란히"
    case .zoomIn: "확대"; case .zoomOut: "축소"; case .actual: "실제 크기"; case .fit: "창에 맞추기"; case .find: "본문에서 찾기…"; case .next: "다음 찾기"; case .previous: "이전 찾기"
    case .back: "뒤로"; case .forward: "앞으로"; case .before: "이전 쪽"; case .after: "다음 쪽"; case .page: "쪽으로 이동…"
    case .key: Pen.key.name; case .method: Pen.method.name; case .result: Pen.result.name; case .question: Pen.question.name; case .underline: "밑줄"; case .memo: "칠하고 메모 쓰기"; case .stick: "이 쪽에 메모 붙이기"; case .erase: "표시 지우기"
    }
  }
  /// code는 자판에서의 자리다. 한글 자판에서도 같은 단축키가 듣게 한다.
  var shortcut: Key? {
    switch self {
    case .read: Key(symbol: "1", mods: .command, code: 18, label: "⌘1"); case .note: Key(symbol: "2", mods: .command, code: 19, label: "⌘2"); case .links: Key(symbol: "3", mods: .command, code: 20, label: "⌘3"); case .digest: Key(symbol: "4", mods: .command, code: 21, label: "⌘4")
    case .panel: Key(symbol: "n", mods: [.option, .command], code: 45, label: "⌥⌘N")
    case .summary: Key(symbol: "s", mods: [.option, .command], code: 1, label: "⌥⌘S")
    case .ask: Key(symbol: "a", mods: [.option, .command], code: 0, label: "⌥⌘A")
    case .original: Key(symbol: "1", mods: [.option, .command], code: 18, label: "⌥⌘1"); case .translation: Key(symbol: "2", mods: [.option, .command], code: 19, label: "⌥⌘2"); case .both: Key(symbol: "3", mods: [.option, .command], code: 20, label: "⌥⌘3")
    case .zoomIn: Key(symbol: "+", mods: .command, code: 24, label: "⌘+"); case .zoomOut: Key(symbol: "-", mods: .command, code: 27, label: "⌘-"); case .actual: Key(symbol: "0", mods: .command, code: 29, label: "⌘0"); case .fit: Key(symbol: "9", mods: .command, code: 25, label: "⌘9")
    case .find: Key(symbol: "f", mods: .command, code: 3, label: "⌘F"); case .next: Key(symbol: "g", mods: .command, code: 5, label: "⌘G"); case .previous: Key(symbol: "g", mods: [.shift, .command], code: 5, label: "⇧⌘G")
    case .back: Key(symbol: "[", mods: .command, code: 33, label: "⌘["); case .forward: Key(symbol: "]", mods: .command, code: 30, label: "⌘]"); case .page: Key(symbol: "g", mods: [.option, .command], code: 5, label: "⌥⌘G"); case .before, .after: nil
    case .key: Key(symbol: "1", mods: .control, code: 18, label: "⌃1"); case .method: Key(symbol: "2", mods: .control, code: 19, label: "⌃2"); case .result: Key(symbol: "3", mods: .control, code: 20, label: "⌃3"); case .question: Key(symbol: "4", mods: .control, code: 21, label: "⌃4")
    case .underline: Key(symbol: "u", mods: [.control, .command], code: 32, label: "⌃⌘U"); case .memo: Key(symbol: "n", mods: [.control, .command], code: 45, label: "⌃⌘N"); case .stick: Key(symbol: "m", mods: [.control, .command], code: 46, label: "⌃⌘M"); case .erase: Key(symbol: .delete, mods: [.control, .command], code: 51, label: "⌃⌘⌫")
    }
  }
  func enabled(_ d: Desk?) -> Bool {
    guard let d else { return false }
    let r = d.active
    return switch self {
    case .read, .note, .links, .digest, .panel, .summary, .ask, .find: true
    case .original: d.has(.en); case .translation: d.has(.ko); case .both: d.has(.en) && d.has(.ko)
    case .zoomIn, .zoomOut, .actual, .fit, .page: r != nil
    case .next, .previous: !(r?.hits.isEmpty ?? true)
    case .back: d.canGoBack; case .forward: d.canGoForward
    case .before: (r?.page ?? 0) > 0; case .after: r.map { $0.page + 1 < $0.count } ?? false
    case .key, .method, .result, .question, .underline, .memo: r?.canPaint ?? false
    case .stick: r?.canStick ?? false
    case .erase: d.row(d.current) != nil
    }
  }
  func run(_ d: Desk) {
    let r = d.active
    switch self {
    case .read: d.mode = .read; case .note: d.mode = .note; case .links: d.mode = .links; case .digest: d.mode = .summary; case .panel: d.showsNote.toggle()
    case .summary: if d.mode != .read { d.mode = .read }; d.panel = .summary; d.showsNote = true
    case .ask: d.ask(about: r?.selected)
    case .original: d.pick?(.en); case .translation: d.pick?(.ko); case .both: d.sideBySide()
    case .zoomIn: r?.zoom(1.2); case .zoomOut: r?.zoom(1 / 1.2); case .actual: r?.zoom(nil); case .fit: r?.fit()
    case .find: d.find(); case .next: r?.step(1); case .previous: r?.step(-1)
    case .back: d.back(); case .forward: d.forward(); case .before: d.turn(-1); case .after: d.turn(1); case .page: d.asksPage = true
    case .key: r?.paint(.key); case .method: r?.paint(.method); case .result: r?.paint(.result); case .question: r?.paint(.question); case .underline: r?.paint(.underline); case .memo: r?.paint(.key, memo: true)
    case .stick: d.mode = .read; r?.stick()
    case .erase: if let c = d.current { r?.close(); d.editor.erase(c); d.current = nil }
    }
  }
  static func match(_ e: NSEvent) -> Command? {
    let m = e.modifierFlags; var mods: EventModifiers = []
    if m.contains(.command) { mods.insert(.command) }; if m.contains(.control) { mods.insert(.control) }; if m.contains(.option) { mods.insert(.option) }; if m.contains(.shift) { mods.insert(.shift) }
    // ⌘+는 ⇧ 없이 눌러도, 함께 눌러도 된다
    if e.keyCode == 24, mods == [.command, .shift] { return .zoomIn }
    return allCases.first { $0.shortcut.map { $0.code == e.keyCode && $0.mods == mods } ?? false }
  }
}
/// 명령 하나를 메뉴 항목으로. 내용이 View라야 앞에 있는 창이 바뀔 때 다시 그려진다.
struct CommandItems: View {
  let model: AppModel, list: [Command]
  init(_ model: AppModel, _ list: [Command]) { (self.model, self.list) = (model, list) }
  var body: some View {
    let d = model.frontDesk
    ForEach(list) { c in Button(c.title(d)) { if let d = model.frontDesk { c.run(d) } }.keyboardShortcut(c.shortcut.map { KeyboardShortcut($0.symbol, modifiers: $0.mods) }).disabled(!c.enabled(d)) }
  }
}

struct AppCommands: Commands {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow
  private func library(_ then: () -> Void = {}) { openWindow(id: "library"); model.show(nil); then() }

  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button("PDF 추가…") { openWindow(id: "library"); model.sheet = .add(folder: model.tab == nil ? model.shownFolder : nil) }.keyboardShortcut("o")
      Button("논문 열기…") { openWindow(id: "library"); model.asksOpen = true }.keyboardShortcut("t")
      Button("새 폴더…") { library { model.sheet = .folder(nil) } }.keyboardShortcut("n", modifiers: [.command, .shift])
      Divider(); CloseItems(model: model)
    }
    Group { CommandGroup(replacing: .saveItem) {}; CommandGroup(replacing: .undoRedo) { UndoItems(model: model) }; CommandGroup(replacing: .importExport) { ExportMenu(model: model) }; CommandGroup(replacing: .printItem) { PrintItem(model: model) } }
    CommandGroup(after: .textEditing) { CommandItems(model, Command.finds) }
    CommandGroup(replacing: .sidebar) { SideItem(model: model); CommandItems(model, [.panel, .summary, .ask]); Divider(); CommandItems(model, Command.view); Divider(); CommandItems(model, Command.pdf); Divider(); CommandItems(model, Command.zoom); Divider() }
    CommandMenu("이동") { CommandItems(model, Command.moves); Divider(); CommandItems(model, Command.pages); Divider(); Button("전체 그래프") { library { model.showsGraph = true } }.keyboardShortcut("g", modifiers: [.shift, .command, .option]) }
    CommandMenu("표시") { CommandItems(model, Command.marks); Divider(); CommandItems(model, Command.memos); Divider(); CommandItems(model, [.erase]) }
    CommandMenu("논문") { PaperMenu(model: model) }
    CommandGroup(before: .windowArrangement) { Button("라이브러리") { library() }.keyboardShortcut("l", modifiers: [.command, .shift]); TabItems(model: model) }
    CommandGroup(replacing: .help) { Button("키보드 단축키") { openWindow(id: "shortcuts") }.keyboardShortcut("/") }
  }
}
private struct CloseItems: View {
  let model: AppModel
  var body: some View {
    Button(model.isFront && model.tab != nil ? "탭 닫기" : "창 닫기") { model.closeFront() }.keyboardShortcut("w")
    if model.isFront && model.tab != nil { Button("창 닫기") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w", modifiers: [.command, .shift]) }
    Button("닫은 탭 다시 열기") { model.reopenTab() }.keyboardShortcut("t", modifiers: [.command, .shift]).disabled(!model.closed.contains { model.paper($0) != nil })
  }
}
private struct UndoItems: View {
  let model: AppModel
  var body: some View {
    let s = model.undoState
    Button(s.undo ?? "실행 취소") { model.undoNow.undo() }.keyboardShortcut("z").disabled(s.undo == nil)
    Button(s.redo ?? "다시 실행") { model.undoNow.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(s.redo == nil)
  }
}
private struct SideItem: View {
  let model: AppModel
  @AppStorage("sideLibrary") private var library = true
  @AppStorage("sidePaper") private var paper = false
  var body: some View { Button((model.tab == nil ? library : paper) ? "사이드바 가리기" : "사이드바 보기") { model.toggleSide() }.keyboardShortcut("s", modifiers: [.control, .command]).disabled(!model.isFront) }
}
private struct TabItems: View {
  let model: AppModel
  var body: some View {
    Group { Button("다음 탭") { model.stepTab(1) }.keyboardShortcut(.tab, modifiers: .control); Button("이전 탭") { model.stepTab(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift]) }.disabled(!model.isFront || model.tabs.isEmpty)
    Divider()
    ForEach(model.tabs, id: \.self) { id in Toggle(GraphBoard.short(model.paper(id)?.title ?? "논문"), isOn: Binding(get: { model.tab == id }, set: { _ in model.show(id) })) }
    if !model.tabs.isEmpty { Divider() }
  }
}
private struct ExportMenu: View {
  let model: AppModel
  var body: some View {
    let d = model.frontDesk
    Menu("내보내기") { ExportButtons(desk: d, title: d.flatMap { model.paper($0.paper)?.title } ?? "") }.disabled(d == nil)
  }
}
private struct PrintItem: View {
  let model: AppModel
  var body: some View { Button("PDF 프린트…") { model.frontDesk?.print() }.keyboardShortcut("p").disabled(model.frontDesk == nil) }
}
private struct PaperMenu: View {
  let model: AppModel
  var body: some View { PaperActions(ids: model.picked, shortcuts: true).environment(model).disabled(model.picked.isEmpty) }
}

/// 도움말 메뉴에서 여는 단축키 표
struct ShortcutsWindow: View {
  private let library: [(String, String)] = [("PDF 추가", "⌘O"), ("새 폴더", "⇧⌘N"), ("전체 그래프", "⌥⇧⌘G"), ("논문 정보 편집", "⌘I"), ("연결 추가", "⌘K"), ("고른 논문 삭제", "⌘⌫"), ("PDF 프린트", "⌘P"), ("사이드바", "⌃⌘S"), ("설정", "⌘,"), ("실행 취소, 다시 실행", "⌘Z, ⇧⌘Z")]
  private let tabs: [(String, String)] = [("논문 열기", "⌘T"), ("라이브러리", "⇧⌘L"), ("다음 탭, 이전 탭", "⌃⇥, ⌃⇧⇥"), ("탭 닫기", "⌘W"), ("닫은 탭 다시 열기", "⇧⌘T")]
  var body: some View {
    ScrollView {
      HStack(alignment: .top, spacing: 44) {
        VStack(alignment: .leading, spacing: 22) { table("탭", tabs); table("앱과 라이브러리", library); part(1); part(2) }
        VStack(alignment: .leading, spacing: 22) { part(0); part(3) }
      }.padding(28)
    }.frame(minWidth: 640, idealWidth: 680, minHeight: 420, idealHeight: 560)
  }
  private func part(_ k: Int) -> some View { let g = Command.groups[k]; return table(g.0, g.1.compactMap { c in c.shortcut.map { (c.title().replacing("…", with: ""), $0.label) } }) }
  private func table(_ title: String, _ rows: [(String, String)]) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(title).font(.headline).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
      ForEach(rows, id: \.0) { r in HStack { Text(r.0); Spacer(minLength: 24); Text(r.1).foregroundStyle(.secondary).monospacedDigit() }.accessibilityElement(children: .combine) }
    }.frame(width: 270)
  }
}
