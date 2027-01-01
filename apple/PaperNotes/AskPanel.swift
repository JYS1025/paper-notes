import AppKit
import PaperKit
import SwiftUI

/// 논문 탭의 오른쪽에서 논문에 대해 묻고 답을 받는다
struct AskPanel: View {
  @Environment(AppModel.self) private var model
  let desk: Desk, id: String, kept: Bool
  var body: some View {
    let ai = model.ai, none = ai.talks[id] == nil, shut = Gate.shuts(ai, kept)
    VStack(spacing: 0) {
      if shut && none {
        VStack(alignment: .leading, spacing: 12) { Text("AI에 묻기").font(.title2); Gate(kept: kept); Spacer() }.padding(.horizontal, 16).padding(.top, 12).frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Transcript(desk: desk, id: id)
        if shut { Gate(kept: kept).padding(16) } else { Composer(desk: desk, id: id) }
      }
    }
    .onAppear { ai.loadTalk(id) }.modifier(ClaudeWatch())
  }
}
extension Assistant {
  /// 지금 열린 논문에 대해 묻는다
  func ask(_ id: String, _ q: String, in desk: Desk) { if let (l, d) = desk.source { ask(id, q, quote: desk.quote, d, l, notes: notes(of: desk)); desk.quote = nil } }
}

/// 주고받은 말. 쓰는 칸과 나누어 두어, 글을 쓰는 동안 다시 만들지 않는다.
private struct Transcript: View {
  @Environment(AppModel.self) private var model
  let desk: Desk, id: String
  @State private var pages: [Summary.Proof: Int] = [:]
  var body: some View {
    let ai = model.ai, turns = ai.talks[id]?.turns ?? [], lang = ai.talks[id]?.lang ?? .en, signs = signs(turns)
    ScrollViewReader { scroll in
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if turns.isEmpty { hello }
          ForEach(turns) { t in TurnView(turn: t, pages: t.proofs.map { pages[$0] }, sign: signs[t.id], last: t.id == turns.last?.id, go: { desk.show($0, from: lang) }, ask: { ai.ask(id, $0, in: desk) }).equatable() }
          Pending(desk: desk, id: id) { scroll.scrollTo("end", anchor: .bottom) }
          Color.clear.frame(height: 1).id("end")
        }.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading)
      }
      .onChange(of: turns.count, initial: true) { find(turns); settle(turns, scroll) }
    }
    .onChange(of: desk.ready) { find(turns) }.onChange(of: desk.note.texts.count) { find(turns) }
  }
  /// 새 말이 보이게 한다. 그림은 뜬 뒤에 커지므로, 그림이 든 답은 끝이 아니라 물음부터 보이게 하고 한 번 더 맞춘다.
  private func settle(_ turns: [Turn], _ scroll: ScrollViewProxy) {
    guard let last = turns.last, last.who == .ai, Visual.has(last.text), let q = turns.last(where: { $0.who == .me }) else { scroll.scrollTo("end", anchor: .bottom); return }
    scroll.scrollTo(q.id, anchor: .top); Task { try? await Task.sleep(for: .milliseconds(700)); scroll.scrollTo(q.id, anchor: .top) }
  }
  /// 답한 모델이 앞의 답과 달라진 곳에만 이름을 적는다
  private func signs(_ turns: [Turn]) -> [String: String] { var last: String?, out: [String: String] = [:]; for t in turns { if let b = t.by, b != last { out[t.id] = b; last = b } }; return out }
  /// 근거가 놓인 쪽을 한 번만 찾아 둔다
  private func find(_ turns: [Turn]) {
    var out = pages
    for p in turns.flatMap(\.proofs) where out[p] == nil { for d in desk.note.texts.values { if let n = Digest.locate(p, in: d) { out[p] = d.sentences[n].page + 1; break } } }
    if out != pages { pages = out }
  }
  private var hello: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("AI에 묻기").font(.title2)
      Text("이 논문에 대해 궁금한 것을 물어보세요. 답마다 근거가 된 쪽을 알려 줍니다. PDF에서 문장을 고르고 ⌥⌘A를 누르면 그 대목에 대해 물을 수 있습니다.").foregroundStyle(Theme.label2).fixedSize(horizontal: false, vertical: true)
      ForEach(["이 논문이 새로 한 일은 무엇이야?", "방법을 그림으로 설명해 줘", "실험 결과에서 주의할 점은?"], id: \.self) { q in Button(q) { model.ai.ask(id, q, in: desk) }.buttonStyle(CapsuleStyle()).disabled(!desk.ready) }
    }.padding(.top, 6)
  }
}
/// 받는 중인 답. 글자가 올 때마다 이 부분만 다시 그린다.
private struct Pending: View {
  @Environment(AppModel.self) private var model
  let desk: Desk, id: String, follow: () -> Void
  var body: some View {
    let ai = model.ai, answer = ai.answers[id]
    Group {
      if let answer {
        if let e = answer.error { Trouble(error: e, title: "답을 받지 못했습니다") { if let (l, d) = desk.source { ai.answer(id, d, l, notes: ai.notes(of: desk)) } } }
        else if answer.text.isEmpty { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("논문을 읽고 있습니다").foregroundStyle(Theme.label2) } }
        else { Reply(text: answer.text, proofs: [], pages: [], done: false, go: { _ in }) }
      }
    }.onChange(of: answer?.text) { follow() }.onChange(of: answer?.error) { follow() }
  }
}
/// 물음을 쓰는 칸
private struct Composer: View {
  @Environment(AppModel.self) private var model
  let desk: Desk, id: String
  @State private var text = ""
  @FocusState private var typing: Bool
  var body: some View {
    let ai = model.ai, busy = ai.isAsking(id), none = ai.talks[id] == nil, empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 6) {
        if let q = desk.quote {
          HStack(alignment: .top, spacing: 6) { Quote(text: q, lines: 2); IconButton("고른 대목 빼기", "xmark", size: 18) { desk.quote = nil } }
        }
        HStack(alignment: .bottom, spacing: 6) {
          TextField("논문에 대해 묻기", text: $text, axis: .vertical).textFieldStyle(.plain).font(.row).lineLimit(1...8).focused($typing).onSubmit(send).padding(.vertical, 5)
          if busy { IconButton("멈추기", "stop.fill", on: true) { ai.hush(id) } } else { IconButton("보내기", "arrow.up", keys: "Return", on: !empty, action: send).disabled(empty || !desk.ready) }
        }
      }.padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 5).background(Theme.fill, in: .rect(cornerRadius: 17)).overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Theme.blue.opacity(typing ? 0.55 : 0), lineWidth: 2.5))
      HStack {
        NotesToggle(count: desk.note.rows.count); Spacer(minLength: 4)
        Menu {
          Button("대화 복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString((ai.talks[id]?.turns ?? []).map { ($0.who == .me ? "**물음** " : "") + Inquiry.plain($0.text) }.joined(separator: "\n\n"), forType: .string) }
          Button("대화 지우기", role: .destructive) { ai.forget(id) }
        } label: { MenuFace(name: "대화 메뉴", icon: "ellipsis") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().disabled(none)
      }
      PlanLine()
    }.padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 12)
    .onAppear { if desk.wantsQuestion { focus() } }.onChange(of: desk.wantsQuestion) { if desk.wantsQuestion { focus() } }
  }
  private func focus() { desk.wantsQuestion = false; Task { typing = true } }
  private func send() {
    let q = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !q.isEmpty, desk.ready, !model.ai.isAsking(id) else { return }
    model.ai.ask(id, q, in: desk); text = ""; typing = true
  }
}
private struct Quote: View {
  let text: String, lines: Int
  var body: some View { HStack(alignment: .top, spacing: 8) { Capsule().fill(Theme.label3).frame(width: 2); Text(text).font(.callout12).foregroundStyle(Theme.label2).lineLimit(lines) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).help(text) }
}
private struct TurnView: View, Equatable {
  let turn: Turn, pages: [Int?], sign: String?, /** 마지막 말인지. 그림을 부탁하는 단추는 여기에만 둔다. */ last: Bool, go: ([Summary.Proof]) -> Void, ask: (String) -> Void
  nonisolated static func == (a: Self, b: Self) -> Bool { a.turn == b.turn && a.pages == b.pages && a.sign == b.sign && a.last == b.last }
  var body: some View {
    Group {
      if turn.who == .me {
        VStack(alignment: .leading, spacing: 6) { if let q = turn.quote { Quote(text: q, lines: 3) }; Text(turn.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
          .padding(.horizontal, 12).padding(.vertical, 8).background(Theme.fill2, in: .rect(cornerRadius: 15)).padding(.leading, 28).frame(maxWidth: .infinity, alignment: .trailing)
      } else {
        VStack(alignment: .leading, spacing: 6) { if let sign { Text(sign).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.label3) }; Reply(text: turn.text, proofs: turn.proofs, pages: pages, done: true, go: go, fix: last ? { ask("방금 그림에서 오류가 났어. 고쳐서 다시 그려 줘. 오류: \($0)") } : nil); if last, !turn.stopped, !Visual.has(turn.text) { Button { ask("방금 답을 그림으로 설명해 줘") } label: { Label("그림으로 보기", systemImage: "chart.xyaxis.line") }.buttonStyle(CapsuleStyle()).padding(.top, 4) }; if turn.stopped { Text("답을 받다가 멈췄습니다").font(.callout12).foregroundStyle(Theme.label3) } }
      }
    }.contextMenu { Button("복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Inquiry.plain(turn.text), forType: .string) } }
  }
}
/// 답 한 번. 문단마다 근거가 된 쪽을 단다.
private struct Reply: View {
  let text: String, proofs: [Summary.Proof], pages: [Int?], done: Bool, go: ([Summary.Proof]) -> Void
  var fix: ((String) -> Void)? = nil
  var body: some View {
    let blocks = Inquiry.blocks(text, done: done), known = Dictionary(proofs.enumerated().map { ($1.n, (proof: $1, page: $0 < pages.count ? pages[$0] : nil)) }, uniquingKeysWith: { a, _ in a })
    VStack(alignment: .leading, spacing: 9) {
      ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
        let found = b.ids.compactMap { known[$0] }
        if b.kind == .visual { VisualCard(name: b.name, html: b.text, open: b.open, done: done, fixable: fix != nil, fix: fix).equatable().padding(.vertical, 4) }
        else if b.kind == .code { Text(b.text).font(.system(size: 12, design: .monospaced)).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Theme.fill, in: .rect(cornerRadius: 8)).fixedSize(horizontal: false, vertical: true) }
        else { Paragraph(block: b, from: Sources(found.map(\.proof), found.map(\.page)), open: !done, go: go).equatable() }
      }
    }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
  }
}
/// 답의 문단 하나. 마우스를 올리면 이 문단만 다시 그린다.
private struct Paragraph: View, Equatable {
  let block: Inquiry.Block, from: Sources, open: Bool, go: ([Summary.Proof]) -> Void
  @State private var over = false
  nonisolated static func == (a: Self, b: Self) -> Bool { a.block == b.block && a.from == b.from && a.open == b.open }
  var body: some View {
    let title = block.kind == .title, words = Text(rich: block.text, size: 13, weight: title ? .bold : .regular, open: open) + from.text(size: 13, lit: over)
    HStack(alignment: .firstTextBaseline, spacing: 7) { if block.kind == .item, block.text.first?.isNumber != true { Text("•").foregroundStyle(Theme.label2) }; words.lineSpacing(3) }
      .padding(.top, title ? 4 : 0).fixedSize(horizontal: false, vertical: true).opens(from, go).onRest($over)
  }
}
