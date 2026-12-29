import PaperKit
import SwiftUI

/// 고른 글이나 칠한 곳 바로 아래에 단추를 놓는다. 아래가 좁으면 위에 놓는다.
struct PaletteLayer: View {
  let reader: Reader
  @State private var size = CGSize.zero

  var body: some View {
    GeometryReader { g in
      if let p = reader.palette, p.rect.maxY > 0, p.rect.minY < g.size.height {
        // 위아래에 떠 있는 막대를 피한다
        let below = p.rect.maxY + 8 + size.height < g.size.height - 62
        content(p)
          .padding(5).glass(RoundedRectangle(cornerRadius: 19, style: .continuous))
          .fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
          .offset(x: min(max(8, p.rect.minX), max(8, g.size.width - size.width - 8)), y: below ? p.rect.maxY + 8 : max(Reader.inset + 4, p.rect.minY - size.height - 8))
      }
    }
  }
  @ViewBuilder private func content(_ p: Palette) -> some View {
    switch p {
    case .selection:
      HStack(spacing: 2) {
        ForEach(Pen.highlights) { pen in Swatch(pen: pen, on: false) { reader.paint(pen) } }
        Rectangle().fill(Theme.separator).frame(width: 1, height: 18).padding(.horizontal, 3)
        IconButton("밑줄", "underline", keys: "⌃⌘U") { reader.paint(.underline) }
        IconButton("칠하고 메모 쓰기", "text.bubble", keys: "⌃⌘N") { reader.paint(.key, memo: true) }
        IconButton("이 대목에 대해 AI에 묻기", "sparkles", keys: "⌥⌘A") { reader.ask() }
      }
    case .mark(let id, _, let memo): if let m = reader.marks.first(where: { $0.id == id }) { MarkCard(reader: reader, mark: m, focus: memo).id(id) }
    }
  }
}
struct Swatch: View {
  let pen: Pen, on: Bool, action: () -> Void
  var body: some View {
    Button(action: action) { HStack(spacing: 6) { Circle().fill(Color(hex: pen.color)).strokeBorder(.black.opacity(0.18)).frame(width: 16, height: 16); Text(pen.name).fontWeight(on ? .semibold : .regular) }.font(.row).padding(.leading, 7).padding(.trailing, 10).frame(height: 28) }
      .buttonStyle(RoundStyle(on: on, tinted: false, shape: Capsule(style: .circular)))
      .help("\(pen.name) (⌃\(Pen.highlights.firstIndex(of: pen)! + 1))").accessibilityAddTraits(on ? .isSelected : [])
  }
}
/// 칠한 곳을 눌렀을 때: 색 바꾸기, 메모, 지우기
struct MarkCard: View {
  let reader: Reader, mark: Mark, focus: Bool
  @State private var text = ""
  @FocusState private var typing: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 2) {
        if mark.shape == .highlight { ForEach(Pen.highlights) { pen in Swatch(pen: pen, on: mark.pen == pen) { reader.recolor(mark.id, pen) } } } else { Text(mark.name).foregroundStyle(Theme.label2).padding(.leading, 10) }
        Spacer(minLength: 12)
        if !mark.quote.isEmpty { IconButton("이 대목에 대해 AI에 묻기", "sparkles") { typing = false; reader.close(); reader.desk?.ask(about: mark.quote) } }
        IconButton("표시 지우기", "trash") { typing = false; reader.erase(mark.id) }
      }
      if mark.shape != .ink {
        TextField("메모", text: $text, prompt: Text("이 대목에 대한 메모"), axis: .vertical).textFieldStyle(.plain).font(.row).lineLimit(2...8).focused($typing).padding(.horizontal, 11).padding(.vertical, 8)
          .background(Theme.fill, in: .rect(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.blue.opacity(typing ? 0.55 : 0), lineWidth: 2.5))
          .onSubmit { save(); reader.done() }.onExitCommand { text = mark.memo; reader.done() }
      }
    }
    .frame(width: 340)
    .onAppear { text = mark.memo; if focus { Task { typing = true } } }
    .onDisappear(perform: save)
    // 앱을 끄거나 다른 앱으로 넘어가도 쓰던 메모가 남게 한다
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in save() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in save() }
    .onChange(of: mark.memo) { if !typing { text = mark.memo } }
  }
  private func save() { if mark.shape != .ink { reader.write(mark.id, text) } }
}
