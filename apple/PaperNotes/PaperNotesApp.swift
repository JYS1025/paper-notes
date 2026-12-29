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
    NSWindow.allowsAutomaticWindowTabbing = false
    AppModel.shared.start()
    #if DEBUG
    TestHook.start()
    #endif
  }
}
