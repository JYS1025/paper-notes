import AppKit
import PaperKit
import SwiftUI

/// 색과 크기의 기준값. 웹 앱의 src/ui/tokens.css와 같다.
enum Theme {
  static func dynamic(_ light: String, _ dark: String, _ a: Double = 1, _ b: Double = 1) -> Color {
    Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark, alpha: b) : NSColor(hex: light, alpha: a) })
  }
  static let blue = dynamic("#0070e0", "#0a84ff"), blueText = dynamic("#0064d2", "#5eb0ff"), red = dynamic("#d70015", "#ff6961")
  static let label2 = dynamic("#3c3c43", "#ebebf5", 0.8, 0.72), label3 = dynamic("#3c3c43", "#ebebf5", 0.6, 0.55), separator = dynamic("#3c3c43", "#545458", 0.21, 0.6)
  static let fill = dynamic("#787880", "#787880", 0.14, 0.36), fill2 = dynamic("#787880", "#787880", 0.24, 0.48)
  static let bg = dynamic("#ffffff", "#1c1c1e"), bg2 = dynamic("#f2f2f7", "#2c2c2e"), desk = dynamic("#e9e9ee", "#141416"), thumb = dynamic("#ffffff", "#636366")
  static let glass = dynamic("#fafafc", "#2a2a2d", 0.55, 0.55), edge = dynamic("#ffffff", "#ffffff", 0.8, 0.14), shadow = dynamic("#000000", "#000000", 0.12, 0.5)
  /// 노트에서 칠한 대목의 바탕. 어두운 화면에서는 글이 읽히게 짙은 색을 쓴다.
  static func ink(_ m: Mark) -> Color { switch m.pen { case .key: dynamic("#ffe066", "#7a6200"); case .method: dynamic("#a8e6a1", "#245c2a"); case .result: dynamic("#a7d3ff", "#1d4b78"); case .question: dynamic("#ffb3cc", "#7a2a48"); default: Color(hex: m.color).opacity(0.5) } }
  static let strip: CGFloat = 44, bar: CGFloat = 54, gap: CGFloat = 8, round: CGFloat = 18
}
extension Font {
  static let title1 = Font.system(size: 22, weight: .bold), title2 = Font.system(size: 17, weight: .bold), title3 = Font.system(size: 15, weight: .semibold), row = Font.system(size: 13), sub = Font.system(size: 11), callout12 = Font.system(size: 12)
}

/// 떠 있는 유리판. 내용 위에 뜨는 조작부에만 쓴다.
struct Glass<S: InsettableShape>: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var solid
  let shape: S, lifted: Bool
  func body(content: Content) -> some View {
    content
      .background { if solid { shape.fill(Theme.bg2) } else { shape.fill(.regularMaterial).overlay(shape.fill(Theme.glass)) } }
      .clipShape(shape)
      .overlay { shape.strokeBorder(Theme.edge, lineWidth: 0.5).allowsHitTesting(false) }
      .background { shape.stroke(Theme.separator, lineWidth: 1).shadow(color: lifted ? Theme.shadow : .clear, radius: 11, y: 5) }
  }
}
extension View {
  func glass(_ shape: some InsettableShape = Capsule(style: .circular), lifted: Bool = true) -> some View { modifier(Glass(shape: shape, lifted: lifted)) }
}

/// 둥근 아이콘 단추
struct IconButton: View {
  let name: String, icon: String
  var keys = "", on = false, size: CGFloat = 28
  let action: () -> Void
  init(_ name: String, _ icon: String, keys: String = "", on: Bool = false, size: CGFloat = 28, action: @escaping () -> Void) { (self.name, self.icon, self.keys, self.on, self.size, self.action) = (name, icon, keys, on, size, action) }
  var body: some View {
    Button(action: action) { Image(systemName: icon).font(.system(size: size * 0.5, weight: .medium)).frame(width: size, height: size) }
      .buttonStyle(RoundStyle(on: on, shape: Circle())).help(keys.isEmpty ? name : "\(name) (\(keys))").accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
  }
}
/// 마우스를 올리면 옅게 채워지는 단추 모양
struct RoundStyle<S: Shape>: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  @State private var hover = false
  var on = false, tinted = true
  let shape: S
  func makeBody(configuration c: Configuration) -> some View {
    c.label.foregroundStyle(on && tinted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).contentShape(shape)
      .background(on ? (tinted ? Theme.blue : Theme.fill2) : c.isPressed ? Theme.fill2 : hover && enabled ? Theme.fill : .clear, in: shape).opacity(enabled ? 1 : 0.32).onHover { hover = $0 }
  }
}
/// 글이 든 둥근 단추. prime은 화면에 하나만 둔다.
struct CapsuleStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  @State private var hover = false
  var prime = false
  func makeBody(configuration c: Configuration) -> some View {
    c.label.font(.system(size: 13, weight: .medium)).padding(.horizontal, 14).frame(height: 28).foregroundStyle(prime ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
      .background(prime ? Theme.blue : hover || c.isPressed ? Theme.fill2 : Theme.fill, in: .capsule).brightness(prime && (hover || c.isPressed) ? 0.05 : 0).opacity(enabled ? 1 : 0.4).contentShape(.capsule).onHover { hover = $0 }
  }
}
/// 알약 모양의 보기 전환
struct Pill<T: Hashable>: View {
  @Environment(\.accessibilityReduceMotion) private var still
  @Namespace private var space
  let label: String, options: [(T, String)]
  @Binding var value: T
  var floating = false, wide = false
  /// 흰 알약이 놓인 곳. 움직임 효과는 여기에만 건다. 값을 바꾸는 일까지 효과로 감싸면 화면 전체가 효과에 묶인다.
  @State private var thumb: T?
  var body: some View {
    let on = value, at = thumb ?? value
    HStack(spacing: 0) {
      ForEach(options, id: \.0) { v, name in
        Button { value = v } label: {
          Text(name).font(.system(size: 13, weight: on == v ? .semibold : .medium)).lineLimit(1).fixedSize().padding(.horizontal, wide ? 6 : 14).frame(height: 24).frame(maxWidth: wide ? .infinity : nil).contentShape(.capsule)
            .background { if at == v { Capsule(style: .circular).fill(Theme.thumb).shadow(color: .black.opacity(0.18), radius: 2, y: 1).matchedGeometryEffect(id: "on", in: space) } }
        }.buttonStyle(.plain)
      }
    }
    .padding(2).background { if !floating { Capsule(style: .circular).fill(Theme.fill) } }.modifier(Lifted(on: floating))
    .onChange(of: value, initial: true) { was, now in if thumb == nil { thumb = now } else { withAnimation(still ? nil : .snappy(duration: 0.22)) { thumb = now } } }
    .accessibilityRepresentation { Picker(label, selection: $value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } } }
  }
  private struct Lifted: ViewModifier { let on: Bool; func body(content: Content) -> some View { if on { content.glass() } else { content } } }
}
/// 둥근 검색 칸
struct SearchField: View {
  let prompt: String
  @Binding var text: String
  var focus: FocusState<Bool>.Binding
  var submit: () -> Void = {}, cancel: () -> Void = {}
  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.label2)
      TextField(prompt, text: $text).textFieldStyle(.plain).font(.row).focused(focus).onSubmit(submit).onExitCommand { if text.isEmpty { focus.wrappedValue = false } else { text = "" }; cancel() }
      if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.label3) }.buttonStyle(.plain).accessibilityLabel("지우기") }
    }
    .padding(.horizontal, 10).frame(height: 28).background(Theme.fill, in: .capsule).overlay { Capsule(style: .circular).strokeBorder(Theme.blue.opacity(focus.wrappedValue ? 0.55 : 0), lineWidth: 3) }
  }
}
/// 사이드바의 한 줄
struct SideRow<Trail: View>: View {
  let title: String
  var icon: String?, on = false, indent: CGFloat = 0, lines = 1, target = false
  let action: () -> Void
  @ViewBuilder var trail: Trail
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      HStack(alignment: lines == 1 ? .center : .firstTextBaseline, spacing: 8) {
        if let icon { Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(target ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.blueText)).frame(width: 20) }
        Text(title).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(lines).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        trail.font(.row).foregroundStyle(target ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.label3)).monospacedDigit()
      }
      .padding(.leading, 8 + indent).padding(.trailing, 8).padding(.vertical, lines == 1 ? 0 : 6).frame(minHeight: lines == 1 ? 32 : 28).contentShape(.rect(cornerRadius: 8))
      .foregroundStyle(target ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).background(target ? Theme.blue : on ? Theme.fill2 : hover ? Theme.fill : .clear, in: .rect(cornerRadius: 8))
    }.buttonStyle(.plain).onHover { hover = $0 }.help(title).accessibilityAddTraits(on ? .isSelected : [])
  }
}
/// 마우스가 잠깐 머물렀을 때만 켠다. 스크롤로 스쳐 가는 줄마다 화면을 고치면 스크롤이 끊긴다.
private struct Resting: ViewModifier {
  @Binding var on: Bool
  @State private var wait: Task<Void, Never>?
  func body(content: Content) -> some View {
    content.onHover { over in
      wait?.cancel(); if over { wait = Task { try? await Task.sleep(for: .milliseconds(80)); if !Task.isCancelled { on = true } } } else { wait = nil; if on { on = false } }
    }
  }
}
extension View { func onRest(_ on: Binding<Bool>) -> some View { modifier(Resting(on: on)) } }

/// 주어진 자리를 그대로 채우고, 안의 크기는 재지 않는다.
/// 이것이 없으면 작은 것 하나가 바뀔 때마다 SwiftUI가 창의 최소 크기를 구하려고 모든 화면을 다시 재서 스크롤이 끊긴다.
struct Fill: Layout {
  var least = CGSize.zero
  func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { CGSize(width: max(least.width, p.width ?? least.width), height: max(least.height, p.height ?? least.height)) }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { for v in subviews { v.place(at: b.origin, proposal: ProposedViewSize(b.size)) } }
  func explicitAlignment(of guide: HorizontalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
  func explicitAlignment(of guide: VerticalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}
/// 떠 있는 옆판. 왼쪽 사이드바와 오른쪽 노트가 함께 쓴다. 안쪽 가장자리를 끌면 폭이 바뀐다.
struct SidePanel<Content: View>: View {
  let edge: HorizontalEdge
  @Binding var width: Double
  let range: ClosedRange<Double>
  @ViewBuilder let content: Content
  @State private var from: Double?
  var body: some View {
    Fill { content }.frame(width: width).glass(RoundedRectangle(cornerRadius: Theme.round, style: .continuous))
      .overlay(alignment: edge == .leading ? .trailing : .leading) {
        Color.clear.frame(width: 9).contentShape(.rect).pointerStyle(.columnResize).offset(x: edge == .leading ? 4 : -4)
          .gesture(DragGesture(coordinateSpace: .global).onChanged { d in if from == nil { from = width }; width = min(range.upperBound, max(range.lowerBound, from! + (edge == .leading ? 1 : -1) * d.translation.width)) }.onEnded { _ in from = nil })
      }
      .padding(edge == .leading ? .leading : .trailing, Theme.gap).padding(.bottom, Theme.gap)
      .transition(.move(edge: edge == .leading ? .leading : .trailing).combined(with: .opacity))
  }
}
/// 가운데 내용과 양옆의 판. 자리가 넉넉하면 나란히 놓고, 좁으면 판이 내용 위에 뜬다.
struct Flanks<Main: View, Left: View, Right: View>: View {
  let left: Bool, right: Bool
  @Binding var leftWidth: Double
  @Binding var rightWidth: Double
  var least = 430.0
  @ViewBuilder let main: Main
  @ViewBuilder let leading: Left
  @ViewBuilder let trailing: Right
  @State private var width = 1200.0
  var body: some View {
    let g = Double(Theme.gap), beside = right && width - rightWidth - g >= least, room = width - (beside ? rightWidth + g : 0), under = left && room - leftWidth - g < least
    HStack(spacing: 0) {
      if left && !under { SidePanel(edge: .leading, width: $leftWidth, range: 190...340) { leading } }
      Fill { main }.clipped()
      if beside { SidePanel(edge: .trailing, width: $rightWidth, range: 240...460) { trailing } }
    }
    // 위 막대의 단추는 가리지 않는다. 그 단추로 판을 닫을 수 있어야 한다.
    .overlay(alignment: .trailing) { if right && !beside { SidePanel(edge: .trailing, width: $rightWidth, range: 240...460) { trailing }.padding(.top, Theme.bar) } }
    .overlay(alignment: .leading) { if under { SidePanel(edge: .leading, width: $leftWidth, range: 190...340) { leading } } }
    .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    .animation(.snappy(duration: 0.25), value: left).animation(.snappy(duration: 0.25), value: right)
  }
}
