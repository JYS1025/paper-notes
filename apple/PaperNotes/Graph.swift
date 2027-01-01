import PaperKit
import SwiftUI

enum GraphPick: Hashable { case paper(String), link(String) }
extension Relation {
  /// 색만으로 구별하지 않게 선의 모양도 다르게 한다
  var color: Color { Color(nsColor: NSColor(name: nil) { a in let dark = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua; return switch self { case .support: NSColor(hex: dark ? "#5eb0ff" : "#0064d2"); case .extend: NSColor(hex: dark ? "#5fd47a" : "#1f7a34"); case .contrast: NSColor(hex: dark ? "#ff86b0" : "#c2185b"); case .same: NSColor(hex: dark ? "#bfa2ff" : "#7a4fc0"); case .cite: NSColor(hex: dark ? "#aeaeb2" : "#6c6c70") } }) }
  var dash: [CGFloat] { switch self { case .support, .extend: []; case .contrast: [9, 4]; case .same: [2, 5]; case .cite: [5, 5] } }
  /// 방향이 있는 관계는 화살표를 그린다
  var directed: Bool { self != .same }
}
/// 전체 그래프의 모양. 창을 다시 열어도 그대로 두려고 화면 밖에 둔다.
@MainActor @Observable final class GraphState {
  var points: [String: CGPoint] = [:]
  var fixed: Set<String> = []
  var zoom = 1.0
  var offset = CGSize.zero
  /// 사용자가 옮기거나 확대하기 전에는 창에 맞춘다
  var fitted = true
  var folder: String?
  var relation: Relation?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var shape = ""

  func settle(_ papers: [Paper], _ links: [PaperLink], fresh: Bool = false) {
    // 논문이나 연결이 그대로면 화면을 다시 열어도 점을 움직이지 않는다
    let now = papers.map { $0.id + ($0.folderIds.first ?? "") }.sorted().joined() + links.map { $0.from + $0.to }.sorted().joined()
    if !fresh, now == shape, !points.isEmpty { return }
    shape = now; if fresh { fixed = []; fitted = true }
    let nodes = papers.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }.map { GraphLayout.Node(id: $0.id, group: $0.folderIds.first ?? "") }, near = fresh ? [:] : points, held = fixed, edges = links.map { ($0.from, $0.to) }
    task?.cancel(); task = Task { let p = await Task.detached { GraphLayout.place(nodes, edges, near: near, fixed: held) }.value; if !Task.isCancelled { withAnimation(near.isEmpty ? nil : .smooth) { points = p } } }
  }
}

/// 점과 선을 그리는 판. 전체 그래프와 논문별 연결이 함께 쓴다.
struct GraphBoard: View {
  @Environment(\.accessibilityReduceMotion) private var still
  let papers: [Paper], links: [PaperLink]
  /// 아직 받아들이지 않은 AI의 제안. 옅은 점선으로 그린다.
  var faint: Set<String> = []
  let colors: [String: Color]
  /// 가운데에 둘 논문. 주면 확대와 끌기 없이 창에 맞춰 놓는다.
  var center: String?
  var state: GraphState?
  /// 지금 앞에 보이는지. 논문 탭 뒤에 숨어 있을 때는 스크롤을 받지 않는다.
  var front = true
  /// 찾는 말에 맞는 논문들. nil이면 모두 또렷하게 보인다.
  var found: Set<String>?
  @Binding var pick: GraphPick?
  let open: (String) -> Void
  @State private var base: (zoom: Double, offset: CGSize)?
  @State private var grabbed: (id: String, from: CGPoint)?

  var body: some View {
    GeometryReader { g in
      let spots = places(g.size), hot = hot
      ZStack {
        Canvas { c, _ in for l in links { draw(l, spots, hot, &c) } }
        ForEach(papers) { p in if let at = spots[p.id] { node(p, dim: !clear(p.id, hot)).position(at).gesture(center == nil ? grab(p.id, g.size) : nil) } }
      }
      .frame(width: g.size.width, height: g.size.height).contentShape(.rect)
      .onTapGesture { at in pick = near(at, spots).map { .link($0) } }
      .gesture(center == nil ? pan(g.size) : nil).simultaneousGesture(center == nil ? pinch(g.size) : nil)
      .background { if state != nil { ScrollCatcher(on: front) { dx, dy, zooming in scroll(dx, dy, zooming, g.size) } } }
    }
    .clipped()
  }

  // MARK: 자리

  private func fit(_ size: CGSize) -> (zoom: Double, offset: CGSize) {
    guard let state, !state.points.isEmpty else { return (1, .zero) }
    if !state.fitted { return (state.zoom, state.offset) }
    let shown = papers.compactMap { state.points[$0.id] }; guard let a = shown.first else { return (1, .zero) }
    let box = shown.reduce(CGRect(origin: a, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }, z = min(1.25, max(0.25, min(Double(size.width - 150) / max(box.width, 1), Double(size.height - 130) / max(box.height, 1))))
    return (z, CGSize(width: -box.midX * z, height: -box.midY * z - 8))
  }
  private func places(_ size: CGSize) -> [String: CGPoint] {
    if let center { let near = papers.map(\.id).filter { $0 != center }; return GraphLayout.around(center, near, in: size) }
    let f = fit(size); return (state?.points ?? [:]).mapValues { CGPoint(x: size.width / 2 + f.offset.width + $0.x * f.zoom, y: size.height / 2 + f.offset.height + $0.y * f.zoom) }
  }
  private func hold(_ size: CGSize) { if let state, state.fitted { let f = fit(size); state.zoom = f.zoom; state.offset = f.offset; state.fitted = false } }

  private func grab(_ id: String, _ size: CGSize) -> some Gesture {
    DragGesture(minimumDistance: 3).onChanged { d in
      guard let state else { return }
      hold(size); if grabbed?.id != id { grabbed = (id, state.points[id] ?? .zero) }
      state.points[id] = CGPoint(x: grabbed!.from.x + d.translation.width / state.zoom, y: grabbed!.from.y + d.translation.height / state.zoom); state.fixed.insert(id)
    }.onEnded { _ in grabbed = nil }
  }
  private func pan(_ size: CGSize) -> some Gesture {
    DragGesture(minimumDistance: 3).onChanged { d in guard let state else { return }; hold(size); if base == nil { base = (state.zoom, state.offset) }; state.offset = CGSize(width: base!.offset.width + d.translation.width, height: base!.offset.height + d.translation.height) }.onEnded { _ in base = nil }
  }
  private func pinch(_ size: CGSize) -> some Gesture {
    MagnifyGesture().onChanged { m in guard let state else { return }; hold(size); if base == nil { base = (state.zoom, state.offset) }; scale(base!.zoom * m.magnification) }.onEnded { _ in base = nil }
  }
  private func scale(_ z: Double) { guard let state else { return }; let z = min(3, max(0.2, z)), k = z / state.zoom; state.offset = CGSize(width: state.offset.width * k, height: state.offset.height * k); state.zoom = z }
  private func scroll(_ dx: Double, _ dy: Double, _ zooming: Bool, _ size: CGSize) { guard let state else { return }; hold(size); if zooming { scale(state.zoom * exp(dy * 0.01)) } else { state.offset.width += dx; state.offset.height += dy } }

  // MARK: 그리기

  /// 고른 것과 이어진 논문들. 고른 것이 없으면 nil
  private var hot: Set<String>? {
    switch pick {
    case .paper(let id)?: Set([id] + links.filter { $0.touches(id) }.map { $0.other(than: id) })
    case .link(let id)?: links.first { $0.id == id }.map { [$0.from, $0.to] }
    case nil: nil
    }
  }
  private func clear(_ id: String, _ hot: Set<String>?) -> Bool { (hot?.contains(id) ?? true) && (found?.contains(id) ?? true) }
  private func on(_ l: PaperLink) -> Bool { switch pick { case .paper(let id)?: l.touches(id); case .link(let id)?: l.id == id; case nil: true } }
  private func radius(_ p: Paper) -> CGFloat { p.id == center ? 19 : min(18, 9 + CGFloat(Double(p.marks).squareRoot()) * 1.8) }

  private func draw(_ l: PaperLink, _ at: [String: CGPoint], _ hot: Set<String>?, _ c: inout GraphicsContext) {
    guard let a = at[l.from], let b = at[l.to], let p = papers.first(where: { $0.id == l.from }), let q = papers.first(where: { $0.id == l.to }) else { return }
    let d = hypot(b.x - a.x, b.y - a.y); guard d > 1 else { return }
    let u = CGVector(dx: (b.x - a.x) / d, dy: (b.y - a.y) / d), from = edge(p, a, u, d), to = edge(q, b, CGVector(dx: -u.dx, dy: -u.dy), d)
    let guess = faint.contains(l.id), chosen = pick == .link(l.id), shown = on(l) && (found == nil || found!.contains(l.from) || found!.contains(l.to)); var line = Path(); line.move(to: from); line.addLine(to: to)
    c.opacity = shown ? (guess && !chosen ? 0.6 : 1) : 0.15; c.stroke(line, with: .color(l.relation.color), style: StrokeStyle(lineWidth: chosen ? 3.6 : 2, lineCap: .round, dash: guess ? [0.5, 6] : l.relation.dash))
    if l.relation.directed { var h = Path(); h.move(to: to); for s in [-1.0, 1.0] { h.move(to: to); h.addLine(to: CGPoint(x: to.x - u.dx * 9 + s * u.dy * 5, y: to.y - u.dy * 9 - s * u.dx * 5)) }; c.stroke(h, with: .color(l.relation.color), style: StrokeStyle(lineWidth: chosen ? 3 : 2, lineCap: .round)) }
    if shown && (center != nil || pick != nil) {
      // 옅은 제안이라도 이름표는 또렷하게 그려 선이 비치지 않게 한다
      c.opacity = 1
      let t = c.resolve(Text(guess ? "AI: \(l.relation.name)" : l.relation.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(l.relation.color)), m = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), s = t.measure(in: CGSize(width: 120, height: 30))
      c.fill(Path(roundedRect: CGRect(x: m.x - s.width / 2 - 5, y: m.y - s.height / 2 - 1, width: s.width + 10, height: s.height + 2), cornerRadius: 5), with: .color(Theme.bg)); c.draw(t, at: m)
    }
  }
  /// 점과 이름표를 벗어나는 첫 자리. 화살표가 이름표 뒤에 숨지 않게 한다.
  private func edge(_ p: Paper, _ c: CGPoint, _ u: CGVector, _ far: CGFloat) -> CGPoint {
    let r = radius(p), wide = CGFloat(Self.short(p.title).unicodeScalars.reduce(0.0) { $0 + ($1.value > 0x1100 ? 11.5 : 6.6) }) + 12, name = CGRect(x: c.x - wide / 2, y: c.y + r + 2, width: wide, height: 20); var t = r + 4
    while t < far / 2, name.contains(CGPoint(x: c.x + u.dx * t, y: c.y + u.dy * t)) || name.contains(CGPoint(x: c.x + u.dx * (t + 5), y: c.y + u.dy * (t + 5))) { t += 1 }
    return CGPoint(x: c.x + u.dx * t, y: c.y + u.dy * t)
  }
  private func node(_ p: Paper, dim: Bool) -> some View {
    let r = radius(p), on = pick == .paper(p.id), n = links.count { $0.touches(p.id) && !faint.contains($0.id) }
    return ZStack {
      Circle().fill(p.status == .todo ? Theme.bg : colors[p.folderIds.first ?? ""] ?? Self.plain)
        .overlay(Circle().strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.75)), style: StrokeStyle(lineWidth: on ? 3.5 : 1.4, dash: p.status == .todo && !on ? [3, 3] : []))).frame(width: r * 2, height: r * 2)
      Text(Self.short(p.title)).font(.system(size: 12, weight: on || p.id == center ? .semibold : .regular)).lineLimit(1).fixedSize().padding(.horizontal, 4).background(Theme.bg, in: .rect(cornerRadius: 4)).offset(y: r + 12)
    }
    .frame(width: 124, height: 2 * r + 48).contentShape(.rect).opacity(dim ? 0.28 : 1).help(p.title)
    .simultaneousGesture(TapGesture(count: 2).onEnded { open(p.id) }).onTapGesture { pick = on ? nil : .paper(p.id) }
    .contextMenu { Button("열기") { open(p.id) } }
    .accessibilityElement(children: .ignore).accessibilityLabel(p.title).accessibilityValue("\(p.status.name), 연결 \(n)개").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { pick = .paper(p.id) }.accessibilityAction(named: "열기") { open(p.id) }
  }
  /// 누른 자리에서 가장 가까운 선
  private func near(_ q: CGPoint, _ at: [String: CGPoint]) -> String? {
    links.compactMap { l -> (String, CGFloat)? in
      guard let a = at[l.from], let b = at[l.to] else { return nil }
      let w = CGVector(dx: b.x - a.x, dy: b.y - a.y), t = max(0, min(1, ((q.x - a.x) * w.dx + (q.y - a.y) * w.dy) / max(w.dx * w.dx + w.dy * w.dy, 1))); return (l.id, hypot(q.x - a.x - w.dx * t, q.y - a.y - w.dy * t))
    }.min { $0.1 < $1.1 }.flatMap { $0.1 < 9 ? $0.0 : nil }
  }
  static let plain = Color(nsColor: NSColor(hex: "#c7c7cc"))
  static func short(_ t: String) -> String { let s = String(t.split(separator: ":").first ?? ""); return s.count > 19 ? s.prefix(18).trimmingCharacters(in: .whitespaces) + "…" : s }
  /// 폴더마다의 색. 폴더 차례대로 정해져서 늘 같다.
  static func colors(_ l: Library) -> [String: Color] { let p = ["#ffd60a", "#8fdc87", "#8cc4ff", "#ff9fbe", "#ffb870", "#c9a8ff", "#7fdcd3"]; return Dictionary(l.folders.sorted { $0.order < $1.order }.enumerated().map { ($1.id, Color(hex: p[$0 % p.count])) }, uniquingKeysWith: { a, _ in a }) }
}
/// 트랙패드로 굴리면 판을 옮기고, ⌘를 누르고 굴리면 확대한다
struct ScrollCatcher: NSViewRepresentable {
  let on: Bool, move: (Double, Double, Bool) -> Void
  final class Catcher: NSView {
    var on = true, move: ((Double, Double, Bool) -> Void)?; private var token: Any?
    override func viewDidMoveToWindow() {
      if let token { NSEvent.removeMonitor(token) }; token = nil; guard window != nil else { return }
      token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in guard let self, on, e.window === window, bounds.contains(convert(e.locationInWindow, from: nil)), !covered(e.locationInWindow) else { return e }; let k = e.hasPreciseScrollingDeltas ? 1.0 : 8.0; move?(e.scrollingDeltaX * k, e.scrollingDeltaY * k, e.modifierFlags.contains(.command)); return nil }
    }
    /// 그래프 위에 뜬 옆 판처럼 따로 스크롤되는 것이 그 자리에 있는지. 있으면 그쪽에 넘긴다.
    private func covered(_ p: NSPoint) -> Bool {
      guard let root = window?.contentView, let hit = root.hitTest(root.superview?.convert(p, from: nil) ?? p), let s = hit as? NSScrollView ?? hit.enclosingScrollView else { return false }; return !isDescendant(of: s)
    }
  }
  func makeNSView(context: Context) -> Catcher { let v = Catcher(); (v.on, v.move) = (on, move); return v }
  func updateNSView(_ v: Catcher, context: Context) { (v.on, v.move) = (on, move) }
}

/// 라이브러리의 전체 그래프
struct LibraryGraph: View {
  @Environment(AppModel.self) private var model
  let search: String, found: Set<String>?
  @Binding var pick: GraphPick?
  let open: (String) -> Void
  private var papers: [Paper] { model.graph.folder.map { model.library.papers(in: $0) } ?? model.library.papers }
  private var links: [PaperLink] { let ids = Set(papers.map(\.id)); return model.library.links.filter { ids.contains($0.from) && ids.contains($0.to) && (model.graph.relation == nil || $0.relation == model.graph.relation) } }
  private var hints: [PaperLink] { model.hints(among: Set(papers.map(\.id))).filter { model.graph.relation == nil || $0.relation == model.graph.relation }.map(\.link) }

  var body: some View {
    let links = links, hints = hints
    GraphBoard(papers: papers, links: links + hints, faint: Set(hints.map(\.id)), colors: GraphBoard.colors(model.library), state: model.graph, front: model.tab == nil, found: found, pick: $pick, open: open)
      .background(Theme.bg)
      .overlay(alignment: .bottomLeading) { legend }
      .overlay { if papers.isEmpty { Blank(icon: "point.3.connected.trianglepath.dotted", title: "아직 논문이 없습니다", text: "라이브러리에 논문을 넣으면 이곳에 나타납니다.") } }
      .onChange(of: papers.map { $0.id + ($0.folderIds.first ?? "") }, initial: true) { model.graph.settle(papers, links) }
      .onChange(of: model.library.links.map { $0.id }) { model.graph.settle(papers, links) }
      .onChange(of: model.graph.folder) { pick = nil; model.graph.settle(papers, links, fresh: true) }
  }
  private var legend: some View {
    let used = Set(papers.map { $0.folderIds.first ?? "" }), colors = GraphBoard.colors(model.library)
    return VStack(alignment: .leading, spacing: 5) {
      if used.count > 1 { ForEach(model.library.folders.filter { used.contains($0.id) }.sorted { $0.order < $1.order }.prefix(8)) { f in item(colors[f.id] ?? GraphBoard.plain, f.name) }; if used.contains("") { item(GraphBoard.plain, "폴더 없음") } }
      if papers.contains(where: { $0.status == .todo }) { HStack(spacing: 7) { Circle().strokeBorder(.primary.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2.5])).frame(width: 11, height: 11); Text("아직 읽지 않은 논문") } }
    }.font(.caption).foregroundStyle(.secondary).padding(12).allowsHitTesting(false)
  }
  private func item(_ c: Color, _ t: String) -> some View { HStack(spacing: 7) { Circle().fill(c).strokeBorder(.primary.opacity(0.6)).frame(width: 11, height: 11); Text(t).lineLimit(1) } }
}

/// 그래프 옆 패널: 고른 논문의 연결이나 고른 연결의 까닭
struct GraphPanel: View {
  @Environment(AppModel.self) private var model
  @Binding var pick: GraphPick?
  /// 논문 탭의 연결에서는 그 논문이 바탕이다
  var center: String?
  let open: (String) -> Void

  var body: some View {
    ScrollView {
      Group {
        if case .link(let id) = pick, let l = model.library.links.first(where: { $0.id == id }) { LinkDetail(link: l, open: open) { pick = nil } }
        else if case .link(let id) = pick, let h = model.ai.hints.first(where: { $0.id == id }) { HintDetail(hint: h, open: open) { pick = nil } }
        else if case .paper(let id) = pick, let p = model.paper(id) { about(p) } else if let center, let p = model.paper(center) { about(p) } else { overall }
      }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
  private var overall: some View {
    let g = model.graph, papers = g.folder.map { model.library.papers(in: $0) } ?? model.library.papers, ids = Set(papers.map(\.id))
    return VStack(alignment: .leading, spacing: 6) {
      Text(g.folder.flatMap { id in model.library.folders.first { $0.id == id }?.name } ?? "읽은 논문 전체").font(.title3)
      Text("논문 \(papers.count)편, 연결 \(model.library.links.count { ids.contains($0.from) && ids.contains($0.to) })개").foregroundStyle(Theme.label2)
      Text("논문을 누르면 이어진 논문이, 선을 누르면 이은 까닭이 나옵니다. 두 번 누르면 논문이 열립니다.").foregroundStyle(Theme.label2).padding(.top, 8)
      Hints(papers: papers, focus: nil, pick: $pick)
    }
  }
  private func about(_ p: Paper) -> some View {
    let links = model.library.links(of: p.id)
    return VStack(alignment: .leading, spacing: 0) {
      Text(p.title).font(.title3).textSelection(.enabled)
      Text([p.authors, p.year, p.status.name, p.marks > 0 ? "표시 \(p.marks)개" : ""].filter { !$0.isEmpty }.joined(separator: ", ")).foregroundStyle(Theme.label2).padding(.top, 3)
      HStack { if p.id != center { Button("열기") { open(p.id) }.buttonStyle(CapsuleStyle()) }; Button { model.sheet = .link(nil, paper: p.id) } label: { Label("연결 추가", systemImage: "plus") }.buttonStyle(CapsuleStyle()).disabled(model.library.papers.count < 2) }.padding(.top, 12)
      if links.isEmpty { Text(model.library.papers.count < 2 ? "연결할 다른 논문이 아직 없습니다." : "아직 이어진 논문이 없습니다.").foregroundStyle(Theme.label2).padding(.top, 18) } else {
        Text("연결 \(links.count)개").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.label2).padding(.top, 20).padding(.bottom, 5); Rectangle().fill(Theme.separator).frame(height: 0.5)
        ForEach(links) { l in
          Button { pick = .link(l.id) } label: {
            VStack(alignment: .leading, spacing: 3) {
              Text(l.from == p.id ? l.relation.name : "\(l.relation.name) (반대 방향)").font(.callout.weight(.semibold)).foregroundStyle(l.relation.color)
              Text(model.paper(l.other(than: p.id))?.title ?? "").multilineTextAlignment(.leading)
              if !l.reason.isEmpty { Text(rich: l.reason, size: 13).foregroundStyle(Theme.label2).lineLimit(3).multilineTextAlignment(.leading) }
            }.padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
          }.buttonStyle(.plain).contextMenu { LinkMenu(link: l) }
          Rectangle().fill(Theme.separator).frame(height: 0.5)
        }
      }
      if model.library.papers.count > 1 { Hints(papers: model.library.papers, focus: p.id, pick: $pick) }
    }
  }
}
/// AI가 찾은 관계와, 찾게 하는 단추
private struct Hints: View {
  @Environment(AppModel.self) private var model
  let papers: [Paper], focus: String?
  @Binding var pick: GraphPick?
  @State private var asks = false
  var body: some View {
    let ai = model.ai, key = focus ?? "graph-\(model.graph.folder ?? "")", able = papers.filter { !$0.keptHere }, kept = focus.flatMap(model.paper)?.keptHere == true, hints = model.hints(among: Set(papers.map(\.id)), focus: focus), search = ai.searches[key], busy = ai.isSeeking(key)
    VStack(alignment: .leading, spacing: 0) {
      if !hints.isEmpty {
        Text("AI가 찾은 관계 \(hints.count)개").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.label2).padding(.bottom, 5); Rectangle().fill(Theme.separator).frame(height: 0.5)
        ForEach(hints) { h in HintRow(hint: h, focus: focus, from: model.paper(h.from)?.title ?? "", to: model.paper(h.to)?.title ?? "") { pick = .link(h.id) }; Rectangle().fill(Theme.separator).frame(height: 0.5) }
      }
      VStack(alignment: .leading, spacing: 10) {
        if kept { say("‘이 기기에만 보관’한 논문은 AI에 보내지 않습니다.") } else if able.count > 1 {
          if busy { HStack(spacing: 8) { ProgressView().controlSize(.small); say("논문 \(search?.count ?? 0)편을 견주고 있습니다"); Spacer(minLength: 0); Button("멈추기") { ai.stopSeeking(key) }.buttonStyle(CapsuleStyle()) } } else {
            if let e = search?.error { Trouble(error: e, title: "관계를 찾지 못했습니다") { seek(key) } }
            if search?.found == 0 { say(hints.isEmpty ? "근거가 분명한 관계를 찾지 못했습니다." : "새로 찾은 관계가 없습니다.") }
            if let left = search?.left, left > 0 { say("논문이 많아 \(left)편은 견주지 못했습니다. 폴더로 걸러 보면 나누어 찾을 수 있습니다.") }
            if ai.isOn {
              if search?.error == nil { Button { seek(key) } label: { Label(hints.isEmpty && search == nil ? "AI로 관계 찾기" : "다시 찾기", systemImage: "sparkles") }.buttonStyle(CapsuleStyle()) }
              say((focus == nil ? "논문 \(able.count)편에서" : "이 논문과 다른 논문 \(able.count - 1)편에서") + " 고른 문장을 \(ai.engine.firm)에 보냅니다. 표시와 메모는 보내지 않습니다."); PlanLine()
            } else if asks { Gate(kept: false) } else { Button { asks = true } label: { Label("AI로 관계 찾기", systemImage: "sparkles") }.buttonStyle(CapsuleStyle()) }
          }
        }
      }.padding(.top, hints.isEmpty ? 0 : 14)
    }.padding(.top, 24).modifier(ClaudeWatch())
  }
  private func say(_ t: String) -> some View { Text(t).font(.callout12).foregroundStyle(Theme.label2).fixedSize(horizontal: false, vertical: true) }
  /// 자리가 모자라면 뒤의 논문이 빠지므로, 같은 폴더의 논문과 최근에 본 논문부터 보낸다
  private func seek(_ key: String) {
    let home = Set(focus.flatMap(model.paper)?.folderIds ?? []), list = papers.sorted { a, b in let x = home.isDisjoint(with: a.folderIds), y = home.isDisjoint(with: b.folderIds); return x != y ? y : (max(a.openedAt, a.createdAt), a.id) > (max(b.openedAt, b.createdAt), b.id) }
    model.ai.seek(key, list, focus: focus, links: model.library.links)
  }
}
private struct HintRow: View {
  let hint: Hint, focus: String?, from: String, to: String, pick: () -> Void
  var body: some View {
    Button(action: pick) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 5) { Image(systemName: "sparkles").font(.system(size: 10, weight: .semibold)); Text(focus == hint.to && hint.relation.directed ? "\(hint.relation.name) (반대 방향)" : hint.relation.name) }.font(.callout.weight(.semibold)).foregroundStyle(hint.relation.color)
        Text(focus == nil ? "\(GraphBoard.short(from)) \(hint.relation.directed ? "→" : "↔") \(GraphBoard.short(to))" : focus == hint.from ? to : from).multilineTextAlignment(.leading)
        Text(rich: hint.reason, size: 13).foregroundStyle(Theme.label2).lineLimit(3).multilineTextAlignment(.leading)
      }.padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }.buttonStyle(.plain).accessibilityHint("근거를 보고 받아들이거나 넘깁니다")
  }
}
/// AI의 제안 하나: 관계, 이유, 두 논문의 근거 문장. 받아들여야 연결이 된다.
private struct HintDetail: View {
  @Environment(AppModel.self) private var model
  let hint: Hint, open: (String) -> Void, back: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      IconButton("뒤로", "chevron.backward", action: back).padding(.bottom, 10)
      Label("AI의 제안", systemImage: "sparkles").font(.callout12).foregroundStyle(Theme.label2).padding(.bottom, 4)
      LinkEnds(link: hint.link, open: open)
      LinkHeading("이유"); Text(rich: hint.reason, size: 13).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
      LinkHeading("근거가 된 문장"); ProofList(proofs: hint.proofs)
      HStack { Button("받아들이기") { model.accept(hint, undo: model.undo); }.buttonStyle(CapsuleStyle(prime: true)); Button("넘기기") { back(); model.pass(hint) }.buttonStyle(CapsuleStyle()).help("다시 찾아도 나오지 않게 합니다") }.padding(.top, 18)
      Text("받아들이면 연결이 되어 다른 기기에도 나타납니다. AI가 쓴 글이라 틀릴 수 있으니 근거 문장을 먼저 확인하세요.").font(.callout12).foregroundStyle(Theme.label2).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
      Text(hint.model).font(.callout12).foregroundStyle(Theme.label3).padding(.top, 6)
    }
  }
}
/// 관계의 이름과 이어진 두 논문
private struct LinkEnds: View {
  @Environment(AppModel.self) private var model
  let link: PaperLink, open: (String) -> Void
  var body: some View {
    Text(link.relation.name).font(.title3).foregroundStyle(link.relation.color)
    ForEach([link.from, link.to], id: \.self) { id in
      if id == link.to { Image(systemName: link.relation.directed ? "arrow.down" : "arrow.up.arrow.down").foregroundStyle(Theme.label2).padding(.vertical, 3).accessibilityHidden(true) }
      Button { open(id) } label: { Text(model.paper(id)?.title ?? "").foregroundStyle(Theme.blueText).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).help("이 논문 열기").padding(.top, id == link.from ? 6 : 0)
    }
  }
}
private struct LinkHeading: View {
  let title: String
  init(_ t: String) { title = t }
  var body: some View { VStack(alignment: .leading, spacing: 5) { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.label2); Rectangle().fill(Theme.separator).frame(height: 0.5) }.padding(.top, 20) }
}
/// AI가 근거로 든 문장. 누르면 그 논문에서 보여 준다.
private struct ProofList: View {
  @Environment(AppModel.self) private var model
  let proofs: [Evidence]
  var body: some View {
    ForEach(proofs, id: \.self) { e in
      Button { model.reveal(e) } label: {
        VStack(alignment: .leading, spacing: 3) { Text(GraphBoard.short(model.paper(e.paper)?.title ?? "")).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.label2); Text(e.text).font(.system(.body, design: .serif)).lineSpacing(2).multilineTextAlignment(.leading) }.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
      }.buttonStyle(.plain).help("PDF에서 이 문장 보기"); Rectangle().fill(Theme.separator).frame(height: 0.5)
    }
  }
}
private struct LinkMenu: View {
  @Environment(AppModel.self) private var model
  let link: PaperLink
  var body: some View {
    Button("고치기…") { model.sheet = .link(link, paper: link.from) }
    Button("연결 끊기", role: .destructive) { model.disconnect(link.id, undo: model.undo) }
  }
}
/// 연결 하나: 관계, 두 논문, 이유, 근거가 된 문장
private struct LinkDetail: View {
  @Environment(AppModel.self) private var model
  let link: PaperLink, open: (String) -> Void, back: () -> Void
  @State private var rows: [NoteRow] = []
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      IconButton("뒤로", "chevron.backward", action: back).padding(.bottom, 10)
      LinkEnds(link: link, open: open)
      LinkHeading("이유"); Text(rich: link.reason.isEmpty ? "적어 둔 이유가 없습니다." : link.reason, size: 13).foregroundStyle(link.reason.isEmpty ? AnyShapeStyle(Theme.label2) : AnyShapeStyle(.primary)).textSelection(.enabled).padding(.vertical, 8)
      if !link.marks.isEmpty {
        LinkHeading("근거로 고른 표시")
        ForEach(rows) { r in Button { model.reveal(r.id) } label: { EvidenceText(row: r).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).help("PDF에서 이 문장 보기"); Rectangle().fill(Theme.separator).frame(height: 0.5) }
        if rows.count < link.marks.count { Text("지운 표시 \(link.marks.count - rows.count)개는 보이지 않습니다.").font(.caption).foregroundStyle(Theme.label2).padding(.top, 6) }
      }
      if !link.proofs.isEmpty { LinkHeading("AI가 찾은 근거 문장"); ProofList(proofs: link.proofs) }
      HStack { Button("고치기") { model.sheet = .link(link, paper: link.from) }.buttonStyle(CapsuleStyle()); Button("연결 끊기", role: .destructive) { back(); model.disconnect(link.id, undo: model.undo) }.buttonStyle(CapsuleStyle()) }.padding(.top, 18)
    }.task(id: link) { let all = await model.noteRows(of: [link.from, link.to]).flatMap(\.rows); rows = link.marks.compactMap { m in all.first { $0.id == m } } }
  }
}
/// 근거로 고른 문장. 노트처럼 칠한 색 위에 원문을 보여 준다.
struct EvidenceText: View {
  let row: NoteRow
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      if row.parts.isEmpty { Text("글이 없는 자리의 메모").foregroundStyle(.secondary) } else {
        Text(row.parts.filter(\.on).map(\.text).joined().isEmpty ? AttributedString(row.parts.map(\.text).joined()) : colored).font(.system(.body, design: row.missing ? .default : .serif)).lineSpacing(2).multilineTextAlignment(.leading)
      }
      if !row.mark.memo.isEmpty { Text(row.mark.memo).fontWeight(.semibold).multilineTextAlignment(.leading) }
    }
  }
  private var colored: AttributedString { var a = AttributedString(row.parts.filter(\.on).map(\.text).joined(separator: " ")); if row.mark.shape == .highlight { a.backgroundColor = Theme.ink(row.mark) } else { a.underlineStyle = .single }; return a }
}

/// 연결을 넣거나 고치는 시트
struct LinkSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let old: PaperLink?, paper: String
  @State private var link = PaperLink(from: "", to: "", relation: .extend)
  @State private var filter = ""
  @State private var evidence: [(paper: String, rows: [NoteRow])] = []
  @State private var error = ""

  private var others: [Paper] { model.library.papers.filter { $0.id != link.from && $0.id != (old == nil ? paper : "") && (filter.isEmpty || $0.title.localizedStandardContains(filter) || $0.authors.localizedStandardContains(filter)) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
  private func title(_ id: String) -> String { model.paper(id)?.title ?? "고르지 않음" }

  var body: some View {
    Form {
      Section {
        LabeledContent("논문") { Text(title(link.from)).lineLimit(2).multilineTextAlignment(.trailing) }
        Picker("관계", selection: $link.relation) { ForEach(Relation.allCases) { Text($0.name).tag($0) } }
        LabeledContent("이을 논문") { Text(title(link.to)).foregroundStyle(link.to.isEmpty ? .secondary : .primary).lineLimit(2).multilineTextAlignment(.trailing) }
        if !link.to.isEmpty && link.relation.directed { Button("방향 바꾸기", systemImage: "arrow.up.arrow.down") { (link.from, link.to) = (link.to, link.from) }.buttonStyle(.link) }
      } footer: { if !link.to.isEmpty { Text("‘\(GraphBoard.short(title(link.from)))’에서 ‘\(GraphBoard.short(title(link.to)))’로, \(link.relation.name)").foregroundStyle(.secondary) } }
      if old == nil {
        Section("이을 논문 고르기") {
          if model.library.papers.count > 8 { TextField("제목이나 저자로 찾기", text: $filter) }
          List(selection: Binding(get: { link.from == paper ? link.to : link.from }, set: { id in if let id { if link.from == paper || link.from.isEmpty { link.to = id } else { link.from = id }; link.marks = link.marks.filter { m in evidence.first { $0.paper == paper }?.rows.contains { $0.id == m } ?? false } } })) { ForEach(others) { p in Text(p.title).lineLimit(1).tag(p.id) } }.frame(height: 130)
        }
      }
      Section("이유") { TextField("이유", text: $link.reason, prompt: Text("두 논문이 어떻게 이어지는지"), axis: .vertical).labelsHidden().lineLimit(2...5) }
      if evidence.contains(where: { !$0.rows.isEmpty }) {
        Section("근거가 된 문장") {
          ScrollView { VStack(alignment: .leading, spacing: 8) { ForEach(evidence.filter { !$0.rows.isEmpty }, id: \.paper) { e in
            Text(title(e.paper)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 4)
            ForEach(e.rows) { r in Toggle(isOn: Binding(get: { link.marks.contains(r.id) }, set: { on in if on { link.marks.append(r.id) } else { link.marks.removeAll { $0 == r.id } } })) { EvidenceText(row: r) }.toggleStyle(.checkbox) }
          } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 170)
        }
      }
      if !error.isEmpty { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
    }
    .formStyle(.grouped).frame(width: 520).frame(maxHeight: 680).fixedSize(horizontal: false, vertical: true)
    .onAppear { link = old ?? PaperLink(from: paper, to: "", relation: .extend) }
    .task(id: [link.from, link.to].sorted()) { let ids = [link.from, link.to].filter { !$0.isEmpty }; evidence = ids.isEmpty ? [] : await model.noteRows(of: ids) }
    .toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("취소", role: .cancel) { dismiss() } }
      ToolbarItem(placement: .confirmationAction) { Button(old == nil ? "추가" : "저장", action: save).disabled(link.to.isEmpty || link.from.isEmpty) }
    }
  }
  private func save() {
    do { try model.connect(link, was: old, undo: model.undo); dismiss() }
    catch Store.LinkError.repeated { error = "두 논문은 이미 같은 관계로 이어져 있습니다." } catch { self.error = "저장하지 못했습니다. \(error.localizedDescription)" }
  }
}
