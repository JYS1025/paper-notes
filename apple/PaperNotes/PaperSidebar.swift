import PaperKit
import PDFKit
import SwiftUI

struct PaperSidebar: View {
  enum Tab: String, CaseIterable { case outline = "목차", pages = "쪽", marks = "표시" }
  let desk: Desk, reader: Reader
  @AppStorage("paperSidebar") private var tab = Tab.outline

  var body: some View {
    VStack(spacing: 0) {
      if !reader.search.trimmingCharacters(in: .whitespaces).isEmpty { hits } else {
        Pill(label: "사이드바", options: Tab.allCases.map { ($0, $0.rawValue) }, value: $tab, wide: true).padding(10)
        Group { switch tab { case .outline: outline; case .pages: Thumbnails(view: reader.view); case .marks: marks } }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      Rectangle().fill(Theme.separator).frame(height: 0.5); SyncStatus().padding(6)
    }
  }
  private func empty(_ title: String, _ text: String) -> some View { VStack(spacing: 6) { Text(title).font(.headline); Text(text).font(.callout12).foregroundStyle(Theme.label2).multilineTextAlignment(.center) }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity) }

  private var lines: [(item: OutlineItem, depth: Int)] { func spread(_ l: [OutlineItem], _ d: Int) -> [(OutlineItem, Int)] { l.flatMap { [($0, d)] + spread($0.children ?? [], d + 1) } }; return spread(reader.outline, 0) }
  @ViewBuilder private var outline: some View {
    if reader.outline.isEmpty { empty("목차가 없습니다", desk.ready ? "본문에서도 절 제목을 찾지 못했습니다." : "본문에서 절 제목을 찾고 있습니다.") } else {
      let now = reader.section, all = lines
      ScrollViewReader { scroll in
        ScrollView {
          LazyVStack(spacing: 1) {
            ForEach(all, id: \.item.id) { l in SideRow(title: l.item.title, on: now == l.item.id, indent: CGFloat(l.depth) * 13, lines: 3) { desk.leave(); desk.mode = .read; reader.go(l.item) } trail: { Text("\(l.item.page + 1)") }.id(l.item.id) }
          }.padding(.horizontal, 8).padding(.bottom, 12)
        }.onChange(of: reader.section) { if let s = reader.section { withAnimation { scroll.scrollTo(s) } } }.onAppear { if let s = reader.section { scroll.scrollTo(s, anchor: .center) } }
      }
    }
  }

  private var selected: String? { if case .mark(let id, _, _) = reader.palette { id } else { nil } }
  @ViewBuilder private var marks: some View {
    if reader.marks.isEmpty { empty("아직 표시가 없습니다", "글을 고르면 색을 고르는 단추가 나옵니다. 아래 막대에서 형광펜을 골라 두고 그어도 됩니다.") } else {
      let chosen = [selected, desk.current], all = reader.marks
      ScrollViewReader { list in
        ScrollView {
          LazyVStack(spacing: 1) {
            ForEach(all) { m in
              Card(on: chosen.contains(m.id)) { desk.leave(); desk.mode = .read; desk.current = m.id; reader.go(m) } content: {
                HStack(spacing: 6) { Circle().fill(Color(hex: m.color)).strokeBorder(.black.opacity(0.18)).frame(width: 10, height: 10); Text(m.name); Spacer(); Text("\(m.page + 1)쪽").monospacedDigit() }.font(.sub).foregroundStyle(Theme.label2)
                if !m.quote.isEmpty { Text(m.quote).lineLimit(2) }
                if !m.memo.isEmpty { Text(m.memo).fontWeight(.semibold).lineLimit(4) }
              }.id(m.id).contextMenu { Button("표시 지우기", role: .destructive) { reader.erase(m.id) } }
            }
          }.padding(.horizontal, 8).padding(.bottom, 12)
        }.onChange(of: selected) { if let selected { withAnimation { list.scrollTo(selected) } } }
      }
    }
  }
  private var hits: some View {
    let now = reader.hit, some = Array(reader.hits.prefix(500))
    return ScrollViewReader { list in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 1) {
          Text(reader.looking ? "찾는 중" : reader.hits.isEmpty ? "찾은 곳이 없습니다" : "찾은 곳 \(reader.hits.count)개").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.label2).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
          // 흔한 낱말은 수천 곳에서 나온다
          ForEach(some) { h in
            Card(on: now == h.id) { desk.mode = .read; reader.pick(h.id) } content: { Text("\(h.page + 1)쪽").font(.sub).foregroundStyle(Theme.label2); (Text(h.before) + Text(h.match).bold() + Text(h.after)).lineLimit(2) }.id(h.id)
          }
          if reader.hits.count > 500 { Text("처음 500곳만 보여 줍니다. 더 구체적인 말로 찾아 보세요.").font(.sub).foregroundStyle(Theme.label2).padding(10) }
        }.padding(.horizontal, 8).padding(.bottom, 12)
      }.onChange(of: reader.hit) { if let h = reader.hit { list.scrollTo(h) } }
    }
  }
}
/// 여러 줄짜리 목록 한 칸
private struct Card<Content: View>: View {
  let on: Bool, action: () -> Void
  @ViewBuilder let content: Content
  @State private var hover = false
  var body: some View {
    Button(action: action) { VStack(alignment: .leading, spacing: 3) { content }.font(.row).multilineTextAlignment(.leading).padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect(cornerRadius: 8)).background(on ? Theme.fill2 : hover ? Theme.fill : .clear, in: .rect(cornerRadius: 8)) }
      .buttonStyle(.plain).onHover { hover = $0 }.accessibilityAddTraits(on ? .isSelected : [])
  }
}
struct Thumbnails: NSViewRepresentable {
  let view: PDFView
  func makeNSView(context: Context) -> PDFThumbnailView { let t = PDFThumbnailView(); t.thumbnailSize = NSSize(width: 130, height: 180); t.maximumNumberOfColumns = 1; t.backgroundColor = .clear; t.allowsDragging = false; t.pdfView = view
    // 처음 보일 때도 지금 읽는 쪽이 보이게 한다
    DispatchQueue.main.async { NotificationCenter.default.post(name: .PDFViewPageChanged, object: view) }; return t }
  func updateNSView(_ v: PDFThumbnailView, context: Context) {}
}
