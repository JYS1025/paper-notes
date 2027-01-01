import PaperKit
import PDFKit
import SwiftUI

struct OutlineItem: Identifiable, Hashable { var id: Int, title: String, page: Int, y: CGFloat, children: [OutlineItem]? }
/// 문장이나 칠한 곳 바로 아래에 뜨는 단추. 자리는 PDF 화면의 왼쪽 위에서 잰다.
enum Palette: Equatable { case selection(CGRect), mark(String, CGRect, memo: Bool)
  var rect: CGRect { switch self { case .selection(let r), .mark(_, let r, _): r } }
}

/// 표시와 메모를 고치고 되돌리는 일. PDF와 노트가 함께 쓴다.
@MainActor @Observable final class Editor {
  let store: Store
  var notice: String?
  @ObservationIgnored var undo: UndoManager?
  init(store: Store) { self.store = store }

  func recolor(_ id: String, _ pen: Pen) { change(id, "색 바꾸기") { try store.setPen(id, pen) } }
  func write(_ id: String, _ text: String) { if ((try? store.content(of: id))??["contents"].string ?? "") != text.trimmingCharacters(in: .whitespacesAndNewlines) { change(id, "메모") { try store.setMemo(id, text) } } }
  func erase(_ id: String) { change(id, "표시 지우기") { try store.setContent(id) { _ in nil } } }
  func restore(_ p: PastMemo) { change(p.mark, "메모 되돌리기") { try store.restore(p) } }
  private func change(_ id: String, _ name: String, _ work: () throws -> Store.Content?) { attempt { remember(id, try work(), name) } }
  /// 되돌리면 그때의 내용으로 바꾸고, 다시 실행하면 돌아온다.
  func remember(_ id: String, _ was: Store.Content?, _ name: String) {
    undo?.registerUndo(withTarget: self) { e in MainActor.assumeIsolated { e.change(id, name) { try e.store.setContent(id) { _ in was } } } }
    undo?.setActionName(name)
  }
  func attempt(_ work: () throws -> Void) { do { try work() } catch { notice = "표시를 저장하지 못했습니다. \(error.localizedDescription)" } }
}

/// 화면에 보이는 PDF 하나와 그 위에서 하는 일
@MainActor @Observable final class Reader {
  let file: PaperFile, store: Store, editor: Editor
  let view = PDFPaneView()
  private(set) var page = 0
  private(set) var count = 0
  private(set) var marks: [Mark] = []
  private(set) var outline: [OutlineItem] = []
  private(set) var section: Int?
  private(set) var palette: Palette?
  private(set) var failed = false
  /// 고른 글이 있는지. 메뉴를 켜고 끄는 데 쓴다.
  private(set) var hasSelection = false
  var search = "" { didSet { if search != oldValue { if oldValue.isEmpty { desk?.leave() }; look() } } }
  /// ⌘F를 또 누르면 찾기 칸을 다시 고른다
  private(set) var asksFind = 0
  func find() { searching = true; asksFind += 1 }
  var searching = false { didSet { if !searching { search = "" } } }
  private(set) var hits: [Hit] = []
  private(set) var hit: Int?
  private(set) var looking = false
  /// 이 창에서 일어난 일을 논문 창에 알린다
  @ObservationIgnored weak var desk: Desk?
  private var objects: [Int]?
  /// 막 열어서 아직 자리를 잡는 중인지
  @ObservationIgnored var opening = true
  @ObservationIgnored private var landing: Task<Void, Never>?
  /// 반대쪽을 따라 움직이는 중이라 이 움직임은 다시 전하지 않는다
  @ObservationIgnored private var following = false
  @ObservationIgnored private var flat: [OutlineItem] = []
  @ObservationIgnored private var drawn: [String: (mark: Mark, note: PDFAnnotation)] = [:]
  @ObservationIgnored private var tokens: [NSObjectProtocol] = []
  @ObservationIgnored private var tasks: [Task<Void, Never>] = []
  @ObservationIgnored private var saving: Task<Void, Never>?
  @ObservationIgnored private var finding: Task<Void, Never>?
  @ObservationIgnored private var texts: Task<[String], Never>?
  @ObservationIgnored private var mirrors: [(id: String, note: PDFAnnotation)] = []
  private struct Faint: Equatable { var color: String, boxes: [Box] }
  @ObservationIgnored private var faint: [String: Faint] = [:]
  @ObservationIgnored private var flashes: [PDFAnnotation] = []

  init(file: PaperFile, editor: Editor) { (self.file, self.editor, store) = (file, editor, editor.store) }

  func start(at first: Track.Spot) {
    guard view.document == nil else { return }
    view.autoScales = true; view.displayMode = .singlePageContinuous; view.pageShadowsEnabled = true; view.reader = self
    guard let doc = PDFDocument(url: store.url(of: file)) else { failed = true; return }
    view.document = doc; count = doc.pageCount; view.backgroundColor = NSColor(Theme.desk); inset()
    let url = store.url(of: file), file = file, store = store
    texts = Task.detached(priority: .utility) { TextSearch.pages(of: url) }
    var next = 0; outline = Self.items(doc.outlineRoot, doc, &next) ?? []
    func spread(_ l: [OutlineItem]) { for i in l { flat.append(i); spread(i.children ?? []) } }; spread(outline)
    let center = NotificationCenter.default
    func on(_ n: Notification.Name, _ o: Any?, _ f: @escaping @MainActor (Reader) -> Void) { tokens.append(center.addObserver(forName: n, object: o, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { f(self) } } }) }
    on(.PDFViewPageChanged, view) { $0.turned() }
    on(.PDFViewSelectionChanged, view) { $0.settle() }
    on(.PDFViewScaleChanged, view) { $0.follow() }
    if let clip = view.documentView?.enclosingScrollView?.contentView { clip.postsBoundsChangedNotifications = true; on(NSView.boundsDidChangeNotification, clip) { $0.follow(); if $0.front() != $0.page { $0.turned() } else { $0.locate() }; if !$0.following { $0.desk?.scrolled($0) } } }
    tasks.append(Task { [weak self] in do { for try await m in store.observeMarks(file: file.id) { self?.draw(m) } } catch {} })
    tasks.append(Task { [weak self] in let o = await Task.detached { store.pageObjects(of: file) }.value; self?.objects = o; if o == nil { self?.editor.notice = "이 PDF는 구조를 읽지 못해 Mac 앱에서 칠할 수 없습니다. 웹 앱에서는 칠할 수 있습니다." } })
    land(first)
  }
  /// 자리를 재는 높이(spot)와 놓는 높이가 같아야, 원문과 번역을 오갈 때 조금씩 밀리지 않는다.
  /// 창이 자리를 잡는 동안 PDFKit이 엉뚱한 쪽으로 옮길 때가 있다. 그동안은 가려던 자리를 지키고, 사용자가 움직이면 바로 그만둔다.
  func land(_ s: Track.Spot, flash boxes: [Box] = [], at f: CGFloat = 0.3) {
    opening = true; landing?.cancel(); put(s, f)
    landing = Task { [weak self] in
      for wait in [40, 60, 100, 200, 300] { try? await Task.sleep(for: .milliseconds(wait)); guard let self, opening, !Task.isCancelled else { break }; put(s, f) }
      if Task.isCancelled { return }
      self?.opening = false; self?.turned(); if !boxes.isEmpty { self?.flash(boxes) }
    }
  }
  private func put(_ s: Track.Spot, _ f: CGFloat) { if s.y <= 0 { toTop(of: s.page) } else { align(s, at: f) } }
  /// 떠 있는 막대에 가려지는 높이만큼 PDF를 내려 놓는다
  static let inset: CGFloat = 54
  private func inset() { if let s = view.documentView?.enclosingScrollView { s.automaticallyAdjustsContentInsets = false; s.contentInsets = NSEdgeInsets(top: Self.inset, left: 0, bottom: 0, right: 0); s.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) } }
  func focus() { if !view.isHidden, !(view.window?.firstResponder is NSText) { view.window?.makeFirstResponder(view) } }
  func stop() { tokens.forEach(NotificationCenter.default.removeObserver); tokens = []; tasks.forEach { $0.cancel() }; tasks = []; landing?.cancel(); finding?.cancel(); saving?.cancel() }

  // MARK: 자리

  private static func items(_ o: PDFOutline?, _ doc: PDFDocument, _ next: inout Int) -> [OutlineItem]? {
    guard let o, o.numberOfChildren > 0 else { return nil }
    return (0..<o.numberOfChildren).compactMap { k in
      guard let c = o.child(at: k) else { return nil }
      let d = c.destination ?? (c.action as? PDFActionGoTo)?.destination, p = d?.page, n = p.map(doc.index(for:)) ?? 0, id = next; next += 1
      let top = p.map { $0.bounds(for: .cropBox).maxY - min(d!.point.y, $0.bounds(for: .cropBox).maxY) } ?? 0
      return OutlineItem(id: id, title: TextSearch.tidy(c.label ?? ""), page: n, y: d?.point.y == kPDFDestinationUnspecifiedValue ? 0 : top, children: items(c, doc, &next))
    }
  }
  /// 떠 있는 막대 아래로 가장 많이 보이는 쪽. 비슷하면 앞쪽이다. visiblePages는 그린 뒤에야 바뀌므로 자리로 찾는다.
  private func front() -> Int? {
    guard let doc = view.document else { return nil }
    let h = view.bounds.height, top = CGPoint(x: view.bounds.midX, y: view.isFlipped ? Self.inset + 2 : h - Self.inset - 2); guard let first = view.page(for: top, nearest: true) else { return nil }
    let seen = CGRect(x: -1e5, y: view.isFlipped ? Self.inset : 0, width: 2e5, height: max(1, h - Self.inset)), n = doc.index(for: first); var best = (page: n, tall: 0.0)
    for k in max(0, n - 1)..<min(doc.pageCount, n + 4) { if let p = doc.page(at: k) { let tall = view.convert(p.bounds(for: .cropBox), from: p).intersection(seen).height; if tall.isFinite, tall > best.tall + 2 { best = (k, tall) } } }
    return best.page
  }
  private func turned() {
    if let n = front() { page = n }; locate()
    if opening { return }
    saving?.cancel(); saving = Task { [weak self] in try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled, let self { desk?.turned(self) } }
  }
  /// 지금 화면 위쪽이 목차의 어디인지
  private func locate() {
    guard !flat.isEmpty, let p = view.page(for: CGPoint(x: view.bounds.midX, y: view.bounds.height - 90 - Self.inset), nearest: true), let doc = view.document else { return }
    let n = doc.index(for: p), y = p.bounds(for: .cropBox).maxY - view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.height - 90 - Self.inset), to: p).y
    let now = flat.last { ($0.page, $0.y) <= (n, y + 24) }?.id
    if now != section { section = now }
  }
  /// PDF에 목차가 없으면 본문에서 찾은 절 제목을 쓴다
  func use(_ headings: [Heading]) {
    guard outline.isEmpty, !headings.isEmpty else { return }
    var k = 0, next = 0
    func level(_ depth: Int) -> [OutlineItem] {
      var out: [OutlineItem] = []
      while k < headings.count, headings[k].depth >= depth { let h = headings[k], id = next; k += 1; next += 1; let kids = level(h.depth + 1); out.append(OutlineItem(id: id, title: h.title, page: h.page, y: h.y, children: kids.isEmpty ? nil : kids)) }
      return out
    }
    outline = level(0); func spread(_ l: [OutlineItem]) { for i in l { flat.append(i); spread(i.children ?? []) } }; spread(outline); locate()
  }
  /// 화면이 있던 자리. 확대한 정도가 같으면 똑같이 되돌린다.
  struct Place { var spot: Track.Spot, scale: CGFloat, origin: CGPoint, size: CGSize
    func near(_ o: Place) -> Bool { spot.page == o.spot.page && abs(spot.y - o.spot.y) < 30 }
  }
  func place() -> Place? { spot().flatMap { s in view.documentView?.enclosingScrollView.map { Place(spot: s.spot, scale: view.scaleFactor, origin: $0.contentView.bounds.origin, size: $0.contentView.bounds.size) } } }
  func restore(_ p: Place) {
    opening = false; close()
    if let s = view.documentView?.enclosingScrollView, view.window != nil, abs(view.scaleFactor - p.scale) < 0.001, s.contentView.bounds.size == p.size { s.contentView.scroll(to: p.origin); s.reflectScrolledClipView(s.contentView) } else { land(p.spot, at: 0.3) }
  }
  func go(page n: Int) { opening = false; toTop(of: n) }
  private func toTop(of n: Int) { if let p = view.document?.page(at: n) { reveal(p.bounds(for: .cropBox), on: p, above: 0, side: false) } }
  func go(_ i: OutlineItem) { show(CGRect(x: 0, y: i.y, width: 1, height: 1), on: i.page, above: 12); section = i.id }
  func go(_ m: Mark) { show(m.bounds, on: m.page, above: view.bounds.height * 0.3 / max(view.scaleFactor, 0.1)); Task { try? await Task.sleep(for: .milliseconds(80)); open(m) } }
  /// 문장이나 표시가 있는 자리로 가서 잠깐 밝힌다
  func go(_ boxes: [Box]) { if let b = boxes.first { opening = false; align(.init(page: b.page, x: b.rect.minX, y: b.rect.minY), at: 0.3); flash(boxes) } }

  /// 화면의 위에서 f만큼 내려온 높이에 있는 자리. 마우스가 있는 단을 본다.
  func spot(at f: CGFloat = 0.3) -> (spot: Track.Spot, x: Double?)? {
    let h = view.bounds.height, q = CGPoint(x: view.bounds.midX, y: view.isFlipped ? h * f : h * (1 - f)); guard let doc = view.document, let p = view.page(for: q, nearest: true) else { return nil }
    let at = into(CGRect(origin: view.convert(q, to: p), size: .zero), p).origin, m = view.window.map { view.convert($0.mouseLocationOutsideOfEventStream, from: nil) }
    return (.init(page: doc.index(for: p), x: at.x, y: at.y), m.flatMap { view.bounds.contains($0) ? into(CGRect(origin: view.convert($0, to: p), size: .zero), p).minX : nil })
  }
  /// 쪽의 한 자리를 화면의 위에서 f만큼 내려온 높이에 놓는다
  func align(_ s: Track.Spot, at f: CGFloat = 0.3) {
    guard let p = view.document?.page(at: s.page), let inner = view.documentView, let scroll = inner.enclosingScrollView else { return }
    following = true; defer { DispatchQueue.main.async { [weak self] in self?.following = false } }
    if !view.visiblePages.contains(p) { view.go(to: p); view.layoutDocumentView() }
    let h = view.bounds.height, at = view.convert(out(CGRect(x: s.x, y: s.y, width: 0, height: 0), p).origin, from: p), a = inner.convert(at, from: view), b = inner.convert(CGPoint(x: at.x, y: view.isFlipped ? h * f : h * (1 - f)), from: view)
    var o = scroll.contentView.bounds.origin; o.y += a.y - b.y
    scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(CGRect(origin: o, size: scroll.contentView.bounds.size)).origin); scroll.reflectScrolledClipView(scroll.contentView)
  }
  func flash(_ boxes: [Box]) {
    flashes.forEach { $0.page?.removeAnnotation($0) }; flashes = notes(boxes, NSColor.controlAccentColor.withAlphaComponent(0.45)); let mine = flashes
    if !mine.isEmpty { Task { [weak self] in try? await Task.sleep(for: .milliseconds(1100)); mine.forEach { $0.page?.removeAnnotation($0) }; if let self, flashes.first === mine.first { flashes = [] } } }
  }
  /// 쪽마다 하나씩, 화면에만 있는 형광 표시를 놓는다
  private func notes(_ boxes: [Box], _ color: NSColor) -> [PDFAnnotation] {
    Dictionary(grouping: boxes, by: \.page).compactMap { n, l in
      guard let p = view.document?.page(at: n) else { return nil }
      let rects = l.map { out($0.rect, p) }, all = rects.dropFirst().reduce(rects[0]) { $0.union($1) }, a = PDFAnnotation(bounds: all, forType: .highlight, withProperties: nil)
      a.color = color; a.isReadOnly = true; a.quadrilateralPoints = Mark.quads(rects, in: all); p.addAnnotation(a); return a
    }
  }
  /// 다른 언어 PDF에 칠한 문장을 이쪽의 같은 문장에 옅게 보여 준다.
  func mirror(_ list: [(id: String, color: String, boxes: [Box])]) {
    guard view.document != nil else { return }
    let now = Dictionary(list.map { ($0.id, Faint(color: $0.color, boxes: $0.boxes)) }) { a, _ in a }
    // 그대로인 것은 두어, 쪽을 괜히 다시 그리지 않는다
    mirrors.removeAll { m in if now[m.id] == faint[m.id] { return false }; m.note.page?.removeAnnotation(m.note); return true }
    for m in list where faint[m.id] != now[m.id] { mirrors += notes(m.boxes, NSColor(hex: m.color, alpha: 0.55)).map { (m.id, $0) } }
    faint = now
  }
  #if DEBUG
  var flashing: Int { flashes.count }
  func mirrorPoint() -> CGPoint? { mirrors.first.flatMap { m in m.note.page.flatMap { p in m.note.quadrilateralPoints.map { q in let c = q.prefix(4).map(\.pointValue); return view.convert(CGPoint(x: m.note.bounds.minX + (c[0].x + c[1].x) / 2, y: m.note.bounds.minY + (c[0].y + c[2].y) / 2), from: p) } } } }
  func mirrored() -> [String] { mirrors.map { "\($0.id.suffix(4)) \(($0.note.page.flatMap { view.document?.index(for: $0) } ?? -1) + 1)쪽" } }
  #endif
  /// 쪽의 한 자리를 화면 위쪽에 오게 한다. rect는 쪽의 왼쪽 위에서 잰다.
  private func show(_ rect: CGRect, on n: Int, above: CGFloat) {
    guard let p = view.document?.page(at: n) else { return }
    opening = false; reveal(out(rect, p), on: p, above: above, side: rect.width > 1)
  }
  /// 쪽 좌표의 상자를 화면 위쪽에 놓는다. 돌린 쪽은 화면에서 왼쪽 위가 되는 모서리가 다르다.
  private func reveal(_ r: CGRect, on p: PDFPage, above a: CGFloat, side: Bool) {
    let b = p.bounds(for: .cropBox)
    let to = switch ((p.rotation % 360) + 360) % 360 {
    case 90: CGPoint(x: max(b.minX, r.minX - a), y: b.minY)
    case 180: CGPoint(x: b.maxX, y: max(b.minY, r.minY - a))
    case 270: CGPoint(x: min(b.maxX, r.maxX + a), y: b.maxY)
    default: CGPoint(x: b.minX, y: min(b.maxY, r.maxY + a))
    }
    view.go(to: PDFDestination(page: p, at: to))
    // 크게 확대했을 때 오른쪽 단이 화면 밖에 남지 않게
    if side { let v = view.convert(r, from: p); if v.minX < 0 || v.maxX > view.bounds.width { view.go(to: r, on: p) } }
  }
  func zoom(_ by: CGFloat?) { if let by { view.autoScales = false; view.scaleFactor = min(max(view.scaleFactor * by, view.minScaleFactor), 8) } else { view.scaleFactor = 1 } }
  func fit() { view.autoScales = true }

  // MARK: 표시 그리기

  private func out(_ r: CGRect, _ p: PDFPage) -> CGRect { Mark.out(r, p) }
  private func into(_ r: CGRect, _ p: PDFPage) -> CGRect { let b = p.bounds(for: .cropBox); return CGRect(x: r.minX - b.minX, y: b.maxY - r.maxY, width: r.width, height: r.height) }

  /// PDF 위의 모양이 같은지. 메모의 글은 PDF에 보이지 않으므로, 그것만 바뀌면 쪽을 다시 그리지 않는다. 그림이 많은 쪽은 다시 그리는 데 오래 걸린다.
  private func looks(_ a: Mark, like b: Mark) -> Bool { a.page == b.page && a.shape == b.shape && a.color == b.color && a.width == b.width && a.rects == b.rects && a.strokes == b.strokes && (a.shape != .text || a.memo.isEmpty == b.memo.isEmpty) }
  /// 화면에만 그린다. PDF 파일은 바꾸지 않는다.
  private func draw(_ list: [Mark]) {
    let now = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    for (id, d) in drawn { if let m = now[id], looks(m, like: d.mark) { drawn[id]?.mark = m } else { d.note.page?.removeAnnotation(d.note); drawn[id] = nil } }
    for m in list where drawn[m.id] == nil { if let p = view.document?.page(at: m.page), let a = m.shape == .text ? Pin(m, on: p) : m.annotation(on: p) { p.addAnnotation(a); drawn[m.id] = (m, a) } }
    marks = list
    if case .mark(let id, _, _) = palette, now[id] == nil { palette = nil } else { follow() }
  }
  // MARK: 고르기

  /// 마우스를 떼면 고른 글이나 누른 표시 아래에 단추를 띄운다.
  func settle(click: CGPoint? = nil, released: Bool = false) {
    let chosen = view.currentSelection.map { !($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    if hasSelection != chosen { hasSelection = chosen }
    guard NSEvent.pressedMouseButtons == 0 else { return }
    if click != nil || chosen { desk?.touched(self) }
    // 펜을 골라 두었으면 마우스를 뗐을 때 바로 칠한다. 끄는 도중에는 칠하지 않는다.
    if released, chosen, !searchOwnsSelection, case .pen(let p)? = desk?.tool, canPaint { paint(p) }
    else if chosen, !searchOwnsSelection { palette = selectionRect().map { .selection($0) } } else if let click, let m = mark(at: click) { open(m); desk?.current = m.id } else if let click, let id = mirror(at: click) { palette = nil; desk?.current = id } else if let click, desk?.tool == .note, palette == nil, canStick { stick(at: click); desk?.tool = .select } else if click != nil || !isMark { palette = nil }
  }
  private var isMark: Bool { if case .mark = palette { true } else { false } }
  private var searchOwnsSelection: Bool { hit.map { h in hits.indices.contains(h) && view.currentSelection?.string == selection(hits[h])?.string } ?? false }
  private func mark(at v: CGPoint) -> Mark? {
    guard let p = view.page(for: v, nearest: false), let n = view.document?.index(for: p) else { return nil }
    let q = into(CGRect(origin: view.convert(v, to: p), size: .zero), p).origin
    return marks.last { $0.page == n && $0.rects.contains { $0.insetBy(dx: -2, dy: -2).contains(q) } }
  }
  private func mirror(at v: CGPoint) -> String? {
    guard let p = view.page(for: v, nearest: false) else { return nil }; let q = view.convert(v, to: p)
    return mirrors.first { m in m.note.page === p && (m.note.quadrilateralPoints ?? []).chunks(4).contains { c in let xs = c.map { $0.pointValue.x + m.note.bounds.minX }, ys = c.map { $0.pointValue.y + m.note.bounds.minY }; return q.x >= xs.min()! && q.x <= xs.max()! && q.y >= ys.min()! && q.y <= ys.max()! } }?.id
  }
  func open(_ m: Mark, memo: Bool = false) { view.clearSelection(); hasSelection = false; if let r = viewRect(m) { palette = .mark(m.id, r, memo: memo || m.shape == .text) } }
  func close() { palette = nil }
  /// 메모를 다 쓰면 카드를 닫고 입력을 PDF로 돌려준다
  func done() { palette = nil; DispatchQueue.main.async { [self] in if !view.isHidden { view.window?.makeFirstResponder(view) } } }
  func escape() { if palette != nil { palette = nil } else if desk?.tool != .select { desk?.tool = .select } else if searching { searching = false }; view.clearSelection() }

  private func flip(_ r: CGRect) -> CGRect { view.isFlipped ? r : CGRect(x: r.minX, y: view.bounds.height - r.maxY, width: r.width, height: r.height) }
  private func viewRect(_ m: Mark) -> CGRect? { view.document?.page(at: m.page).map { flip(view.convert(out(m.bounds, $0), from: $0)) } }
  private func selectionRect() -> CGRect? {
    guard let last = view.currentSelection?.selectionsByLine().last, let p = last.pages.last else { return nil }
    return flip(view.convert(last.bounds(for: p), from: p))
  }
  /// 스크롤하거나 확대해도 단추가 글을 따라간다.
  private func follow() {
    switch palette {
    case .selection: palette = selectionRect().map { .selection($0) }
    case .mark(let id, let old, let memo): if let m = marks.first(where: { $0.id == id }), let r = viewRect(m), r != old { palette = .mark(id, r, memo: memo) }
    case nil: break
    }
  }

  /// 고른 글. AI에 이 대목을 두고 물을 때 쓴다.
  var selected: String? { hasSelection ? view.currentSelection?.string.map(TextSearch.tidy) : nil }
  func ask() { let q = selected; palette = nil; desk?.ask(about: q) }

  // MARK: 칠하기

  var canPaint: Bool { hasSelection && objects != nil }
  /// 고른 글을 칠한다. memo를 주면 이어서 메모를 쓴다.
  func paint(_ pen: Pen, memo: Bool = false) {
    guard let s = view.currentSelection, let doc = view.document else { return }
    guard let objects else { editor.notice = "PDF를 아직 읽는 중입니다. 잠시 뒤 다시 해 보세요."; return }
    var by: [(page: Int, rects: [CGRect], text: String)] = []
    for line in s.selectionsByLine() { for p in line.pages {
      let r = into(line.bounds(for: p), p), n = doc.index(for: p); guard r.width > 0.5, r.height > 0.5 else { continue }
      if by.last?.page == n { by[by.count - 1].rects.append(r); by[by.count - 1].text += "\n" + (line.string ?? "") } else { by.append((n, [r], line.string ?? "")) }
    } }
    var made: String?
    editor.attempt {
      for part in by where objects.indices.contains(part.page) {
        // 같은 자리를 다시 칠하면 색만 바꾼다
        let all = part.rects.dropFirst().reduce(part.rects[0]) { $0.union($1) }
        if pen != .underline, let old = marks.first(where: { $0.page == part.page && $0.shape == .highlight && $0.rects.count == part.rects.count && abs($0.bounds.minX - all.minX) + abs($0.bounds.maxX - all.maxX) + abs($0.bounds.midY - all.midY) < 6 }) { editor.recolor(old.id, pen); made = old.id; continue }
        let id = try store.addMark(pen, to: file, page: part.page, object: objects[part.page], rects: part.rects, quote: TextSearch.tidy(part.text))
        editor.remember(id, nil, "\(pen.name) 표시"); made = id
      }
    }
    marks = (try? store.marks(file: file.id)) ?? marks; draw(marks)
    view.clearSelection(); hasSelection = false; palette = nil
    desk?.current = made
    if memo, let made, let m = marks.first(where: { $0.id == made }) { open(m, memo: true) }
  }
  func recolor(_ id: String, _ pen: Pen) { editor.recolor(id, pen) }
  func write(_ id: String, _ text: String) { editor.write(id, text) }
  func erase(_ id: String) { editor.erase(id); palette = nil }

  // MARK: 메모 붙이기

  var canStick: Bool { objects != nil && view.document != nil }
  /// 글이 없는 자리에도 메모를 붙인다. 자리를 주지 않으면 화면 가운데에 둔다.
  func stick(at v: CGPoint? = nil) {
    guard let objects else { editor.notice = "PDF를 아직 읽는 중입니다. 잠시 뒤 다시 해 보세요."; return }
    let q = v ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY); guard let p = view.page(for: q, nearest: true), let n = view.document?.index(for: p), objects.indices.contains(n) else { return }
    let b = p.bounds(for: .cropBox), at = into(CGRect(origin: view.convert(q, to: p), size: .zero), p).origin, spot = CGPoint(x: min(max(12, at.x), b.width - 12), y: min(max(12, at.y), b.height - 12))
    editor.attempt {
      let id = try store.addNote(to: file, page: n, object: objects[n], at: spot); editor.remember(id, nil, "메모 붙이기")
      marks = try store.marks(file: file.id); draw(marks); desk?.current = id
      if let m = marks.first(where: { $0.id == id }) { open(m, memo: true) }
    }
  }

  // MARK: 찾기

  private func look() {
    finding?.cancel(); let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { hits = []; hit = nil; looking = false; view.highlightedSelections = nil; return }
    looking = true
    finding = Task { [weak self, texts] in
      try? await Task.sleep(for: .milliseconds(180)); if Task.isCancelled { return }
      let pages = await texts?.value ?? [], found = await Task.detached { TextSearch.find(q, in: pages) }.value
      guard !Task.isCancelled, let self else { return }
      hits = found; looking = false
      let marked = found.prefix(1500).compactMap { h in self.selection(h).map { s in s.color = NSColor(srgbRed: 1, green: 0.84, blue: 0.2, alpha: 0.55); return s } }
      view.highlightedSelections = marked.isEmpty ? nil : marked
      // 지금 읽는 쪽에서 가장 가까운 뒤쪽부터 고른다
      hit = nil; if let k = found.firstIndex(where: { $0.page >= self.page }) ?? found.indices.first { pick(k) }
    }
  }
  private func selection(_ h: Hit) -> PDFSelection? { view.document?.page(at: h.page)?.selection(for: h.range) }
  func pick(_ k: Int) {
    guard hits.indices.contains(k), let s = selection(hits[k]) else { return }
    opening = false; hit = k; palette = nil; view.setCurrentSelection(s, animate: false); view.scrollSelectionToVisible(nil)
  }
  func step(_ by: Int) { if !hits.isEmpty { pick(((hit ?? (by > 0 ? -1 : 0)) + by + hits.count) % hits.count) } }
}

/// 마우스와 Esc를 Reader에 알리는 PDF 화면
final class PDFPaneView: PDFView {
  weak var reader: Reader?
  private var down = CGPoint.zero
  /// 누른 링크와 그때 있던 자리. PDFView가 먼저 화면을 옮기므로 누를 때 적어 둔다.
  private var pressed: (link: PDFAnnotation, from: Reader.Place?)?

  override func scrollWheel(with e: NSEvent) { reader?.opening = false; reader.map { $0.desk?.lead($0) }; super.scrollWheel(with: e) }
  override func mouseDown(with e: NSEvent) { reader?.opening = false; reader.map { $0.desk?.touched($0) }; down = convert(e.locationInWindow, from: nil); pressed = link(at: down).map { ($0, reader?.place()) }; super.mouseDown(with: e); released() }
  override func mouseUp(with e: NSEvent) { super.mouseUp(with: e); released() }
  /// PDFView는 끌기를 스스로 처리하고 돌아오기도 해서, 떼었는지는 다음 차례에 본다.
  private func released() {
    let last = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp && $0.window === window ? $0.locationInWindow : nil }
    DispatchQueue.main.async { [weak self] in
      guard let self, NSEvent.pressedMouseButtons == 0, let window else { return }
      let up = convert(last ?? window.mouseLocationOutsideOfEventStream, from: nil), still = abs(up.x - down.x) + abs(up.y - down.y) < 4
      if let p = pressed { pressed = nil; if still { follow(p.link, from: p.from); return } }
      reader?.settle(click: still ? up : nil, released: true)
    }
  }
  private func link(at v: CGPoint) -> PDFAnnotation? { page(for: v, nearest: false).flatMap { p in p.annotations.last { $0.type == "Link" && $0.bounds.insetBy(dx: -1, dy: -1).contains(convert(v, to: p)) } } }
  /// 인용이나 그림 번호를 누르면 있던 자리를 적어 두고 간다. 간 곳은 화면 위쪽에 앞뒤가 보이게 놓는다.
  func follow(_ a: PDFAnnotation, from: Reader.Place?) {
    guard let to = a.destination ?? (a.action as? PDFActionGoTo)?.destination, let p = to.page, let doc = document, let reader else { return }
    let b = p.bounds(for: .cropBox), n = doc.index(for: p), y = to.point.y == kPDFDestinationUnspecifiedValue ? 0 : max(0, b.maxY - min(to.point.y, b.maxY)), x = to.point.x == kPDFDestinationUnspecifiedValue ? 0 : max(0, to.point.x - b.minX)
    reader.desk?.leave(from); reader.close(); clearSelection()
    if y <= 0 { reader.go(page: n) } else { reader.opening = false; reader.align(.init(page: n, x: x, y: y), at: 0.25) }
    reader.desk?.arrived(reader, page: n, y: y)
  }
  /// 다른 탭이나 노트를 보는 동안에는 단축키를 받지 않는다
  override func performKeyEquivalent(with e: NSEvent) -> Bool { !isHiddenOrHasHiddenAncestor && super.performKeyEquivalent(with: e) }
  override func keyDown(with e: NSEvent) { if reader?.desk?.press(e) != true { super.keyDown(with: e) } }
  override func cancelOperation(_ sender: Any?) { reader?.escape() }
  override func menu(for e: NSEvent) -> NSMenu? {
    let m = super.menu(for: e) ?? NSMenu()
    guard let reader else { return m }
    if reader.canPaint {
      for (k, p) in Pen.allCases.enumerated() { m.insertItem(ActionItem(p.name) { reader.paint(p) }, at: k) }
      m.insertItem(ActionItem("메모 쓰기…") { reader.paint(.key, memo: true) }, at: Pen.allCases.count); m.insertItem(.separator(), at: Pen.allCases.count + 1)
    } else if reader.canStick {
      let at = convert(e.locationInWindow, from: nil); m.insertItem(ActionItem("여기에 메모 붙이기") { reader.stick(at: at) }, at: 0); m.insertItem(.separator(), at: 1)
      if let desk = reader.desk, desk.canGoBack { m.insertItem(ActionItem("뒤로") { desk.back() }, at: 1) }
    }
    return m
  }
}
final class ActionItem: NSMenuItem {
  private let run: () -> Void
  init(_ title: String, _ run: @escaping () -> Void) { self.run = run; super.init(title: title, action: #selector(fire), keyEquivalent: ""); target = self }
  required init(coder: NSCoder) { fatalError() }
  @objc private func fire() { run() }
}
extension Array { func chunks(_ n: Int) -> [ArraySlice<Element>] { stride(from: 0, to: count, by: n).map { self[$0..<Swift.min($0 + n, count)] } } }
extension Color { init(hex: String) { self.init(nsColor: NSColor(hex: hex)) } }
