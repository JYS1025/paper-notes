import AppKit
import PaperKit
import SwiftUI
import WebKit

/// AI가 답에 넣은 그림. 눌러 보고 움직여 볼 수 있다.
struct VisualCard: View, Equatable {
  let name: String, html: String, open: Bool, done: Bool, fixable: Bool
  /// 그림에 오류가 났을 때 고쳐 달라고 한다
  var fix: ((String) -> Void)? = nil
  @State private var height: CGFloat = 0
  @State private var error = ""
  @State private var large = false
  #if DEBUG
  /// 시험에서 마지막 그림을 크게 연다
  static let enlarge = Notification.Name("visual.enlarge")
  #endif
  nonisolated static func == (a: Self, b: Self) -> Bool { a.name == b.name && a.open == b.open && a.done == b.done && (a.open || a.html == b.html) && a.fixable == b.fixable }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.label2).lineLimit(2); Spacer(minLength: 4)
        if !open { IconButton("크게 보기", "arrow.up.left.and.arrow.down.right", size: 24) { large = true } }
      }.padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5)
      Divider()
      if open {
        Group { if done { Text("그림을 다 받지 못했습니다") } else { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("그림을 그리고 있습니다") } } }.foregroundStyle(Theme.label2).padding(12)
      } else {
        WebBox(html: html, height: $height, error: $error).frame(height: max(height, 40))
        if !error.isEmpty {
          HStack(spacing: 8) { Text("그림의 일부가 움직이지 않습니다").font(.callout12).foregroundStyle(Theme.label2); Spacer(minLength: 4); if let fix { Button("고쳐 달라고 하기") { fix(error) }.buttonStyle(CapsuleStyle()) } }.padding(.horizontal, 12).padding(.bottom, 10)
        }
      }
    }
    .background(Theme.bg, in: .rect(cornerRadius: 12)).clipShape(.rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.separator))
    .sheet(isPresented: $large) { LargeVisual(name: name, html: html) }
    #if DEBUG
    .onReceive(NotificationCenter.default.publisher(for: Self.enlarge)) { _ in if fixable { large = true } }
    #endif
  }
}
/// 그림을 넓게 본다
private struct LargeVisual: View {
  @Environment(\.dismiss) private var dismiss
  let name: String, html: String
  @State private var height: CGFloat = 0
  @State private var error = ""
  var body: some View {
    let size = NSApp.mainWindow?.frame.size ?? CGSize(width: 1100, height: 760)
    VStack(spacing: 0) {
      HStack { Text(name).font(.title3); Spacer(); Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction) }.padding(.horizontal, 16).padding(.vertical, 11)
      Divider()
      ScrollView { WebBox(html: html, height: $height, error: $error, zoom: 1.25).frame(height: max(height, 40)) }
    }.frame(width: min(max(size.width - 120, 560), 1000), height: min(max(size.height - 120, 380), max(height, 200) + 48)).background(Theme.bg)
  }
}

/// 그림이 도는 틀. 앱의 자료와 네트워크에 닿지 못하고, 높이와 오류만 밖으로 알린다.
private struct WebBox: NSViewRepresentable {
  let html: String
  @Binding var height: CGFloat
  @Binding var error: String
  var zoom: CGFloat = 1

  func makeCoordinator() -> Keeper { Keeper() }
  func makeNSView(context: Context) -> Web {
    let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); c.preferences.javaScriptCanOpenWindowsAutomatically = false; c.suppressesIncrementalRendering = true
    c.userContentController.add(Ear(context.coordinator), name: "visual")
    let v = Web(frame: .zero, configuration: c); v.navigationDelegate = context.coordinator; v.allowsBackForwardNavigationGestures = false; v.allowsMagnification = false; v.allowsLinkPreview = false; v.underPageBackgroundColor = NSColor(Theme.bg); v.pageZoom = zoom; v.setAccessibilityLabel("그림")
    return v
  }
  func updateNSView(_ v: Web, context: Context) {
    let k = context.coordinator; k.told = { h, e in if let h, abs(h * zoom - height) > 0.5 { height = min(h * zoom, 2400) }; if let e, error.isEmpty { error = e } }
    guard k.html != html else { return }; k.html = html; k.load(into: v)
  }
  static func dismantleNSView(_ v: Web, coordinator: Keeper) { v.stopLoading(); v.configuration.userContentController.removeAllScriptMessageHandlers(); v.navigationDelegate = nil }

  @MainActor final class Keeper: NSObject, WKNavigationDelegate {
    var html: String?, told: (CGFloat?, String?) -> Void = { _, _ in }
    private var loading = false
    /// 모든 주소를 막는 규칙. 그림의 틀에 적은 규칙과 겹쳐서 한 번 더 막는다.
    private static var wall: WKContentRuleList?
    func load(into v: Web) {
      let text = html ?? ""
      Task {
        if Self.wall == nil { Self.wall = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "visual", encodedContentRuleList: #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#) }
        guard let wall = Self.wall, html == text else { if Self.wall == nil { told(nil, "틀을 만들지 못했습니다") }; return }
        v.configuration.userContentController.removeAllContentRuleLists(); v.configuration.userContentController.add(wall); loading = true; v.loadHTMLString(Visual.page(text), baseURL: nil)
      }
    }
    // 처음 한 번 말고는 어디로도 가지 않는다
    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy { if loading, a.request.url?.absoluteString == "about:blank" { loading = false; return .allow }; return .cancel }
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) { told(nil, "그림이 멈췄습니다") }
    func heard(_ m: WKScriptMessage) { guard let d = m.body as? [String: Any] else { return }; told((d["height"] as? NSNumber).map { CGFloat($0.doubleValue) }, d["error"] as? String) }
  }
  /// WebKit은 듣는 쪽을 붙잡고 놓지 않으므로 사이에 하나를 둔다
  final class Ear: NSObject, WKScriptMessageHandler {
    weak var to: Keeper?; init(_ k: Keeper) { to = k }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { to?.heard(m) }
  }
}
/// 그림 위에서 굴려도 대화가 스크롤되게 넘긴다
final class Web: WKWebView {
  override func scrollWheel(with e: NSEvent) { nextResponder?.scrollWheel(with: e) }
  override func willOpenMenu(_ menu: NSMenu, with e: NSEvent) { menu.removeAllItems() }
}
