import PaperKit
import SwiftUI

@main struct PaperNotesApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @Environment(\.scenePhase) private var phase
  private let model = AppModel.shared

  var body: some Scene {
    Window("Paper Notes", id: "library") { MainWindow().environment(model) }
      .windowStyle(.hiddenTitleBar).defaultSize(width: 1280, height: 860)
      .commands { AppCommands(model: model) }
      .onChange(of: phase, initial: true) { model.sync.isActive = phase != .background }
    Window("키보드 단축키", id: "shortcuts") { ShortcutsWindow() }.windowResizability(.contentMinSize).defaultSize(width: 680, height: 600).commandsRemoved().restorationBehavior(.disabled)
    Settings { SettingsView().environment(model) }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationWillTerminate(_ n: Notification) { ClaudeCode.stopAll() }
  /// Finder의 '다음으로 열기'와 Dock 아이콘에 끌어다 놓은 PDF
  func application(_ app: NSApplication, open urls: [URL]) { AppModel.shared.add(urls, open: urls.count == 1) }
  /// 창을 닫아도 동기화는 이어진다. Dock 아이콘을 누르면 창이 다시 열린다.
  func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
  func applicationDidFinishLaunching(_ n: Notification) {
    NSWindow.allowsAutomaticWindowTabbing = false; KeyLoop.install()
    AppModel.shared.start()
    #if DEBUG
    TestHook.start()
    #endif
  }
}

/// 글 칸에 들어가고 나올 때 macOS가 창 안의 누를 수 있는 것을 모두 위치순으로 다시 세운다. 표시와 대화가 많으면 이 일에 화면이 수백 ms 멈춘다.
/// - Return으로 나올 때: Tab으로 옮겨 갈 차례를 정하는 일이다. Tab을 누르면 그때 다시 정하므로, 주 창에서 Return을 눌렀을 때는 건너뛴다.
/// - 들어갈 때: 암호를 채워 줄 칸인지 둘레를 보고 짐작하는 일이다. 로그인 칸에는 쓰임새(textContentType)를 적어 두었으므로 짐작은 끈다.
@MainActor enum KeyLoop {
  static func install() {
    UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicControllerEnabled": false])
    let name = #selector(NSWindow.recalculateKeyViewLoop); typealias Work = @convention(c) (NSWindow, Selector) -> Void
    guard let m = class_getInstanceMethod(NSWindow.self, name) else { return }
    let work = unsafeBitCast(method_getImplementation(m), to: Work.self)
    let quick: @convention(block) (NSWindow) -> Void = { w in MainActor.assumeIsolated { if !canWait(w) { work(w, name) } } }
    method_setImplementation(m, imp_implementationWithBlock(quick))
  }
  private static func canWait(_ w: NSWindow) -> Bool {
    guard w.identifier?.rawValue.hasPrefix("library") == true, (w.firstResponder as? NSTextView)?.isFieldEditor == true, let e = NSApp.currentEvent, e.type == .keyDown else { return false }
    return e.keyCode == 36 || e.keyCode == 76
  }
}
