import PaperKit
import PDFKit
import SwiftUI

/// 논문 탭. 왼쪽에 목차, 가운데에 PDF나 노트 전체, 오른쪽에 핵심 노트. 조작부는 내용 위에 떠 있다.
struct PaperView: View {
  @Environment(AppModel.self) private var model
  let id: String
  @Bindable var desk: Desk
  @Binding var side: Bool
  @AppStorage("showsMirrors") private var mirrors = true
  @AppStorage("sideWidth") private var width = 232.0
  @AppStorage("noteWidth") private var noteWidth = 310.0
  @State private var picked: GraphPick?
  @State private var number = ""

  private var panel: Bool { desk.showsNote && desk.mode != .note }
  var body: some View {
    Group {
      if let paper = model.paper(id), !model.files(of: id).isEmpty { scene(paper) } else { Blank(icon: "questionmark.folder", title: "논문을 찾을 수 없습니다", text: "삭제했거나 이 Mac에 없는 논문입니다.") }
    }
    .onChange(of: model.sync.arrived) { desk.refresh() }
    .onChange(of: model.wanted[id], initial: true) { reveal() }.onChange(of: model.wantedProof[id], initial: true) { reveal() }.onChange(of: desk.ready) { reveal() }
    .onChange(of: mirrors) { desk.redraw() }
  }

  private func scene(_ paper: Paper) -> some View {
    let files = model.files(of: id), langs = files.map(\.lang), front = model.tab == id
    return Flanks(left: side, right: panel, leftWidth: $width, rightWidth: $noteWidth) {
      ZStack(alignment: .top) {
        // 노트를 보는 동안에도 PDF는 그대로 두어, 돌아왔을 때 읽던 자리가 남는다
        SplitPair(files: desk.shown.compactMap { l in files.first { $0.lang == l } }) { pane($0, paper, front && desk.mode == .read) }
          .opacity(desk.mode == .read ? 1 : 0).allowsHitTesting(desk.mode == .read).accessibilityHidden(desk.mode != .read)
        if desk.mode == .note { NoteDocument(desk: desk, paper: paper) }
        if desk.mode == .summary { SummaryPage(desk: desk, paper: paper) }
        if desk.mode == .links { PaperGraph(paper: paper, pick: $picked) { model.open($0) } }
        VStack(spacing: 8) {
          PaperBar(desk: desk, paper: paper, langs: langs)
          if desk.mode == .read { if let r = desk.active, r.searching { FindBar(reader: r, langs: langs, desk: desk).id(r.file.id) }; if let p = desk.resume { ResumeBar(place: p) { desk.resume(p) } close: { desk.resume = nil } } }
        }
        if desk.mode == .read, let r = desk.active { ToolBar(desk: desk, reader: r).padding(.bottom, 14).frame(maxHeight: .infinity, alignment: .bottom) }
      }
    } leading: {
      if let r = desk.active { PaperSidebar(desk: desk, reader: r).id(r.file.id) } else { Color.clear }
    } trailing: {
      if desk.mode == .links { GraphPanel(pick: $picked, center: id) { model.open($0) } } else {
        VStack(spacing: 0) {
          // 요약을 크게 보는 동안에는 옆에 노트나 대화를 둔다
          let page = desk.mode == .summary, now = page && desk.panel == .summary ? .note : desk.panel
          Pill(label: "옆 패널", options: Desk.Panel.allCases.filter { !page || $0 != .summary }.map { ($0, $0.rawValue) }, value: Binding(get: { now }, set: { desk.panel = $0 }), wide: true).padding(10)
          switch now { case .note: NotePanel(desk: desk); case .summary: SummaryPanel(desk: desk, id: paper.id, kept: paper.keptHere); case .ask: AskPanel(desk: desk, id: paper.id, kept: paper.keptHere) }
        }
      }
    }
    .onChange(of: langs, initial: true) { desk.keep(langs) }
    .alert("쪽으로 이동", isPresented: $desk.asksPage) {
      TextField("쪽", text: $number); Button("이동") { if let n = Int(number), let r = desk.active { desk.leave(); desk.mode = .read; r.go(page: min(max(1, n), r.count) - 1) }; number = "" }.keyboardShortcut(.defaultAction); Button("취소", role: .cancel) { number = "" }
    } message: { Text("1부터 \(desk.active?.count ?? 1)까지") }
    .alert(desk.editor.notice ?? "", isPresented: Binding(get: { desk.editor.notice != nil }, set: { if !$0 { desk.editor.notice = nil } })) { Button("확인") {} }
  }
  /// 그래프에서 고른 근거 문장을 보여 준다. 노트를 다 만든 뒤에야 자리를 안다.
  private func reveal() {
    if let e = model.wantedProof[id], desk.ready { model.wantedProof[id] = nil; desk.show(e.proof, from: e.lang) }
    if let m = model.wanted[id], desk.ready { model.wanted[id] = nil; if let r = desk.row(m) { desk.show(r) } }
  }

  @ViewBuilder private func pane(_ f: PaperFile, _ paper: Paper, _ seen: Bool) -> some View {
    // arrived를 읽어 두어야 PDF를 받자마자 다시 그린다
    let _ = model.sync.arrived
    if model.store.has(f) {
      let here = paper.places[model.device]
      PDFScene(desk: desk, file: f, page: here?.lang == f.lang ? here!.page : 0, seen: seen)
    } else {
      Group {
        if model.sync.phase == .on && !model.sync.offline { ProgressView("PDF를 받는 중") } else { Blank(icon: "icloud.slash", title: "이 PDF는 아직 이 Mac에 없습니다", text: "연결되면 받습니다.") }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).task { model.sync.want(f) }
    }
  }
}

/// 위에 뜨는 막대: 뒤로와 원문·번역, 보기, 동작
private struct PaperBar: View {
  @Bindable var desk: Desk
  let paper: Paper, langs: [Lang]
  @State private var width = 900.0
  var body: some View {
    let float = desk.mode == .read, tight = width < (langs.count > 1 && float ? 780 : 640)
    ZStack {
      HStack(spacing: 8) {
        HStack(spacing: 0) {
          IconButton("뒤로", "chevron.backward", keys: "⌘[") { desk.back() }.disabled(!desk.canGoBack)
          IconButton("앞으로", "chevron.forward", keys: "⌘]") { desk.forward() }.disabled(!desk.canGoForward)
        }.padding(2).glass(lifted: float)
        if langs.count > 1 && float {
          if tight {
            Menu { Picker("읽을 PDF", selection: reading) { Text("원문").tag(0); Text("번역").tag(1); Text("나란히").tag(2) }.pickerStyle(.inline).labelsHidden() } label: { Text(["원문", "번역", "나란히"][reading.wrappedValue]).font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).frame(height: 28).glass() }.menuStyle(.button).buttonStyle(.plain).fixedSize()
          } else { Pill(label: "읽을 PDF", options: [(0, "원문"), (1, "번역"), (2, "나란히")], value: reading, floating: true) }
        }
        Spacer(minLength: 8)
        HStack(spacing: 0) {
          IconButton("본문에서 찾기", "magnifyingglass", keys: "⌘F", on: desk.active?.searching == true) { if desk.active?.searching == true { desk.active?.searching = false } else { desk.find() } }
          Menu { ExportButtons(desk: desk, title: paper.title); Divider(); Button("PDF 프린트…") { desk.print() } } label: { MenuFace(name: "내보내기", icon: "square.and.arrow.up") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("내보내기")
          Menu { PaperActions(ids: [paper.id]) } label: { MenuFace(name: "더 보기", icon: "ellipsis") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("이 논문으로 할 일")
          IconButton(desk.mode == .links ? "연결 패널" : "핵심 노트 패널", "sidebar.trailing", keys: "⌥⌘N") { desk.showsNote.toggle() }.disabled(desk.mode == .note)
        }.padding(2).glass(lifted: float)
      }
      // 좁으면 가운데에 두지 않고 오른쪽 묶음 옆에 붙인다
      Pill(label: "보기", options: Desk.Mode.allCases.map { ($0, $0.rawValue) }, value: $desk.mode, floating: float, wide: tight).fixedSize().offset(x: tight ? (langs.count > 1 && float ? 4 : -28) : 0)
    }
    .padding(.horizontal, 10).padding(.top, 8).onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
  }
  private var reading: Binding<Int> { Binding(get: { desk.both ? 2 : desk.lang == .en ? 0 : 1 }, set: { $0 == 2 ? desk.sideBySide() : desk.pick?($0 == 0 ? .en : .ko) }) }
}

/// 아래에 뜨는 도구 막대. 펜을 골라 두면 글을 긋는 대로 칠해진다.
private struct ToolBar: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var still
  @Bindable var desk: Desk
  let reader: Reader
  @AppStorage("lastPen") private var last = Pen.key.rawValue
  private var marking: Bool { if case .pen(let p) = desk.tool { p != .underline } else { false } }
  var body: some View {
    ViewThatFits(in: .horizontal) { bar(full: true); bar(full: false) }.padding(.horizontal, 10).animation(still ? nil : .snappy(duration: 0.2), value: desk.tool)
  }
  private func bar(full: Bool) -> some View {
    let tool = desk.tool
    return HStack(spacing: 2) {
      IconButton("선택", "cursorarrow", on: desk.tool == .select) { desk.tool = .select }
      IconButton("형광펜", "highlighter", on: marking) { desk.tool = marking ? .select : .pen(Pen(rawValue: last) ?? .key) }
      if marking {
        ForEach(Pen.highlights) { p in
          let on = tool == .pen(p)
          Button { desk.tool = .pen(p); last = p.rawValue } label: { HStack(spacing: 6) { Circle().fill(Color(hex: p.color)).strokeBorder(.black.opacity(0.18)).frame(width: 17, height: 17); if on { Text(p.name).font(.system(size: 13, weight: .semibold)).fixedSize() } }.padding(.leading, on ? 7 : 5.5).padding(.trailing, on ? 11 : 5.5).frame(height: 28) }
            .buttonStyle(RoundStyle(on: on, tinted: false, shape: Capsule(style: .circular))).help(p.name).accessibilityLabel("형광펜 \(p.name)").accessibilityAddTraits(on ? .isSelected : [])
        }
      }
      IconButton("밑줄", "underline", on: desk.tool == .pen(.underline)) { desk.tool = desk.tool == .pen(.underline) ? .select : .pen(.underline) }
      IconButton("메모 붙이기", "text.bubble", on: desk.tool == .note) { desk.tool = desk.tool == .note ? .select : .note }
      line
      IconButton("실행 취소", "arrow.uturn.backward", keys: "⌘Z") { desk.undo.undo() }.disabled(model.undoState.undo == nil)
      IconButton("다시 실행", "arrow.uturn.forward", keys: "⇧⌘Z") { desk.undo.redo() }.disabled(model.undoState.redo == nil)
      if full {
        line
        IconButton("축소", "minus.magnifyingglass", keys: "⌘-") { reader.zoom(1 / 1.2) }
        IconButton("확대", "plus.magnifyingglass", keys: "⌘+") { reader.zoom(1.2) }
        IconButton("창에 맞추기", "arrow.left.and.right", keys: "⌘9") { reader.fit() }
      }
      line
      Button { desk.asksPage = true } label: { Text(reader.count > 0 ? "\(reader.page + 1) / \(reader.count)" : "").font(.system(size: 12, weight: .medium)).monospacedDigit().padding(.horizontal, 10).frame(height: 28) }.buttonStyle(RoundStyle(shape: Capsule(style: .circular))).help("쪽으로 이동 (⌥⌘G)").accessibilityLabel("\(reader.count)쪽 가운데 \(reader.page + 1)쪽")
    }.padding(4).glass().fixedSize()
  }
  private var line: some View { Rectangle().fill(Theme.separator).frame(width: 1, height: 18).padding(.horizontal, 4) }
}

/// 본문에서 찾는 막대
private struct FindBar: View {
  @Bindable var reader: Reader
  let langs: [Lang], desk: Desk
  @FocusState private var typing: Bool
  private var none: Bool { !reader.search.trimmingCharacters(in: .whitespaces).isEmpty && !reader.looking && reader.hits.isEmpty }
  var body: some View {
    HStack(spacing: 4) {
      SearchField(prompt: reader.file.lang == .ko ? "번역본에서 찾기" : "본문에서 찾기", text: $reader.search, focus: $typing, submit: { reader.step(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1); typing = true }, cancel: { reader.searching = false; reader.focus() }).frame(minWidth: 120, idealWidth: 230, maxWidth: 230)
      Text(reader.search.trimmingCharacters(in: .whitespaces).isEmpty ? "" : reader.looking ? "찾는 중" : none ? "없음" : "\((reader.hit ?? 0) + 1) / \(reader.hits.count)").font(.callout12).foregroundStyle(Theme.label2).monospacedDigit().frame(minWidth: 56).fixedSize()
      if none, langs.count > 1 { Button(reader.file.lang == .en ? "번역에서 찾기" : "원문에서 찾기") { let q = reader.search, to: Lang = reader.file.lang == .en ? .ko : .en; reader.searching = false; desk.pick?(to); Task { for _ in 0..<40 where desk.readers[to] == nil { try? await Task.sleep(for: .milliseconds(50)) }; desk.readers[to]?.searching = true; desk.readers[to]?.search = q } }.buttonStyle(CapsuleStyle()).fixedSize() }
      IconButton("이전", "chevron.up", keys: "⇧⌘G") { reader.step(-1) }.disabled(reader.hits.isEmpty)
      IconButton("다음", "chevron.down", keys: "⌘G") { reader.step(1) }.disabled(reader.hits.isEmpty)
      IconButton("찾기 닫기", "xmark", keys: "Esc") { reader.searching = false; reader.focus() }
    }
    .padding(4).glass().padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .trailing)
    .onAppear { Task { typing = true } }.onChange(of: reader.asksFind) { typing = true }
  }
}

/// 한 편이면 창에 꽉 채우고, 두 편이면 반씩 나눈다. 가운데 선을 끌어 폭을 바꾼다.
struct SplitPair<Pane: View>: View {
  let files: [PaperFile]
  @ViewBuilder let pane: (PaperFile) -> Pane
  @AppStorage("pairRatio") private var ratio = 0.5
  var body: some View {
    GeometryReader { g in
      HStack(spacing: 0) {
        ForEach(files) { f in
          let first = f.id == files.first?.id
          pane(f).frame(width: files.count < 2 ? g.size.width : max(0, (g.size.width - 1) * (first ? ratio : 1 - ratio)))
          if first && files.count > 1 {
            Rectangle().fill(Theme.separator).frame(width: 1).overlay { Color.clear.frame(width: 9).contentShape(.rect).pointerStyle(.columnResize)
              .gesture(DragGesture(coordinateSpace: .named("pair")).onChanged { ratio = min(0.75, max(0.25, $0.location.x / g.size.width)) }).onTapGesture(count: 2) { ratio = 0.5 } }
              .zIndex(1).accessibilityLabel("두 PDF의 폭").accessibilityValue("\(Int(ratio * 100))%").accessibilityAdjustableAction { ratio = min(0.75, max(0.25, ratio + ($0 == .increment ? 0.05 : -0.05))) }
          }
        }
      }.coordinateSpace(.named("pair"))
    }
  }
}

/// PDF 하나와 그 위에 뜨는 단추
struct PDFScene: View {
  let desk: Desk, file: PaperFile, page: Int, seen: Bool
  @State private var reader: Reader?
  var body: some View {
    ZStack(alignment: .topLeading) {
      Theme.desk
      if let reader {
        PDFPane(view: reader.view, hidden: !seen)
        if reader.failed { Blank(icon: "exclamationmark.triangle", title: "PDF를 열지 못했습니다", text: "파일이 깨졌거나 암호가 걸려 있습니다.") }
        PaletteLayer(reader: reader)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear { reader = desk.reader(file, at: page) }
  }
}
struct ExportButtons: View {
  let desk: Desk?, title: String
  var body: some View {
    let ai = AppModel.shared.ai, doc = desk.flatMap { ai.saved[$0.paper] }
    Button("표시를 담은 PDF…") { desk?.exportPDF(title) }
    Button("핵심 노트 (Markdown)…") { desk?.exportNote(title) }.disabled(desk?.note.rows.isEmpty ?? true)
    Button("AI 요약 (Markdown)…") { if let doc { desk?.exportSummary(title, doc) } }.disabled(doc == nil)
  }
}
struct PDFPane: NSViewRepresentable {
  let view: PDFPaneView, hidden: Bool
  func makeNSView(context: Context) -> PDFPaneView { view.isHidden = hidden; return view }
  /// 보이지 않는 PDF는 단축키와 마우스를 받지 않게 정말로 숨긴다
  func updateNSView(_ v: PDFPaneView, context: Context) { if v.isHidden != hidden { v.isHidden = hidden } }
}
struct ResumeBar: View {
  let place: Place, go: () -> Void, close: () -> Void
  var body: some View {
    HStack(spacing: 10) {
      Text("\(place.name)에서 \(place.page + 1)쪽까지 읽었습니다.").lineLimit(1)
      Button("이어 읽기", action: go).buttonStyle(CapsuleStyle(prime: true))
      IconButton("닫기", "xmark", action: close)
    }.padding(.leading, 16).padding(5).glass()
  }
}
/// 논문 탭의 연결: 이 논문을 가운데에 두고 이어진 논문만 보여 준다
struct PaperGraph: View {
  @Environment(AppModel.self) private var model
  let paper: Paper
  @Binding var pick: GraphPick?
  let open: (String) -> Void
  var body: some View {
    let hints = model.hints(among: Set(model.library.papers.map(\.id)), focus: paper.id).map(\.link), links = model.library.links(of: paper.id) + hints, near = links.map { $0.other(than: paper.id) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    GraphBoard(papers: [paper] + near.compactMap(model.paper), links: links, faint: Set(hints.map(\.id)), colors: GraphBoard.colors(model.library), center: paper.id, pick: $pick, open: { if $0 != paper.id { open($0) } })
      .background(Theme.bg)
      .overlay(alignment: .bottom) {
        if links.isEmpty {
          VStack(spacing: 10) { Text(model.library.papers.count < 2 ? "라이브러리에 논문을 더 넣으면 이을 수 있습니다." : "아직 이어진 논문이 없습니다.").foregroundStyle(Theme.label2); if model.library.papers.count > 1 { Button("연결 추가…") { model.sheet = .link(nil, paper: paper.id) }.buttonStyle(CapsuleStyle()) } }.padding(.bottom, 60)
        }
      }
  }
}
