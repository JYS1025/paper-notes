import AppKit
import PaperKit
import SwiftUI

/// 논문 탭의 오른쪽에 뜨는 AI 요약
struct SummaryPanel: View {
  @Environment(AppModel.self) private var model
  let desk: Desk, id: String, kept: Bool
  var body: some View {
    let ready = model.ai.saved[id] != nil && !model.ai.isWorking(id)
    ScrollView { SummaryContent(desk: desk, id: id, kept: kept, wide: false).padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 24)
      .overlay(alignment: .topTrailing) { if ready { IconButton("넓은 화면에서 보고 고치기", "arrow.up.left.and.arrow.down.right", keys: "⌘4", size: 24) { desk.mode = .summary }.padding(.trailing, 10).padding(.top, 5) } }
    }
  }
}
/// 넓은 화면에서 보고 고치는 요약 문서
struct SummaryPage: View {
  let desk: Desk, paper: Paper
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Text(paper.title).font(.title1).textSelection(.enabled)
        let about = [paper.authors, paper.year].filter { !$0.isEmpty }.joined(separator: ", "); if !about.isEmpty { Text(about).foregroundStyle(Theme.label2).padding(.top, 4) }
        SummaryContent(desk: desk, id: paper.id, kept: paper.keptHere, wide: true).padding(.top, 18)
      }.padding(.horizontal, 36).padding(.top, 66).padding(.bottom, 80).frame(maxWidth: 800, alignment: .leading).frame(maxWidth: .infinity)
    }.background(Theme.bg)
  }
}

/// 요약의 상태에 따라 시작 화면, 쓰는 중, 문서를 보여 준다
private struct SummaryContent: View {
  @Environment(AppModel.self) private var model
  let desk: Desk, id: String, kept: Bool, wide: Bool
  var body: some View {
    let ai = model.ai, work = ai.works[id], busy = ai.isWorking(id), doc = ai.saved[id], parts = work?.parts ?? []
    VStack(alignment: .leading, spacing: 0) {
      if busy { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(parts.isEmpty ? "논문을 읽고 있습니다" : "쓰고 있습니다").foregroundStyle(Theme.label2); Spacer(); Button("멈추기") { ai.stop(id) }.buttonStyle(CapsuleStyle()) }.padding(.bottom, 6) }
      if let e = work?.error, !busy { Trouble(error: e, title: "요약을 만들지 못했습니다") { make(noted: doc?.noted ?? !desk.note.rows.isEmpty) }.padding(.bottom, 14) }
      if busy { Draft(parts: parts, wide: wide) } else if let doc, !doc.parts.isEmpty {
        if wide { tools(doc).padding(.bottom, 4) }
        SummaryBody(desk: desk, id: id, doc: doc, wide: wide)
        foot(doc).padding(.top, 24)
      } else { start }
    }.frame(maxWidth: .infinity, alignment: .leading).onAppear { ai.load(id) }.modifier(ClaudeWatch())
  }

  private func make(noted: Bool) { if let (l, d) = desk.source { model.ai.summarize(id, d, l, note: noted ? desk.note : nil, undo: desk.undo) } }
  private func say(_ t: String) -> some View { Text(t).foregroundStyle(Theme.label2).fixedSize(horizontal: false, vertical: true) }

  /// 아직 요약이 없을 때
  @ViewBuilder private var start: some View {
    let ai = model.ai, n = desk.note.rows.count
    VStack(alignment: .leading, spacing: 12) {
      if !wide { Text("AI 요약").font(.title2) }
      if Gate.shuts(ai, kept) { Gate(kept: kept) } else {
        say("논문을 읽고 문제, 방법, 결과, 한계와 구현에 쓸 세부를 문서로 정리합니다. 줄마다 근거가 된 곳으로 갈 수 있고, 다 만든 뒤에는 마음대로 고칠 수 있습니다.")
        if n > 0 { say("내 메모를 반영하면 표시한 대목을 더 자세히 쓰고, ‘의문’으로 칠한 곳에는 답하거나 연구 질문으로 발전시킵니다.") }
        Buttons { if n > 0 { Button("내 메모를 반영해 만들기") { make(noted: true) }.buttonStyle(CapsuleStyle(prime: true)); Button("논문만 보고 만들기") { make(noted: false) }.buttonStyle(CapsuleStyle()) } else { Button("요약 만들기") { make(noted: false) }.buttonStyle(CapsuleStyle(prime: true)) } }.disabled(!desk.ready || desk.note.texts.isEmpty)
        say(n > 0 ? "논문의 글을 \(ai.engine.firm)에 보냅니다. 메모를 반영할 때는 표시와 메모 \(n)개도 함께 보냅니다." : "단추를 누르면 논문의 글을 \(ai.engine.firm)에 보냅니다.").font(.callout12); PlanLine()
      }
    }.padding(.top, 6)
  }
  private func tools(_ doc: Summary) -> some View {
    let ai = model.ai, shut = !ai.isOn || kept || !desk.ready || desk.note.texts.isEmpty
    return Buttons {
      if !wide { Button("크게 보기") { desk.mode = .summary }.buttonStyle(CapsuleStyle()).help("넓은 화면에서 보고 고치기 (⌘4)") }
      Menu {
        Button("내 메모를 반영해 만들기") { make(noted: true) }.disabled(desk.note.rows.isEmpty); Button("논문만 보고 만들기") { make(noted: false) }
        if doc.hasMine { Divider(); Text("내가 쓰거나 고친 줄은 남습니다") }
      } label: { HStack(spacing: 4) { Text("다시 만들기"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) } }.menuStyle(.button).buttonStyle(CapsuleStyle()).menuIndicator(.hidden).fixedSize().disabled(shut)
      Button("복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(doc.markdown, forType: .string) }.buttonStyle(CapsuleStyle())
      Button("지우기") { ai.erase(id, undo: desk.undo) }.buttonStyle(CapsuleStyle()).help("⌘Z로 되돌릴 수 있습니다")
    }
  }
  private func foot(_ doc: Summary) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Rectangle().fill(Theme.separator).frame(height: 0.5)
      say("AI가 쓴 글이라 틀릴 수 있습니다. 중요한 내용은 근거 문장에서 확인하세요." + (doc.cut ? " 논문이 길어 앞부분만 읽고 썼습니다." : ""))
      say("\(doc.model), \(Date(timeIntervalSince1970: doc.at / 1000).formatted(date: .abbreviated, time: .shortened))" + (doc.noted == true ? ", 내 메모 반영" : ""))
      if !wide { tools(doc) }
      if model.ai.isOn { PlanLine() }
    }.font(.callout12)
  }
}
/// 단추들을 한 줄에 놓고, 좁으면 다음 줄로 넘긴다
private struct Buttons: Layout {
  var gap: CGFloat = 6
  private func rows(_ w: CGFloat, _ v: Subviews) -> [CGPoint] { var out: [CGPoint] = [], x = 0.0, y = 0.0, h = 0.0; for s in v { let z = s.sizeThatFits(.unspecified); if x > 0, x + z.width > w { x = 0; y += h + gap; h = 0 }; out.append(CGPoint(x: x, y: y)); x += z.width + gap; h = max(h, z.height) }; return out }
  func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { let w = p.width ?? 600, at = rows(w, subviews); return CGSize(width: w, height: zip(at, subviews).map { $0.y + $1.sizeThatFits(.unspecified).height }.max() ?? 0) }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { for (p, s) in zip(rows(b.width, subviews), subviews) { s.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) } }
}
/// 받는 중인 요약. 고칠 수는 없다.
private struct Draft: View {
  let parts: [Summary.Part], wide: Bool
  var body: some View {
    ForEach(parts) { p in
      Text(p.title).font(.system(size: wide ? 17 : 13, weight: .bold)).padding(.top, wide ? 26 : 18).padding(.bottom, 5)
      ForEach(p.lines) { l in HStack(alignment: .firstTextBaseline, spacing: 8) { if let k = l.kind { Text(k.name).fontWeight(.semibold).foregroundStyle(k.color) } else { Text("•").foregroundStyle(Theme.label3) }; Text(l.text).font(.system(size: wide ? 15 : 13)).lineSpacing(wide ? 5 : 3).fixedSize(horizontal: false, vertical: true) }.font(.system(size: wide ? 15 : 13)).padding(.vertical, wide ? 4 : 3) }
    }
  }
}
private extension Summary.Kind { var color: Color { self == .answer ? Theme.blueText : self == .research ? Relation.contrast.color : Relation.extend.color } }

/// 문서의 본문. 줄을 누르면 그 자리에서 고친다.
private struct SummaryBody: View {
  @Environment(AppModel.self) private var model
  let desk: Desk, id: String, doc: Summary, wide: Bool
  @State private var pages: [Summary.Proof: Int] = [:]
  @State private var spot: Spot?
  /// 지금 고치는 곳
  enum Spot: Hashable { case line(String), fresh(part: String, after: String?), title(String), part }

  var body: some View {
    // 목록 안에서 모델을 읽지 않도록 필요한 값을 미리 꺼낸다
    let last = doc.parts.last?.id, first = doc.parts.first?.id
    VStack(alignment: .leading, spacing: 0) {
      ForEach(doc.parts) { p in Hovered { over in
        PartTitle(title: p.title, wide: wide, first: p.id == first, open: spot == .title(p.id)) { a in on(a, p) }
        if spot == .fresh(part: p.id, after: nil), p.lines.isEmpty { field(p.id, nil) }
        ForEach(Array(p.lines.enumerated()), id: \.element.id) { k, l in
          DocLine(line: l, asks: k == 0 || p.lines[k - 1].about != l.about ? l.about : nil, pages: l.proofs.map { pages[$0] }, wide: wide, open: spot == .line(l.id)) { a in on(a, l, p) }
          if spot == .fresh(part: p.id, after: l.id) { field(p.id, l.id) }
        }
        if wide { Button { spot = .fresh(part: p.id, after: p.lines.last?.id) } label: { Label("줄 추가", systemImage: "plus").font(.callout12).foregroundStyle(Theme.label2).padding(.vertical, 3).contentShape(.rect) }.buttonStyle(.plain).opacity(over ? 1 : 0) }
        if p.id == last { if spot == .part { LineField(text: "", prompt: "묶음 이름", wide: wide) { t, _ in addPart(t) } cancel: { spot = nil }.padding(.top, 20) } else if wide { Button { spot = .part } label: { Label("묶음 추가", systemImage: "plus").foregroundStyle(Theme.label2).padding(.vertical, 4).contentShape(.rect) }.buttonStyle(.plain).padding(.top, 14) } }
      } }
    }
    .onChange(of: doc.parts, initial: true) { find() }.onChange(of: desk.note.texts.count) { find() }
  }
  private func field(_ part: String, _ after: String?) -> some View { LineField(text: "", prompt: "새 줄", wide: wide) { t, next in add(t, part, after, next) } cancel: { spot = nil }.padding(.vertical, 4).id("fresh-\(after ?? part)") }

  // MARK: 고치기

  private func edit(_ name: String, _ change: (inout Summary) -> Void) { model.ai.edit(id, name, desk.undo, change) }
  private func add(_ text: String, _ part: String, _ after: String?, _ next: Bool) {
    var made: String?; edit("줄 추가") { made = $0.add(text, to: part, after: after) }
    // Return으로 이어서 쓰고, 빈 줄에서 누르면 그만둔다
    if next, let made { spot = .fresh(part: part, after: made) } else if spot == .fresh(part: part, after: after) { spot = nil }
  }
  private func addPart(_ title: String) { var made: String?; edit("묶음 추가") { made = $0.addPart(title) }; spot = made.map { .fresh(part: $0, after: nil) } }
  private func on(_ a: DocLine.Act, _ l: Summary.Line, _ p: Summary.Part) {
    switch a {
    case .open: spot = .line(l.id)
    case .save(let t, let next): edit("요약 고치기") { $0.write(l.id, t) }; if spot == .line(l.id) { spot = next && !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .fresh(part: p.id, after: l.id) : nil }
    case .cancel: spot = nil
    case .up: edit("줄 옮기기") { $0.move(l.id, by: -1) }
    case .down: edit("줄 옮기기") { $0.move(l.id, by: 1) }
    case .after: spot = .fresh(part: p.id, after: l.id)
    case .remove: edit("줄 지우기") { $0.remove(line: l.id) }
    case .go(let proof): if wide { desk.panel = .summary; desk.showsNote = true }; desk.show(proof, from: doc.lang)
    case .question: if let r = desk.row(l.mark) { if wide { desk.panel = .summary; desk.showsNote = true }; desk.show(r) }
    }
  }
  private func on(_ a: PartTitle.Act, _ p: Summary.Part) {
    switch a {
    case .open: spot = .title(p.id)
    case .save(let t): edit("묶음 이름 바꾸기") { $0.rename(p.id, t) }; if spot == .title(p.id) { spot = nil }
    case .cancel: spot = nil
    case .add: spot = .fresh(part: p.id, after: p.lines.last?.id)
    case .remove: edit("묶음 지우기") { $0.remove(part: p.id) }
    }
  }
  /// 근거가 놓인 쪽을 한 번만 찾아 둔다
  private func find() {
    guard let d = desk.note.texts[doc.lang] ?? desk.note.texts.values.first else { return }; var out = pages
    for p in doc.parts.flatMap(\.lines).flatMap(\.proofs) where out[p] == nil { if let n = Digest.locate(p, in: d) { out[p] = d.sentences[n].page + 1 } }
    if out != pages { pages = out }
  }
}
/// 마우스가 올라와 있는지 알려 주는 묶음
private struct Hovered<Content: View>: View {
  @ViewBuilder let content: (Bool) -> Content
  @State private var over = false
  var body: some View { VStack(alignment: .leading, spacing: 0) { content(over) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect).onHover { over = $0 } }
}
private struct PartTitle: View {
  enum Act { case open, save(String), cancel, add, remove }
  let title: String, wide: Bool, first: Bool, open: Bool, act: (Act) -> Void
  @State private var hover = false
  var body: some View {
    Group {
      if open { LineField(text: title, prompt: "묶음 이름", wide: wide) { t, _ in act(.save(t)) } cancel: { act(.cancel) } } else {
        HStack(spacing: 4) {
          Text(title).font(.system(size: wide ? 17 : 13, weight: .bold)).accessibilityAddTraits(.isHeader); Spacer(minLength: 4)
          HStack(spacing: 0) { IconButton("줄 추가", "plus", size: 22) { act(.add) }; Menu { menu } label: { MenuFace(name: "묶음 메뉴", icon: "ellipsis") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().scaleEffect(0.8) }.opacity(hover ? 1 : 0)
        }.frame(minHeight: 24).contentShape(.rect).onTapGesture(count: 2) { act(.open) }.contextMenu { menu }
      }
    }.padding(.top, first ? (wide ? 14 : 0) : wide ? 14 : 16).padding(.bottom, 3).onHover { hover = $0 }
  }
  @ViewBuilder private var menu: some View { Button("줄 추가") { act(.add) }; Button("이름 바꾸기") { act(.open) }; Divider(); Button("묶음 지우기", role: .destructive) { act(.remove) } }
}
/// 문서의 한 줄. 출처와 내가 고쳤다는 표시는 글 끝에 작게 붙인다.
private struct DocLine: View {
  enum Act { case open, save(String, next: Bool), cancel, up, down, after, remove, go([Summary.Proof]), question }
  let line: Summary.Line, /** 이 줄부터 시작하는 의문 */ asks: String?, pages: [Int?], wide: Bool, open: Bool, act: (Act) -> Void
  @State private var hover = false
  private var size: CGFloat { wide ? 15 : 13 }
  /// 글. 답과 연구 질문은 이름을 앞에 달고, "초기화: …"처럼 이름으로 시작하는 줄은 이름을 굵게 한다.
  private var words: AttributedString {
    var out = AttributedString(), body = AttributedString(line.text)
    if let k = line.kind { out = AttributedString(k.name + "\u{2002}"); out.font = .system(size: size, weight: .semibold); out.foregroundColor = k.color }
    else if let c = line.text.firstIndex(of: ":"), line.text.distance(from: line.text.startIndex, to: c) <= 30, !line.text[..<c].contains(where: { ".?!".contains($0) }), let r = body.range(of: String(line.text[...c])) { body[r].font = .system(size: size, weight: .semibold) }
    return out + body
  }
  /// 내가 쓰거나 고친 줄과 근거가 없는 줄의 표시
  private var tail: AttributedString {
    let t = line.mine ? (line.proofs.isEmpty ? "내가 씀" : "내가 고침") : line.proofs.isEmpty && line.kind != .research && line.kind != .test ? "근거 없음" : ""; if t.isEmpty { return AttributedString() }
    var a = AttributedString("\u{00A0}" + t); a.font = .system(size: size * 0.72, weight: .medium); a.foregroundColor = Theme.label3; return a
  }
  var body: some View {
    let from = Sources(line.proofs, pages)
    VStack(alignment: .leading, spacing: 2) {
      if let asks {
        Button { act(.question) } label: { HStack(alignment: .top, spacing: 8) { Capsule().fill(Color(hex: Pen.question.color)).frame(width: 3); Text(asks).fontWeight(.semibold).lineLimit(4).multilineTextAlignment(.leading) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
          .buttonStyle(.plain).font(.system(size: size)).help("PDF에서 이 의문 보기").padding(.top, 10).padding(.bottom, 3)
      }
      if open { LineField(text: line.text, prompt: "비우면 줄을 지웁니다", wide: wide) { t, next in act(.save(t, next: next)) } cancel: { act(.cancel) } } else {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          if line.kind == nil { Text("•").foregroundStyle(Theme.label3) }
          Text(from.after(words, size: size, lit: hover) + tail).lineSpacing(wide ? 5 : 3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: size)).opens(from) { act(.go($0)) }
        .padding(.vertical, wide ? 4 : 3).padding(.leading, 8).padding(.trailing, wide ? 26 : 8).contentShape(.rect).onTapGesture { act(.open) }.accessibilityAction(named: "고치기") { act(.open) }
        .background(hover ? Theme.fill.opacity(0.7) : .clear, in: .rect(cornerRadius: 8))
        .overlay(alignment: .topTrailing) { Menu { menu } label: { MenuFace(name: "줄 메뉴", icon: "ellipsis") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().scaleEffect(0.8).opacity(hover ? 1 : 0) }
        .padding(.horizontal, -8).onHover { hover = $0 }.contextMenu { menu }
      }
    }
  }
  @ViewBuilder private var menu: some View {
    Button("고치기") { act(.open) }; Button("아래에 줄 추가") { act(.after) }; Button("위로 옮기기") { act(.up) }; Button("아래로 옮기기") { act(.down) }
    Button("복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(line.text, forType: .string) }; Divider(); Button("줄 지우기", role: .destructive) { act(.remove) }
  }
}
/// 글을 고치는 칸. Return으로 마치고 다음 줄로 가며, ⌥Return으로 줄을 바꾸고, Esc로 그만둔다.
private struct LineField: View {
  @State var text: String
  let prompt: String, wide: Bool, save: (String, Bool) -> Void, cancel: () -> Void
  @State private var over = false
  @State private var caret: TextSelection?
  @FocusState private var typing: Bool
  init(text: String, prompt: String, wide: Bool, save: @escaping (String, Bool) -> Void, cancel: @escaping () -> Void) { _text = State(initialValue: text); (self.prompt, self.wide, self.save, self.cancel) = (prompt, wide, save, cancel) }
  var body: some View {
    TextField(prompt, text: $text, selection: $caret, axis: .vertical).textFieldStyle(.plain).font(.system(size: wide ? 15 : 13)).lineSpacing(wide ? 5 : 3).lineLimit(1...20).focused($typing).padding(.horizontal, 8).padding(.vertical, 6)
      .background(Theme.fill, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.blue.opacity(0.55), lineWidth: 2)).padding(.horizontal, -8)
      // 글이 모두 골라진 채로 열리면 치는 순간 원래 글이 지워지므로, 커서를 끝에 둔다
      .onAppear { Task { typing = true; try? await Task.sleep(for: .milliseconds(30)); caret = TextSelection(insertionPoint: text.endIndex) } }.onSubmit { finish(next: true) }.onExitCommand { over = true; cancel() }
      .onChange(of: typing) { if !typing { finish(next: false) } }.onDisappear { finish(next: false) }
      // 앱을 끄거나 다른 앱으로 넘어가도 쓰던 글이 남게 한다
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in finish(next: false) }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in finish(next: false) }
  }
  private func finish(next: Bool) { guard !over else { return }; over = true; save(text, next) }
}
