import AppKit
import PaperKit
import SwiftUI

/// 앱의 창 하나. 위에 탭이 늘어서고, 그 아래에 라이브러리나 논문이 나온다.
struct MainWindow: View {
  @Environment(AppModel.self) private var model
  @AppStorage("sideLibrary") private var sideLibrary = true
  @AppStorage("sidePaper") private var sidePaper = false
  @State private var full = false
  @State private var main = false

  private var reading: Bool { model.desk?.mode == .read }
  var body: some View {
    // 목록 안에서 모델을 읽지 않고 미리 꺼내 넘긴다. SwiftUI는 효과가 도는 동안 목록의 내용을 다른 스레드에서 만들 수 있다.
    let now = model.tab, awake = model.tabs.compactMap { id in model.desks[id].map { (id: id, desk: $0) } }
    Fill(least: CGSize(width: 700, height: 480)) { VStack(spacing: 0) {
      TabStrip(full: full, side: model.tab == nil ? $sideLibrary : $sidePaper).frame(height: Theme.strip)
      ZStack {
        LibraryView(side: $sideLibrary).modifier(Shown(on: model.tab == nil))
        // 한 번 연 탭은 그대로 두어, 돌아왔을 때 읽던 자리와 찾던 말이 남는다
        ForEach(awake, id: \.id) { t in PaperView(id: t.id, desk: t.desk, side: $sidePaper).modifier(Shown(on: now == t.id)).transition(.identity) }
      }
    } }
    .background((reading ? Theme.desk : Theme.bg).ignoresSafeArea()).ignoresSafeArea(.container, edges: .top)
    .background(WindowBridge(full: $full, main: $main))
    .navigationTitle(model.tab.flatMap { model.paper($0)?.title } ?? "Paper Notes")
    .onChange(of: main, initial: true) { model.isFront = main }
    .overlay(alignment: .top) { ToastView().padding(.top, Theme.strip + (model.tab == nil ? 8 : 62)) }
    .modifier(Sheets())
  }
}
/// 보이지 않는 탭은 남겨 두되 누르거나 읽거나 글을 쓸 수 없게 한다
private struct Shown: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View { content.disabled(!on).opacity(on ? 1 : 0).allowsHitTesting(on).accessibilityHidden(!on).zIndex(on ? 1 : 0) }
}

private struct ToastView: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    ZStack { if let t = model.toast {
      HStack(spacing: 12) { Text(t.text); if let u = t.undo { Button("되돌리기") { model.toast = nil; u() }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Theme.blueText) } }
        .font(.row).padding(.horizontal, 18).frame(height: 40).glass().transition(.move(edge: .top).combined(with: .opacity)).id(t.id)
        .task(id: t.id) { AccessibilityNotification.Announcement(t.text).post(); try? await Task.sleep(for: .seconds(t.undo == nil ? 3 : 7)); if !Task.isCancelled, model.toast?.id == t.id { model.toast = nil } }
    } }.animation(.snappy(duration: 0.25), value: model.toast?.id)
  }
}

// MARK: 탭

struct TabStrip: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var still
  let full: Bool
  @Binding var side: Bool
  @State private var opening = false
  @State private var dragged: (id: String, x: CGFloat)?

  var body: some View {
    GeometryReader { g in
      let lead: CGFloat = full ? 10 : 88, room = g.size.width - lead - 34 - 118 - 34 - 20, n = max(1, model.tabs.count), now = model.tab, titles = model.tabs.map { (id: $0, title: model.paper($0)?.title ?? "논문") }, w = min(210, max(104, room / CGFloat(n) - 4))
      HStack(spacing: 4) {
        IconButton("사이드바", "sidebar.leading", keys: "⌃⌘S") { side.toggle() }
        TabItem(title: "라이브러리", icon: "books.vertical", on: model.tab == nil, width: 112) { model.show(nil) }
        ScrollViewReader { scroll in
          ScrollView(.horizontal) {
            HStack(spacing: 4) {
              ForEach(titles, id: \.id) { id, title in
                TabItem(title: title, on: now == id, width: w) { model.show(id) } close: { model.closeTab(id) }
                  .offset(x: dragged?.id == id ? dragged!.x : 0).zIndex(dragged?.id == id ? 1 : 0).id(id)
                  .gesture(DragGesture(minimumDistance: 6).onChanged { move(id, $0.translation.width, w + 4) }.onEnded { _ in withAnimation(.snappy(duration: 0.18)) { dragged = nil } })
                  .contextMenu {
                    Button("탭 닫기") { model.closeTab(id) }
                    Button("다른 탭 모두 닫기") { model.tabs.filter { $0 != id }.forEach { model.closeTab($0) } }.disabled(model.tabs.count < 2)
                    if let l = model.closed.last, model.paper(l) != nil { Button("닫은 탭 다시 열기") { model.reopenTab() } }
                    Divider(); PaperActions(ids: [id])
                  }
              }
            }.padding(.vertical, 6).padding(.horizontal, 2).animation(still ? nil : .snappy(duration: 0.18), value: model.tabs)
              // 제목 막대 자리라서, 탭 위에서는 끌기가 창을 옮기지 않게 한다
              .onHover { over in NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("library") == true }?.isMovable = !over }
          }.scrollIndicators(.never).scrollDisabled(w > 104).frame(maxWidth: CGFloat(model.tabs.count) * (w + 4)).onChange(of: model.tab) { if let t = model.tab { withAnimation { scroll.scrollTo(t) } } }
        }
        IconButton("논문 열기", "plus", keys: "⌘T", on: opening) { opening = true }.popover(isPresented: $opening, arrowEdge: .bottom) { QuickOpen { opening = false } }
        Spacer(minLength: 0)
      }
      .padding(.leading, lead).padding(.trailing, 10).frame(height: g.size.height)
    }
    .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).onTapGesture(count: 2) { NSApp.mainWindow?.performZoom(nil) } }
    .onChange(of: model.asksOpen) { if model.asksOpen { model.asksOpen = false; opening = true } }
  }
  /// 끄는 동안 옆 탭의 자리를 넘으면 자리를 바꾼다
  private func move(_ id: String, _ dx: CGFloat, _ step: CGFloat) {
    guard let i = model.tabs.firstIndex(of: id) else { return }
    if dragged?.id != id { dragged = (id, 0); start = i }
    let to = min(max(0, start + Int((dx / step).rounded())), model.tabs.count - 1)
    if to != i { model.moveTab(id, to: to) }
    dragged = (id, dx - CGFloat(to - start) * step)
  }
  @State private var start = 0
}
struct TabItem: View {
  let title: String
  var icon: String?, on: Bool, width: CGFloat
  let pick: () -> Void
  var close: (() -> Void)?
  @State private var hover = false
  init(title: String, icon: String? = nil, on: Bool, width: CGFloat, pick: @escaping () -> Void, close: (() -> Void)? = nil) { (self.title, self.icon, self.on, self.width, self.pick, self.close) = (title, icon, on, width, pick, close) }
  var body: some View {
    HStack(spacing: 5) {
      if let icon { Image(systemName: icon).font(.system(size: 12, weight: .medium)) }
      Text(title).font(.system(size: 12.5, weight: on ? .semibold : .medium)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: icon == nil ? .leading : .center)
      if let close { IconButton("탭 닫기", "xmark", keys: on ? "⌘W" : "", size: 18, action: close).opacity(on || hover ? 1 : 0) }
    }
    .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.label2)).padding(.leading, icon == nil ? 13 : 8).padding(.trailing, icon == nil ? 5 : 10).frame(width: width, height: 30).contentShape(.capsule)
    .background { if on { Capsule(style: .circular).fill(Theme.thumb).shadow(color: Theme.shadow, radius: 4, y: 1.5).overlay(Capsule(style: .circular).strokeBorder(Theme.separator, lineWidth: 0.5)) } else if hover { Capsule(style: .circular).fill(Theme.fill) } }
    .onTapGesture(perform: pick).onHover { hover = $0 }.help(title)
    .accessibilityElement(children: .combine).accessibilityLabel(title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default, pick).accessibilityAction(named: "닫기") { close?() }
  }
}
/// 라이브러리로 가지 않고 논문을 여는 작은 창
private struct QuickOpen: View {
  @Environment(AppModel.self) private var model
  let done: () -> Void
  @State private var text = ""
  @FocusState private var typing: Bool
  private var found: [Paper] { model.library.papers.filter { p in text.isEmpty || [p.title, p.authors].contains { $0.localizedStandardContains(text) } }.sorted { ($0.openedAt, $0.createdAt) > ($1.openedAt, $1.createdAt) } }
  var body: some View {
    let opened = Set(model.tabs)
    VStack(spacing: 8) {
      SearchField(prompt: "열 논문 찾기", text: $text, focus: $typing, submit: { if let p = found.first { model.open(p.id); done() } })
      ScrollView { LazyVStack(spacing: 1) { ForEach(found.prefix(40)) { p in SideRow(title: p.title, icon: opened.contains(p.id) ? "doc.text.fill" : "doc.text", on: false) { model.open(p.id); done() } trail: { if opened.contains(p.id) { Text("열림") } } } } }.frame(height: min(320, CGFloat(max(1, found.count)) * 33))
      if found.isEmpty { Text("찾은 논문이 없습니다").font(.callout12).foregroundStyle(Theme.label2).padding(.bottom, 8) }
    }.padding(10).frame(width: 340).onAppear { typing = true }
  }
}

// MARK: 창

/// 창의 세 단추를 탭 높이의 가운데에 두고, 전체 화면인지와 앞에 있는지를 알린다
struct WindowBridge: NSViewRepresentable {
  @Binding var full: Bool
  @Binding var main: Bool
  final class Bridge: NSView {
    var change: ((_ full: Bool?, _ main: Bool?) -> Void)?
    /// 메뉴보다 먼저 단축키를 받는다. 메뉴는 펼치기 전까지 예전 상태일 수 있다.
    override func performKeyEquivalent(with e: NSEvent) -> Bool { AppModel.shared.press(e) || super.performKeyEquivalent(with: e) }
    private var tokens: [NSObjectProtocol] = []
    override func viewDidMoveToWindow() {
      let c = NotificationCenter.default; tokens.forEach(c.removeObserver); tokens = []; guard let window else { return }
      window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden; window.styleMask.insert(.fullSizeContentView); window.isMovableByWindowBackground = false
      func on(_ n: Notification.Name, _ o: Any?, _ f: @escaping @MainActor (Bridge) -> Void) { tokens.append(c.addObserver(forName: n, object: o, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { f(self) } } }) }
      on(NSWindow.didBecomeMainNotification, window) { $0.change?(nil, true); $0.lights() }; on(NSWindow.didResignMainNotification, window) { $0.change?(nil, false); $0.lights() }
      on(NSWindow.didEnterFullScreenNotification, window) { $0.change?(true, nil) }; on(NSWindow.willExitFullScreenNotification, window) { $0.change?(false, nil) }; on(NSWindow.didExitFullScreenNotification, window) { $0.lights() }
      on(NSWindow.didResizeNotification, window) { $0.lights() }
      // 제목이나 밝기가 바뀌면 시스템이 단추를 제자리로 돌려놓는다. 자리만 견주므로 자주 불려도 가볍다.
      on(NSWindow.didUpdateNotification, window) { $0.lights() }
      if let b = window.standardWindowButton(.closeButton) { b.postsFrameChangedNotifications = true; on(NSView.frameDidChangeNotification, b) { $0.lights() } }
      lights(); let front = window.isMainWindow; DispatchQueue.main.async { [weak self] in
        // 켜자마자 검색 칸이 골라져 있지 않게 한다
        if let w = self?.window, w.firstResponder is NSText { w.makeFirstResponder(nil) }
        self?.change?(self?.window?.styleMask.contains(.fullScreen), front ? true : nil); self?.lights() }
    }
    /// 제목 막대를 탭 높이로 늘리고 창의 세 단추를 그 가운데에 둔다
    func lights() {
      guard let window, !window.styleMask.contains(.fullScreen), let bar = window.standardWindowButton(.closeButton)?.superview, let box = bar.superview, let frame = box.superview else { return }
      let to = CGRect(x: 0, y: frame.isFlipped ? 0 : frame.bounds.height - Theme.strip, width: frame.bounds.width, height: Theme.strip)
      if box.frame != to { box.frame = to }; if bar.frame.size != to.size { bar.frame = CGRect(origin: .zero, size: to.size) }
      for (i, k) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
        if let b = window.standardWindowButton(k) { let o = NSPoint(x: 18 + CGFloat(i) * 20, y: ((bar.bounds.height - b.frame.height) / 2).rounded()); if b.frame.origin != o { b.setFrameOrigin(o) } }
      }
    }
  }
  func makeNSView(context: Context) -> Bridge { let v = Bridge(); v.change = { f, m in if let f { full = f }; if let m { main = m } }; return v }
  func updateNSView(_ v: Bridge, context: Context) {}
}
