import PDFKit
import PaperKit
import SwiftUI
import UniformTypeIdentifiers

/// 사이드바에서 고른 것
enum Filter: Hashable, RawRepresentable {
  case all, status(Status), folder(String), graph
  init?(rawValue v: String) { if v == "all" { self = .all } else if v == "graph" { self = .graph } else if let s = Status(rawValue: v) { self = .status(s) } else { self = .folder(v) } }
  var rawValue: String { switch self { case .all: "all"; case .status(let s): s.rawValue; case .folder(let f): f; case .graph: "graph" } }
}
/// 논문을 폴더로 끌 때 건네는 것
struct PaperRef: Codable, Transferable { var ids: [String]; static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .paperRef) } }
extension UTType { static let paperRef = UTType(exportedAs: "io.github.jys1025.papernotes.paper") }

struct LibraryView: View {
  enum Sort: String { case recent, title }
  @Environment(AppModel.self) private var model
  @Binding var side: Bool
  @AppStorage("filter") private var filter = Filter.all
  @AppStorage("sort") private var sort = Sort.recent
  @AppStorage("sideWidth") private var width = 232.0
  @AppStorage("graphWidth") private var panelWidth = 290.0
  @AppStorage("showsGraphPanel") private var showsPanel = true
  @State private var search = ""
  @State private var mentioned: Set<String> = []
  @State private var hovering = false
  @State private var pick: GraphPick?
  /// 화살표와 ⇧누름의 기준이 되는 줄
  @State private var anchor: String?
  @State private var reach: String?
  @FocusState private var searching: Bool
  @FocusState private var listing: Bool

  private var title: String { switch filter { case .all: "전체 논문"; case .status(let s): s.name; case .folder(let id): model.library.folders.first { $0.id == id }?.name ?? "전체 논문"; case .graph: model.graph.folder.flatMap { id in model.library.folders.first { $0.id == id }?.name } ?? "전체 그래프" } }
  private var folder: String? { if case .folder(let id) = filter { id } else { nil } }
  private var query: String { search.trimmingCharacters(in: .whitespaces) }
  private var shown: [Paper] {
    let all: [Paper] = switch filter { case .all: model.library.papers; case .status(let s): model.library.papers.filter { $0.status == s }; case .folder(let f): model.library.papers(in: f); case .graph: model.graph.folder.map { model.library.papers(in: $0) } ?? model.library.papers }
    let q = query, some = q.isEmpty ? all : all.filter { p in [p.title, p.authors, p.year].contains { $0.localizedStandardContains(q) } || mentioned.contains(p.id) }
    return some.sorted { a, b in sort == .title ? a.title.localizedStandardCompare(b.title) == .orderedAscending : (max(a.openedAt, a.createdAt), a.id) > (max(b.openedAt, b.createdAt), b.id) }
  }

  var body: some View {
    let list = shown
    Flanks(left: side, right: filter == .graph && showsPanel, leftWidth: $width, rightWidth: $panelWidth) {
      VStack(spacing: 0) {
        header(list)
        if filter == .graph {
          LibraryGraph(search: search, found: query.isEmpty ? nil : Set(list.map(\.id)), pick: $pick) { model.open($0) }
        } else { papers(list).overlay { empty(list) } }
      }
      .overlay { if hovering { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.blue, style: StrokeStyle(lineWidth: 3, dash: [9, 6])).background(Theme.bg.opacity(0.8), in: .rect(cornerRadius: 20)).overlay { Text("놓으면 라이브러리에 넣습니다").font(.title2) }.padding(10).allowsHitTesting(false) } }
      .dropDestination(for: URL.self) { urls, _ in model.add(urls, folder: folder); return true } isTargeted: { hovering = $0 }
    } leading: { Sidebar(filter: $filter) } trailing: { GraphPanel(pick: $pick) { model.open($0) } }
    .task(id: search) { mentioned = query.count < 2 ? [] : (try? model.store.papersMentioning(query)) ?? [] }
    .onChange(of: filter, initial: true) { model.selection = []; anchor = nil; model.shownFolder = folder }
    .onChange(of: pick) { if filter == .graph { if case .paper(let p) = pick { model.selection = [p] } else { model.selection = [] } } }
    .onChange(of: model.showsGraph, initial: true) { if model.showsGraph { model.showsGraph = false; filter = .graph } }
  }

  // MARK: 머리

  private func header(_ list: [Paper]) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) { name(list); Spacer(minLength: 12); tools(list); add }
      VStack(spacing: 10) { HStack(spacing: 8) { name(list); Spacer(minLength: 12); add }; HStack(spacing: 8) { tools(list); Spacer(minLength: 0) } }
    }.padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 12)
  }
  @ViewBuilder private func name(_ list: [Paper]) -> some View {
    Text(title).font(.title1).lineLimit(1).frame(idealWidth: 130).accessibilityAddTraits(.isHeader)
    Text(model.adding > 0 ? "PDF \(model.adding)개 넣는 중" : "\(list.count)편").foregroundStyle(Theme.label2).lineLimit(1).padding(.top, 5).fixedSize()
    if model.adding > 0 { ProgressView().controlSize(.small) }
  }
  @ViewBuilder private var add: some View { if filter != .graph { Button { model.sheet = .add(folder: folder) } label: { Label("PDF 추가", systemImage: "plus") }.buttonStyle(CapsuleStyle(prime: true)).fixedSize().help("PDF 추가 (⌘O)") } }
  @ViewBuilder private func tools(_ list: [Paper]) -> some View {
    if filter == .graph { graphTools(list) } else { Pill(label: "정렬", options: [(Sort.recent, "최근"), (.title, "제목")], value: $sort) }
    SearchField(prompt: "제목, 메모 검색", text: $search, focus: $searching, cancel: { listing = true }).frame(minWidth: 120, idealWidth: 200, maxWidth: 200)
  }
  @ViewBuilder private func graphTools(_ list: [Paper]) -> some View {
    let on = model.graph.relation != nil || model.graph.folder != nil
    Menu {
      Picker("관계", selection: Binding(get: { model.graph.relation }, set: { model.graph.relation = $0 })) { Text("모든 관계").tag(Relation?.none); ForEach(Relation.allCases) { Text($0.name).tag(Relation?.some($0)) } }.pickerStyle(.inline)
      Picker("폴더", selection: Binding(get: { model.graph.folder }, set: { model.graph.folder = $0 })) { Text("모든 폴더").tag(String?.none); ForEach(model.library.folders.sorted { $0.order < $1.order }) { Text($0.name).tag(String?.some($0.id)) } }.pickerStyle(.inline)
    } label: { MenuFace(name: "걸러 보기", icon: "line.3.horizontal.decrease", on: on) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("관계와 폴더로 걸러 보기")
    IconButton("모양 다시 잡기", "arrow.trianglehead.2.clockwise.rotate.90") { model.graph.settle(list, model.library.links, fresh: true) }
    IconButton("옆 패널", "sidebar.trailing") { showsPanel.toggle() }
  }

  // MARK: 목록

  private func papers(_ list: [Paper]) -> some View {
    let chosen = model.selection, opened = Set(model.tabs), first = list.first?.id
    return ScrollViewReader { scroll in
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(list) { p in
            PaperRow(paper: p, on: chosen.contains(p.id), open: opened.contains(p.id), line: p.id != first)
              .onTapGesture { tap(p, list) }.draggable(PaperRef(ids: chosen.contains(p.id) ? Array(chosen) : [p.id])) { Text(chosen.contains(p.id) && chosen.count > 1 ? "논문 \(chosen.count)편" : p.title).lineLimit(1).padding(8).background(.regularMaterial, in: .capsule) }
              .contextMenu { PaperActions(ids: chosen.contains(p.id) ? chosen : [p.id]) }.id(p.id)
          }
        }.padding(.horizontal, 12).padding(.bottom, model.selection.isEmpty ? 24 : 76)
      }
      .contentShape(.rect).onTapGesture { model.selection = []; listing = true }
      .contextMenu { Button("PDF 추가…") { model.sheet = .add(folder: folder) } }
      .focusable(interactions: .edit).focusEffectDisabled().focused($listing)
      .onKeyPress(keys: [.upArrow, .downArrow]) { k in move(k.key == .downArrow ? 1 : -1, k.modifiers.contains(.shift), list); if let reach { withAnimation(.snappy(duration: 0.15)) { scroll.scrollTo(reach) } }; return .handled }
      .onKeyPress(.return) { openAll(list) }.onKeyPress(.escape) { if model.selection.isEmpty { return .ignored }; model.selection = []; return .handled }
      .onCommand(#selector(NSResponder.selectAll(_:))) { model.selection = Set(list.map(\.id)) }
    }
    .overlay(alignment: .bottom) { if !model.selection.isEmpty { picked(list).padding(.bottom, 14).transition(.move(edge: .bottom).combined(with: .opacity)) } }
    .animation(.snappy(duration: 0.2), value: model.selection.isEmpty)
  }
  /// 그냥 누르면 열고, ⌘이나 ⇧를 누른 채 누르면 여러 편을 고른다
  private func tap(_ p: Paper, _ list: [Paper]) {
    listing = true; let m = NSApp.currentEvent?.modifierFlags ?? []
    if m.contains(.command) { model.selection.formSymmetricDifference([p.id]); anchor = p.id; reach = p.id } else if m.contains(.shift) { extend(to: p.id, list) } else { model.selection = []; anchor = p.id; reach = p.id; model.open(p.id) }
  }
  private func extend(to id: String, _ list: [Paper]) {
    let ids = list.map(\.id); guard let a = ids.firstIndex(of: anchor ?? id), let b = ids.firstIndex(of: id) else { return }
    if anchor == nil { anchor = id }; reach = id; model.selection = Set(ids[min(a, b)...max(a, b)])
  }
  private func move(_ by: Int, _ more: Bool, _ list: [Paper]) {
    guard !list.isEmpty else { return }; let now = reach.flatMap { r in list.firstIndex { $0.id == r } }
    let to = list[min(list.count - 1, max(0, now.map { model.selection.isEmpty ? $0 : $0 + by } ?? (by > 0 ? 0 : list.count - 1)))].id
    if more { extend(to: to, list) } else { model.selection = [to]; anchor = to; reach = to }
  }
  private func openAll(_ list: [Paper]) -> KeyPress.Result {
    let ids = list.map(\.id).filter(model.selection.contains); guard let last = ids.last else { return .ignored }
    ids.dropLast().forEach { model.open($0, behind: true) }; model.open(last); model.selection = []; return .handled
  }
  /// 고른 논문으로 할 일
  private func picked(_ list: [Paper]) -> some View {
    HStack(spacing: 4) {
      Text("\(model.selection.count)편 고름").font(.system(size: 13, weight: .semibold)).monospacedDigit().padding(.leading, 12).padding(.trailing, 6)
      Button("열기") { _ = openAll(list) }.buttonStyle(CapsuleStyle())
      Menu { PaperActions(ids: model.selection) } label: { MenuFace(name: "더 보기", icon: "ellipsis") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("고른 논문으로 할 일")
      IconButton("고르기 끝내기", "xmark", keys: "Esc") { model.selection = [] }
    }.padding(5).glass()
  }

  /// 비어 있는 까닭과 다음에 할 일
  private var hint: String {
    let s = model.sync
    if s.phase == .out { return "PDF를 이 창에 끌어다 놓거나, 로그인해서 다른 기기의 논문을 불러오세요." }
    if s.offline { return "서버에 연결하지 못해 다른 기기의 논문을 아직 불러오지 못했습니다." }
    if !s.error.isEmpty { return s.error }
    if s.last == nil { return "다른 기기의 논문이 있는지 확인하고 있습니다." }
    return "\(s.email) 계정으로 서버에 올라온 논문이 없습니다. PDF를 이 창에 끌어다 놓거나, 논문을 넣은 기기에서도 이 계정으로 로그인했는지 확인하세요."
  }
  @ViewBuilder private func empty(_ list: [Paper]) -> some View {
    if model.loaded && list.isEmpty {
      if !search.isEmpty { Blank(icon: "magnifyingglass", title: "찾은 논문이 없습니다", text: "다른 낱말로 찾아보세요.") } else if model.library.papers.isEmpty {
        Blank(icon: "doc.text", title: "아직 논문이 없습니다", text: hint) {
          Button("PDF 추가") { model.sheet = .add(folder: folder) }.buttonStyle(CapsuleStyle())
          if model.sync.phase == .out { SettingsLink { Text("로그인") }.buttonStyle(CapsuleStyle()) }
        }
      } else { Blank(icon: "folder", title: "이곳에는 논문이 없습니다", text: folder != nil ? "전체 논문에서 논문을 이 폴더로 끌어다 놓으세요." : filter == .status(.done) ? "다 읽은 논문을 이곳으로 끌어다 놓거나, 논문 메뉴에서 ‘읽음으로 표시’를 누르세요." : "") }
    }
  }
}
/// 비어 있는 화면
struct Blank<Actions: View>: View {
  let icon: String, title: String, text: String
  @ViewBuilder var actions: Actions
  var body: some View {
    VStack(spacing: 8) {
      Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(Theme.label3).padding(.bottom, 4)
      Text(title).font(.title2); if !text.isEmpty { Text(text).foregroundStyle(Theme.label2).multilineTextAlignment(.center).frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true) }
      HStack { actions }.padding(.top, 8)
    }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
extension Blank where Actions == EmptyView { init(icon: String, title: String, text: String) { self.init(icon: icon, title: title, text: text) { EmptyView() } } }
/// 메뉴를 여는 둥근 단추의 얼굴
struct MenuFace: View {
  let name: String, icon: String
  var on = false
  @State private var hover = false
  var body: some View { Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).frame(width: 28, height: 28).background(on ? Theme.blue : hover ? Theme.fill : .clear, in: .circle).contentShape(.circle).onHover { hover = $0 }.accessibilityLabel(name) }
}

/// 논문 한 줄: 첫 쪽, 제목, 그 아래 정보
private struct PaperRow: View {
  @Environment(AppModel.self) private var model
  let paper: Paper, on: Bool, open: Bool, line: Bool
  @State private var hover = false
  var body: some View {
    HStack(spacing: 14) {
      Cover(paper: paper)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 7) { Text(paper.title).font(.system(size: 13, weight: .bold)).lineLimit(2).multilineTextAlignment(.leading); if paper.keptHere { Image(systemName: "lock").imageScale(.small).foregroundStyle(Theme.label2).help("이 기기에만 보관").accessibilityLabel("이 기기에만 보관") } }
        Text(info).font(.callout12).foregroundStyle(Theme.label2).lineLimit(1)
      }.frame(maxWidth: .infinity, alignment: .leading)
      if let d = paper.openedDate { Text(d, format: .relative(presentation: .named)).font(.callout12).foregroundStyle(Theme.label3).lineLimit(1).fixedSize().help("마지막으로 읽음: \(d.formatted(date: .long, time: .shortened))") }
      Menu { PaperActions(ids: [paper.id]) } label: { MenuFace(name: "\(paper.title) 메뉴", icon: "ellipsis") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
    .padding(10).contentShape(.rect(cornerRadius: 12))
    .background(on ? Theme.blue.opacity(0.16) : hover ? Theme.fill : .clear, in: .rect(cornerRadius: 12))
    .overlay(alignment: .top) { if line && !hover && !on { Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, 68).padding(.trailing, 10) } }
    .onHover { hover = $0 }
    .accessibilityElement(children: .combine).accessibilityLabel("\(paper.title), \(info)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.open(paper.id) }
  }
  private var info: String { [paper.authors, paper.year, paper.status.name, paper.langs.count > 1 ? "원문과 번역" : paper.langs == [.ko] ? "번역" : "", paper.marks > 0 ? "표시 \(paper.marks)개" : "", paper.folderNames].filter { !$0.isEmpty }.joined(separator: ", ") }
}
/// 첫 쪽의 작은 그림. 종이라서 어두운 화면에서도 희다.
private struct Cover: View {
  @Environment(AppModel.self) private var model
  let paper: Paper
  @State private var image: CGImage?
  private static let kept = NSCache<NSString, CGImage>()
  var body: some View {
    let files = model.files(of: paper.id), file = files.first { $0.lang == .en } ?? files.first
    ZStack { Color.white; if let image { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill).frame(width: 44, height: 57, alignment: .top) } else { Image(systemName: "doc.text").foregroundStyle(.black.opacity(0.25)) } }
      .frame(width: 44, height: 57).clipShape(.rect(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.18), lineWidth: 0.5)).shadow(color: .black.opacity(0.13), radius: 2, y: 1).accessibilityHidden(true)
      .task(id: "\(file?.id ?? "")\(model.sync.arrived)") {
        guard image == nil, let file, model.store.has(file) else { return }
        if let c = Self.kept.object(forKey: file.id as NSString) { image = c; return }
        let url = model.store.url(of: file), c = await Task.detached(priority: .utility) { Self.draw(url) }.value
        if let c { Self.kept.setObject(c, forKey: file.id as NSString); image = c }
      }
  }
  private nonisolated static func draw(_ url: URL) -> CGImage? {
    guard let p = CGPDFDocument(url as CFURL)?.page(at: 1) else { return nil }
    let turned = p.rotationAngle % 180 != 0, b = p.getBoxRect(.cropBox), w = turned ? b.height : b.width, h = turned ? b.width : b.height, z = 132 / max(w, 1), size = CGSize(width: 132, height: max(1, min(400, (h * z).rounded())))
    guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.setFillColor(.white); c.fill(CGRect(origin: .zero, size: size)); c.scaleBy(x: z, y: z); c.concatenate(p.getDrawingTransform(.cropBox, rect: CGRect(x: 0, y: 0, width: w, height: h), rotate: 0, preserveAspectRatio: true)); c.drawPDFPage(p); return c.makeImage()
  }
}

struct Sidebar: View {
  @Environment(AppModel.self) private var model
  @Binding var filter: Filter
  @State private var over: String?
  /// 접어 둔 폴더
  @State private var shut: Set<String> = []

  private typealias Branch = (folder: Folder, count: Int, kids: [(folder: Folder, count: Int)])
  var body: some View {
    let tree: [Branch] = model.library.children(of: nil).map { f in (f, model.library.papers(in: f.id).count, model.library.children(of: f.id).map { ($0, model.library.papers(in: $0.id).count) }) }
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 1) {
          heading("라이브러리")
          row("전체 논문", "books.vertical", .all, model.library.papers.count); state(.reading, "book"); state(.todo, "clock"); state(.done, "checkmark.circle"); row("전체 그래프", "point.3.connected.trianglepath.dotted", .graph, nil)
          HStack { heading("폴더"); Spacer(); IconButton("새 폴더", "folder.badge.plus", keys: "⇧⌘N", size: 26) { model.sheet = .folder(nil) }.padding(.top, 8) }
          if model.library.folders.isEmpty { Text("폴더를 만들면 논문을 주제별로 모을 수 있습니다.").font(.callout12).foregroundStyle(Theme.label2).padding(.horizontal, 10).padding(.top, 2) }
          ForEach(tree, id: \.folder.id) { f, count, kids in
            HStack(spacing: 0) {
              Group { if kids.isEmpty { Color.clear } else { Button { withAnimation(.snappy(duration: 0.18)) { shut.formSymmetricDifference([f.id]) } } label: { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.label3).rotationEffect(.degrees(shut.contains(f.id) ? 0 : 90)).frame(width: 18, height: 32).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(shut.contains(f.id) ? "펼치기" : "접기") } }.frame(width: 18, height: 32)
              folder(f, count)
            }
            if !shut.contains(f.id) { ForEach(kids, id: \.folder.id) { folder($0.folder, $0.count).padding(.leading, 36) } }
          }
        }.padding(.horizontal, 8).padding(.bottom, 12)
      }
      Rectangle().fill(Theme.separator).frame(height: 0.5); SyncStatus().padding(6)
    }.contextMenu { Button("새 폴더…") { model.sheet = .folder(nil) } }
  }
  private func heading(_ t: String) -> some View { Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.label2).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4).accessibilityAddTraits(.isHeader) }
  private func count(_ s: Status) -> Int { model.library.papers.count { $0.status == s } }
  private func row(_ t: String, _ icon: String, _ f: Filter, _ n: Int?) -> some View { SideRow(title: t, icon: icon, on: filter == f) { filter = f } trail: { if let n { Text("\(n)") } } }
  /// 읽기 상태. 논문을 끌어다 놓으면 그 상태로 바뀐다.
  private func state(_ s: Status, _ icon: String) -> some View {
    SideRow(title: s.name, icon: icon, on: filter == .status(s), target: over == s.rawValue) { filter = .status(s) } trail: { Text("\(count(s))") }
      .dropDestination(for: PaperRef.self) { refs, _ in model.set(s, Set(refs.flatMap(\.ids))); return true } isTargeted: { over = $0 ? s.rawValue : over == s.rawValue ? nil : over }
  }
  private func folder(_ f: Folder, _ count: Int) -> some View {
    SideRow(title: f.name, icon: "folder", on: filter == .folder(f.id), target: over == f.id) { filter = .folder(f.id) } trail: { Text("\(count)") }
      .dropDestination(for: PaperRef.self) { refs, _ in model.attempt { try model.store.setFolder(f.id, on: true, papers: refs.flatMap(\.ids)) }; return true } isTargeted: { over = $0 ? f.id : over == f.id ? nil : over }
      .contextMenu {
        Button("그래프로 보기") { model.graph.folder = f.id; filter = .graph }
        Button("폴더 편집…") { model.sheet = .folder(f) }
        Divider()
        Button("폴더 삭제", role: .destructive) { if filter == .folder(f.id) { filter = .all }; model.delete(.folder, [f.id]) }
      }
  }
}

/// 논문 메뉴. 오른쪽 누름 메뉴와 메뉴 막대가 함께 쓴다.
struct PaperActions: View {
  @Environment(AppModel.self) private var model
  let ids: Set<String>
  var shortcuts = false

  var body: some View {
    let papers = ids.compactMap(model.paper), one = papers.count == 1 ? papers[0] : nil
    if model.tab.map({ !ids.contains($0) }) ?? true {
      Button("열기") { ids.dropFirst().forEach { model.open($0, behind: true) }; if let f = ids.first { model.open(f) } }
      if one != nil, model.tab == nil { Button("뒤에 열어 두기") { ids.forEach { model.open($0, behind: true) } } }
    }
    if !papers.isEmpty, !papers.allSatisfy({ $0.status == .done }) { Button("읽음으로 표시") { model.set(.done, ids) } }
    Menu("상태") { ForEach(Status.allCases, id: \.self) { s in Toggle(s.name, isOn: Binding(get: { !papers.isEmpty && papers.allSatisfy { $0.status == s } }, set: { if $0 { model.set(s, ids) } })) } }
    Menu("폴더") {
      ForEach(model.library.folders.sorted { $0.order < $1.order }) { f in
        Toggle(f.name, isOn: Binding(get: { !papers.isEmpty && papers.allSatisfy { $0.folderIds.contains(f.id) } }, set: { on in model.attempt { try model.store.setFolder(f.id, on: on, papers: ids) } }))
      }
      if !model.library.folders.isEmpty { Divider() }
      Button("새 폴더…") { model.sheet = .folder(nil) }
    }
    Divider()
    if let one {
      Button("정보 편집…") { model.sheet = .info(one.id) }.keyboardShortcut(shortcuts ? KeyboardShortcut("i") : nil)
      if one.langs.count < 2 { Button(one.langs.contains(.ko) ? "원문 PDF 추가…" : "번역 PDF 추가…") { model.sheet = .translation(one.id) } } else {
        Button("문장 짝 파일 추가…") { model.sheet = .translation(one.id) }.help("번역을 만들 때 함께 받은 pairs.json")
        Button("원문과 번역 따로 두기") { model.separate(one.id, undo: model.undo) }
      }
      Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting(model.files(of: one.id).filter(model.store.has).map(model.store.url)) }.disabled(!model.files(of: one.id).contains(where: model.store.has))
    }
    if papers.count == 2, papers.allSatisfy({ $0.langs.count == 1 }), papers[0].langs != papers[1].langs { Button("원문과 번역으로 묶기") { model.bundle(papers[0].id, papers[1].id, undo: model.undo) } }
    if let one { Button("연결 추가…") { model.sheet = .link(nil, paper: one.id) }.keyboardShortcut(shortcuts ? KeyboardShortcut("k") : nil).disabled(model.library.papers.count < 2) }
    Toggle("이 기기에만 보관", isOn: Binding(get: { !papers.isEmpty && papers.allSatisfy(\.keptHere) }, set: { model.keep(ids, $0) })).help("켜면 서버와 다른 기기에서 지웁니다")
    Divider()
    // 메모를 쓰다가 ⌘⌫를 누르면 줄을 지우려는 것이다. 논문 탭에서는 이 단축키를 두지 않는다.
    Button("삭제", role: .destructive) { if shortcuts, NSApp.currentEvent?.type == .keyDown, let t = NSApp.keyWindow?.firstResponder as? NSText { t.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:))) } else { model.delete(.paper, ids) } }.keyboardShortcut(shortcuts && model.tab == nil ? KeyboardShortcut(.delete) : nil)
  }
}
