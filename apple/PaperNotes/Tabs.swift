import AppKit
import PaperKit
import SwiftUI

/// 탭을 열고 닫고 오가는 일
extension AppModel {
  /// 지금 보는 논문의 화면
  var desk: Desk? { tab.flatMap { desks[$0] } }
  /// 메뉴 막대가 다룰 화면과 논문들
  var frontDesk: Desk? { isFront ? desk : nil }
  var picked: Set<String> { isFront ? tab.map { [$0] } ?? selection : [] }
  /// 되돌리기는 탭마다 따로다. 다른 논문에서 한 일이 모르는 사이에 되돌려지지 않게 한다.
  var undo: UndoManager { desk?.undo ?? libraryUndo }

  func toggleSide() { let k = tab == nil ? "sideLibrary" : "sidePaper"; UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: k), forKey: k) }
  func stepTab(_ by: Int) { let all: [String?] = [nil] + tabs; if let i = all.firstIndex(of: tab) { show(all[(i + by + all.count) % all.count]) } }
  /// ⌘W: 보던 탭을 닫는다. 라이브러리나 다른 창이면 그 창을 닫는다.
  func closeFront() { if isFront, let tab { closeTab(tab) } else { NSApp.keyWindow?.performClose(nil) } }

  /// 켜짐과 꺼짐이 바뀌는 메뉴의 단축키. 메뉴는 펼치기 전까지 예전 상태일 수 있어 창에서 먼저 받는다.
  /// 글쇠는 자리로 견주어 한글 자판에서도 듣게 한다.
  func press(_ e: NSEvent) -> Bool {
    if desk?.press(e) == true { return true }
    let typing = NSApp.keyWindow?.firstResponder is NSText, one = picked.count == 1 ? picked.first : nil
    switch (e.keyCode, e.modifierFlags.intersection([.command, .control, .shift, .option])) {
    case (17, [.command, .shift]): reopenTab()
    case (48, .control): stepTab(1)
    case (48, [.control, .shift]): stepTab(-1)
    case (1, [.control, .command]): toggleSide()
    case (35, .command): guard let desk else { return false }; desk.print()
    case (34, .command): guard let one else { return false }; sheet = .info(one)
    case (40, .command): guard let one, library.papers.count > 1 else { return false }; sheet = .link(nil, paper: one)
    case (6, .command) where !typing && libraryUndo.canUndo && tab == nil: libraryUndo.undo()
    case (6, [.command, .shift]) where !typing && libraryUndo.canRedo && tab == nil: libraryUndo.redo()
    case (51, .command) where !typing && tab == nil && !picked.isEmpty: delete(.paper, picked)
    default: return false
    }
    return true
  }
}
