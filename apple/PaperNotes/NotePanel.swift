import PaperKit
import SwiftUI

/// 논문 탭의 오른쪽에 뜨는 핵심 노트
struct NotePanel: View {
  @Bindable var desk: Desk
  var body: some View {
    ScrollViewReader { scroll in
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text("핵심 노트").font(.title2)
          if !desk.note.rows.isEmpty { Text(desk.counts).font(.callout12).foregroundStyle(Theme.label2).padding(.top, 2) }
          NoteList(desk: desk, by: .paper, translated: false, wide: false, inset: 8)
        }.padding(.horizontal, 16).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
      }
      .overlay { NoteEmpty(desk: desk) }
      .onChange(of: desk.current) { if let c = desk.current { withAnimation { scroll.scrollTo(c, anchor: .center) } } }
      .onChange(of: desk.note.rows.count) { if let c = desk.current { withAnimation { scroll.scrollTo(c, anchor: .center) } } }
      .onChange(of: desk.beside) { if let b = desk.beside, desk.mode == .read { withAnimation { scroll.scrollTo(b, anchor: .top) } } }
    }
  }
}

/// 핵심 노트 전체
struct NoteDocument: View {
  @Bindable var desk: Desk
  let paper: Paper
  @AppStorage("noteBy") private var by = NoteList.By.paper
  @AppStorage("noteTranslated") private var translated = false
  @State private var width = 900.0
  var body: some View {
    ScrollViewReader { scroll in
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text(paper.title).font(.title1).textSelection(.enabled)
          Text([paper.authors, paper.year, desk.counts].filter { !$0.isEmpty }.joined(separator: ", ")).foregroundStyle(Theme.label2).padding(.top, 4)
          if !desk.note.rows.isEmpty {
            HStack(spacing: 16) {
              Text("내 표시와 메모").font(.title2); Spacer()
              if paper.langs.count > 1 { Toggle("번역도 함께 보기", isOn: $translated).toggleStyle(.checkbox) }
              Pill(label: "묶는 기준", options: NoteList.By.allCases.map { ($0, $0.rawValue) }, value: $by)
            }.padding(.top, 24)
          }
          NoteList(desk: desk, by: by, translated: translated, wide: width > 700, inset: 12)
        }.padding(.horizontal, 36).padding(.top, 66).padding(.bottom, 80).frame(maxWidth: 1040, alignment: .leading).onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }.frame(maxWidth: .infinity)
      }
      .background(Theme.bg).overlay { NoteEmpty(desk: desk) }
      .onAppear { if let c = desk.current { scroll.scrollTo(c, anchor: .center) } }
    }
  }
}
private struct NoteEmpty: View {
  let desk: Desk
  var body: some View {
    if !desk.ready { ProgressView("문장을 나누는 중").controlSize(.small).font(.callout12) } else if desk.note.rows.isEmpty {
      Blank(icon: "highlighter", title: "아직 표시한 곳이 없습니다", text: "읽기에서 문장을 고르고 색을 누르면, 앞뒤 문장과 함께 이곳에 정리됩니다.")
    }
  }
}
extension Desk { var counts: String { "표시 \(note.rows.count)개, 메모 \(note.rows.count { !$0.mark.memo.isEmpty })개" } }

struct NoteList: View {
  enum By: String, CaseIterable { case paper = "논문 순서", kind = "종류별" }
  let desk: Desk, by: By, translated: Bool, wide: Bool, inset: CGFloat
  private struct Group: Identifiable { var title: String, page: Int?, rows: [NoteRow]; var id: String { title + (rows.first?.id ?? "") } }
  private var groups: [Group] {
    let all = desk.note.rows
    if by == .kind { return (Pen.highlights.map { p in Group(title: p.name, page: nil, rows: all.filter { $0.mark.pen == p }) } + [Group(title: "그 밖의 표시", page: nil, rows: all.filter { !Pen.highlights.contains($0.mark.pen ?? .underline) })]).filter { !$0.rows.isEmpty } }
    return all.reduce(into: []) { out, r in let t = r.section.isEmpty ? "본문" : r.section; if out.last?.title == t { out[out.count - 1].rows.append(r) } else { out.append(Group(title: t, page: r.page, rows: [r])) } }
  }
  var body: some View {
    let past = Dictionary(grouping: desk.note.past, by: \.mark), two = desk.note.texts.count > 1
    ForEach(groups) { g in
      HStack(alignment: .firstTextBaseline) { Text(g.title); Spacer(); if let p = g.page { Text("\(p + 1)쪽").font(.callout12).foregroundStyle(Theme.label2) } }
        .font(.system(size: 13, weight: .bold)).padding(.top, 22).padding(.bottom, 7).accessibilityAddTraits(.isHeader)
      Rectangle().fill(Theme.label3).frame(height: 1)
      ForEach(g.rows) { r in NoteLine(desk: desk, row: r, past: past[r.id] ?? [], info: info(r, two), translated: translated, wide: wide, inset: inset).id(r.id); Rectangle().fill(Theme.separator).frame(height: 0.5) }
    }
  }
  private func info(_ r: NoteRow, _ two: Bool) -> String {
    [by == .kind ? "" : r.mark.name, by == .kind ? r.page.map { "\($0 + 1)쪽" } ?? "" : "", two && r.lang == .ko ? "번역본에서 표시" : "", r.missing ? "원문 문장을 찾지 못함" : "", r.unsure ? "짝 확인 필요" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
  }
}

/// 노트 한 줄: 앞뒤 문장과 칠한 대목, 그 아래 메모
struct NoteLine: View {
  let desk: Desk, row: NoteRow, past: [PastMemo], info: String, translated: Bool, wide: Bool, inset: CGFloat
  @State private var older = false
  private var on: Bool { desk.current == row.id }

  private var quote: AttributedString {
    var out = AttributedString(); func add(_ s: String, _ f: (inout AttributedString) -> Void = { _ in }) { var a = AttributedString(s); f(&a); out += a }
    if !row.before.isEmpty { add(row.before + " ") { $0.foregroundColor = Theme.label2 } }
    for p in row.parts {
      add(p.text) { a in
        if !p.on { a.foregroundColor = row.parts.count == 1 ? .primary : Theme.label2; return }
        a.foregroundColor = .primary
        switch row.mark.shape { case .highlight: a.backgroundColor = Theme.ink(row.mark); case .strikeout: a.strikethroughStyle = .single; default: a.underlineStyle = .single }
      }
    }
    if row.parts.isEmpty { add("글자가 없는 자리의 표시") { $0.foregroundColor = Theme.label2 } }
    if !row.after.isEmpty { add(" " + row.after) { $0.foregroundColor = Theme.label2 } }
    return out
  }
  var body: some View {
    let turn = wide ? AnyLayout(Columns(gap: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
    turn {
      Button { desk.show(row) } label: {
        VStack(alignment: .leading, spacing: 6) {
          Text(quote).font(.system(size: wide ? 16 : 14, design: row.missing ? .default : .serif)).lineSpacing(wide ? 6 : 4)
          if (translated || row.unsure) && !row.other.isEmpty && !row.missing { Text(row.other).font(.system(size: wide ? 15 : 13)).lineSpacing(4).foregroundStyle(Theme.label2) }
          if !info.isEmpty { Text(info).font(.callout12).foregroundStyle(Theme.label2) }
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
      }.buttonStyle(.plain).help("PDF에서 이 대목 보기")
      VStack(alignment: .leading, spacing: 6) {
        if row.mark.shape != .ink || !row.mark.memo.isEmpty { MemoLine(desk: desk, mark: row.mark) }
        if !past.isEmpty {
          Button("다른 기기에서 쓴 메모 \(past.count)개") { older = true }.buttonStyle(.plain).foregroundStyle(Theme.blueText).font(.callout12)
            .popover(isPresented: $older, arrowEdge: .leading) { PastMemos(past: past) { desk.editor.restore($0); older = false } }
        }
      }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
    .font(.row).padding(.vertical, wide ? 15 : 11).padding(.horizontal, inset)
    .background(on ? Theme.blue.opacity(0.1) : .clear, in: .rect(cornerRadius: 10)).padding(.horizontal, -inset)
    .contextMenu {
      Button("PDF에서 보기") { desk.show(row) }
      Button("복사") { let t = row.parts.map(\.text).joined(); NSPasteboard.general.clearContents(); NSPasteboard.general.setString(row.mark.memo.isEmpty ? t : "\(t)\n\n\(row.mark.memo)", forType: .string) }
      if row.mark.shape == .highlight { Menu("색") { ForEach(Pen.highlights) { p in Toggle(p.name, isOn: Binding(get: { row.mark.pen == p }, set: { if $0 { desk.editor.recolor(row.id, p) } })) } } }
      Divider()
      Button("표시 지우기", role: .destructive) { desk.editor.erase(row.id) }
    }
  }
}
/// 넓은 화면에서 왼쪽에 원문, 오른쪽에 메모를 3 대 2로 놓는다
struct Columns: Layout {
  let gap: CGFloat
  private func widths(_ w: CGFloat) -> [CGFloat] { [(w - gap) * 0.6, (w - gap) * 0.4] }
  func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let w = p.width ?? 700; return CGSize(width: w, height: zip(subviews, widths(w)).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0)
  }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = b.minX; for (v, w) in zip(subviews, widths(b.width)) { v.place(at: CGPoint(x: x, y: b.minY), proposal: .init(width: w, height: nil)); x += w + gap }
  }
}
/// 메모를 보여 주고, 누르면 그 자리에서 고친다
private struct MemoLine: View {
  let desk: Desk, mark: Mark
  @State private var open = false
  @State private var text = ""
  @FocusState private var typing: Bool
  var body: some View {
    if open {
      TextField("메모", text: $text, prompt: Text("이 대목에 대한 메모"), axis: .vertical).textFieldStyle(.plain).lineLimit(1...12).fontWeight(.semibold).focused($typing).padding(.horizontal, 8).padding(.vertical, 6)
        .background(Theme.fill, in: .rect(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.blue.opacity(0.55), lineWidth: 2.5))
        .onAppear { text = mark.memo; Task { typing = true } }.onSubmit(save).onExitCommand { text = mark.memo; open = false }
        .onChange(of: typing) { if !typing { save() } }.onDisappear(perform: save)
        // 앱을 끄거나 다른 앱으로 넘어가도 쓰던 메모가 남게 한다
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in save() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in save() }
    } else {
      Button { open = true } label: { Text(mark.memo.isEmpty ? "메모 쓰기" : mark.memo).fontWeight(mark.memo.isEmpty ? .regular : .semibold).foregroundStyle(mark.memo.isEmpty ? AnyShapeStyle(Theme.blueText) : AnyShapeStyle(.primary)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
        .buttonStyle(.plain).accessibilityHint("눌러서 고칩니다")
    }
  }
  private func save() { guard open else { return }; open = false; desk.editor.write(mark.id, text) }
}
/// 두 기기에서 같은 메모를 고쳐 밀려난 쪽
private struct PastMemos: View {
  let past: [PastMemo], back: (PastMemo) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("다른 기기에서 쓴 메모").font(.headline)
      Text("같은 메모를 두 기기에서 고쳐 나중에 쓴 내용이 남았습니다. 밀려난 내용은 30일 동안 보관합니다.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      ForEach(past) { p in Divider(); Text(p.memo).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); Button("이 메모로 되돌리기") { back(p) } }
    }.padding(16).frame(width: 320)
  }
}
