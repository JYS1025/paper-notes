import AppKit
import PaperKit
import PDFKit
import SwiftUI

/// 탭 하나에 연 논문. 원문과 번역 PDF, 핵심 노트, 그 사이를 오가는 일을 맡는다.
@MainActor @Observable final class Desk {
  enum Mode: String, CaseIterable { case read = "읽기", note = "핵심 노트", links = "연결", summary = "AI 요약" }
  /// 아래 도구 막대에서 고른 도구. 펜을 골라 두면 글을 긋는 대로 칠해진다.
  enum Tool: Hashable { case select, pen(Pen), note }
  let paper: String, store: Store, editor: Editor, undo = UndoManager()
  var mode = Mode.read
  var tool = Tool.select { didSet { if tool != oldValue { readers.values.forEach { $0.close() } } } }
  /// 다른 기기에서 더 읽은 자리. 그리로 갈지 묻는다.
  var resume: Place?
  /// 읽는 언어. 나란히 볼 때는 마지막으로 만진 쪽이다.
  private(set) var lang: Lang
  private(set) var both = false
  var showsNote = UserDefaults.standard.bool(forKey: "showsNote") { didSet { UserDefaults.standard.set(showsNote, forKey: "showsNote") } }
  /// 오른쪽 판에 보이는 것
  enum Panel: String, CaseIterable { case note = "핵심 노트", summary = "AI 요약", ask = "AI에 묻기" }
  var panel = UserDefaults.standard.string(forKey: "panel").flatMap(Panel.init) ?? .note { didSet { UserDefaults.standard.set(panel.rawValue, forKey: "panel") } }
  /// 이 대목에 대해 묻겠다고 고른 글과, 물음 칸을 골라 달라는 요청
  var quote: String?
  var wantsQuestion = false
  /// AI에 보내는 글. 원문이 있으면 원문이다.
  var source: (Lang, Document)? { [Lang.en, .ko].lazy.compactMap { l in self.note.texts[l].map { (l, $0) } }.first }
  func ask(about q: String? = nil) { if mode != .read { mode = .read }; panel = .ask; showsNote = true; if let q, !q.isEmpty { quote = String(q.prefix(2000)) }; wantsQuestion = true }
  /// 노트와 PDF에서 함께 고른 표시
  var current: String?
  private(set) var note = Note()
  /// 노트를 한 번이라도 다 만들었는지
  private(set) var ready = false
  private(set) var readers: [Lang: Reader] = [:]
  /// PDF를 넘기면 노트가 따라갈 줄
  private(set) var beside: String?

  /// 몇 쪽으로 갈지 묻는 중
  var asksPage = false
  /// 뒤로와 앞으로에 쓰는, 건너뛰기 전에 있던 자리들
  private var trail: [Stop] = []
  private var ahead: [Stop] = []
  /// 언어를 바꾸고 그것을 논문 기록에도 남긴다
  @ObservationIgnored var pick: ((Lang) -> Void)?
  @ObservationIgnored var moved: ((Lang, Int) -> Void)?
  @ObservationIgnored private let study: Study
  @ObservationIgnored private var watch: Task<Void, Never>?
  @ObservationIgnored private var stock = NoteSource()
  @ObservationIgnored private var tracks: [Lang: Track] = [:]
  /// tracks를 만든 PDF들
  @ObservationIgnored private var tracked: [String] = []
  @ObservationIgnored private var leader: Lang?
  @ObservationIgnored private var mirroring: Task<Void, Never>?
  #if DEBUG
  @ObservationIgnored static var open: [String: Desk] = [:]
  #endif

  init(paper: String, lang: Lang, store: Store) { (self.paper, self.lang, self.store) = (paper, lang, store); editor = Editor(store: store); study = Study(store: store); editor.undo = undo }

  var active: Reader? { readers[lang] }
  /// 지금 화면에 놓인 언어들
  var shown: [Lang] { both ? [.en, .ko] : [lang] }
  func row(_ id: String?) -> NoteRow? { id.flatMap { id in note.rows.first { $0.id == id } } }

  func start() {
    guard watch == nil else { return }
    watch = Task { [weak self, store, paper] in do { for try await s in store.observeSource(of: paper) { guard let self else { return }; stock = s; await build() } } catch {} }
    #if DEBUG
    Self.open[paper] = self
    #endif
  }
  func stop() { watch?.cancel(); watch = nil; mirroring?.cancel(); readers.values.forEach { $0.stop() }; readers = [:]; undo.removeAllActions()
    #if DEBUG
    if Self.open[paper] === self { Self.open[paper] = nil }
    #endif
  }
  /// PDF를 새로 받았을 때 다시 만든다
  func refresh() { Task { await build() } }
  /// 설정에서 옅은 표시를 켜거나 껐을 때
  func redraw() { mirror() }
  private func build() async {
    let s = stock, n = await study.note(s); if s != stock { return }
    let same = ready && n.texts.keys == note.texts.keys && s.files.map(\.id) == tracked && n.pairs == note.pairs
    note = n; ready = true; tracked = s.files.map(\.id)
    if !same { tracks = n.texts.count > 1 ? [.en: Track(n.texts[.en]!, n.texts[.ko]!, n.pairs, from: .en), .ko: Track(n.texts[.ko]!, n.texts[.en]!, n.pairs, from: .ko)] : [:] }
    for (l, r) in readers { if let d = n.texts[l] { r.use(d.headings) } }
    mirror()
  }

  // MARK: PDF

  /// 이 언어의 PDF를 연다. 한 번 연 것은 자리를 지키며 남아 있다.
  func reader(_ file: PaperFile, at first: Int) -> Reader {
    if let r = readers[file.lang], r.file.id == file.id { return r }
    readers[file.lang]?.stop()
    let r = Reader(file: file, editor: editor); r.desk = self; readers[file.lang] = r
    var to = Track.Spot(page: first, x: 0, y: 0)
    if let other = readers[file.lang == .en ? .ko : .en], let at = other.spot(), let t = tracks[other.file.lang]?.follow(page: at.spot.page, y: at.spot.y, x: at.x) { to = t }
    r.start(at: to); if let d = note.texts[file.lang] { r.use(d.headings) }; mirror(); return r
  }
  func touched(_ r: Reader) { leader = r.file.lang; if both, lang != r.file.lang { readers[lang]?.close(); readers[lang]?.view.clearSelection(); lang = r.file.lang } }
  func lead(_ r: Reader) { leader = r.file.lang }
  func turned(_ r: Reader) {
    guard r.file.lang == lang else { return }
    moved?(lang, r.page)
    beside = note.rows.first { $0.lang == lang ? $0.mark.page == r.page : false }?.id
  }
  /// 한쪽을 움직이면 다른 쪽도 같은 문장으로 따라간다.
  func scrolled(_ r: Reader) {
    guard both, UserDefaults.standard.bool(forKey: "scrollTogether"), r.file.lang == leader ?? lang, !r.opening, let other = readers[r.file.lang == .en ? .ko : .en], !other.opening, let at = r.spot(), let to = tracks[r.file.lang]?.follow(page: at.spot.page, y: at.spot.y, x: at.x) else { return }
    other.align(to)
  }
  /// 원문과 번역을 따로 떼면 남은 쪽만 보여 준다
  func keep(_ langs: [Lang]) {
    for l in readers.keys where !langs.contains(l) { readers[l]?.stop(); readers[l] = nil }
    if !langs.contains(.en) || !langs.contains(.ko) { both = false }
    if !langs.contains(lang), let l = langs.first { lang = l; leader = l }
  }
  /// 언어를 바꿔도 보던 문장에서 이어진다.
  func read(_ l: Lang) {
    mode = .read; both = false; guard l != lang else { return }
    let to = place(from: lang); readers[lang]?.close(); lang = l; leader = l; if let to { readers[l]?.land(to) }
  }
  func sideBySide() { mode = .read; guard !both, note.texts.count > 1 || stock.files.count > 1 else { return }; let to = place(from: lang); both = true; leader = lang; if let to { readers[lang == .en ? .ko : .en]?.land(to) } }
  private func place(from l: Lang) -> Track.Spot? { readers[l]?.spot().flatMap { tracks[l]?.follow(page: $0.spot.page, y: $0.spot.y, x: $0.x) } }

  /// 다른 기기에서 읽던 자리로 간다
  func resume(_ p: Place) {
    resume = nil; if !shown.contains(p.lang) { pick?(p.lang) }
    Task { for _ in 0..<40 where readers[p.lang] == nil { try? await Task.sleep(for: .milliseconds(50)) }; lead(to: p.lang, page: p.page) }
  }

  /// 다른 언어 PDF의 같은 문장에 옅은 표시를 놓는다
  private func mirror() {
    mirroring?.cancel(); guard UserDefaults.standard.bool(forKey: "showsMirrors") else { readers.values.forEach { $0.mirror([]) }; return }
    let rows = note.rows, pairs = note.pairs, files = stock.files, open = readers
    mirroring = Task { [study] in
      for (l, r) in open {
        var out: [(id: String, color: String, boxes: [Box])] = []
        if let f = files.first(where: { $0.lang == l }) {
          for row in rows where row.lang != l && row.mark.shape == .highlight {
            let ids = row.sentences.flatMap { counterpart(pairs, row.lang, $0)?.ids ?? [] }; if ids.isEmpty { continue }
            out.append((row.id, row.mark.pen?.color ?? row.mark.color, await study.places(ids, in: f))); if Task.isCancelled { return }
          }
        }
        r.mirror(out)
      }
    }
  }

  // MARK: 건너뛰기와 돌아오기

  struct Stop { var lang: Lang, place: Reader.Place }
  var canGoBack: Bool { !trail.isEmpty }
  var canGoForward: Bool { !ahead.isEmpty }
  func has(_ l: Lang) -> Bool { stock.files.contains { $0.lang == l } }
  private var here: Stop? { active.flatMap { r in r.place().map { Stop(lang: lang, place: $0) } } }
  /// 인용, 목차, 노트를 눌러 다른 자리로 갈 때 지금 자리를 적어 둔다
  func leave(_ from: Reader.Place? = nil) {
    guard let s = from.map({ Stop(lang: lang, place: $0) }) ?? here else { return }
    if let l = trail.last, l.lang == s.lang, l.place.near(s.place) { ahead = []; return }
    trail.append(s); if trail.count > 60 { trail.removeFirst() }; ahead = []
  }
  func back() { if let s = trail.popLast() { if let h = here { ahead.append(h) }; go(s) } }
  func forward() { if let s = ahead.popLast() { if let h = here { trail.append(h) }; go(s) } }
  private func go(_ s: Stop) { mode = .read; if !shown.contains(s.lang) { pick?(s.lang) } else if lang != s.lang { lang = s.lang }; leader = s.lang; readers[s.lang]?.restore(s.place) }
  func turn(_ by: Int) { if let r = active { mode = .read; r.go(page: min(max(0, r.page + by), r.count - 1)) } }
  /// 인용을 눌러 간 자리의 참고문헌을 잠깐 밝힌다
  func arrived(_ r: Reader, page: Int, y: Double) {
    guard let d = note.texts[r.file.lang], let s = d.sentences.filter({ $0.aside == .ref && $0.pieces[0].page == page && $0.pieces[0].y > y - 10 }).min(by: { $0.pieces[0].y < $1.pieces[0].y }), s.pieces[0].y < y + 40 else { return }
    Task { r.flash(await study.places([s.n], in: r.file)) }
  }
  func print() {
    guard let f = stock.files.first(where: { $0.lang == lang }) ?? stock.files.first, let w = active?.view.window ?? NSApp.keyWindow else { return }
    Task { [store] in
      guard let data = await Task.detached(operation: { try? store.annotated(f) }).value, let doc = PDFDocument(data: data), let op = doc.printOperation(for: .shared, scalingMode: .pageScaleDownToFit, autoRotate: true) else { editor.notice = "프린트를 준비하지 못했습니다."; return }
      // 붙인 메모는 화면에서 보던 표시로 찍는다
      for m in (try? store.marks(file: f.id)) ?? [] where m.shape == .text { if let p = doc.page(at: m.page), let a = p.annotations.first(where: { $0.type == "Text" && $0.bounds.insetBy(dx: -2, dy: -2).contains(Mark.out(m.bounds, p)) }) { p.removeAnnotation(a); p.addAnnotation(Pin(m, on: p)) } }
      op.runModal(for: w, delegate: nil, didRun: nil, contextInfo: nil)
    }
  }

  // MARK: 노트에서 PDF로

  /// 노트의 문장을 PDF에서 보여 준다. 지금 보는 언어에 같은 문장이 있으면 언어를 바꾸지 않는다.
  func show(_ row: NoteRow) {
    leave(); current = row.id; let was = mode; mode = .read
    if shown.contains(row.lang) || stock.files.count < 2 { lead(to: row.lang, row.mark.rects.map { Box(page: row.mark.page, rect: $0) }, land: was == .note); return }
    let ids = row.sentences.flatMap { counterpart(note.pairs, row.lang, $0)?.ids ?? [] }, file = stock.files.first { $0.lang == lang }
    Task {
      let boxes = ids.isEmpty || file == nil ? [] : await study.places(ids, in: file!)
      if boxes.isEmpty { read(row.lang); lead(to: row.lang, row.mark.rects.map { Box(page: row.mark.page, rect: $0) }, land: true) } else { lead(to: lang, boxes, land: was == .note) }
    }
  }
  /// 요약의 근거가 된 문장을 보여 준다. 지금 보는 언어에 같은 문장이 있으면 언어를 바꾸지 않는다.
  func show(_ p: Summary.Proof, from l: Lang) { show([p], from: l) }
  /// 여럿이면 첫 문장의 자리로 가서 모두 밝힌다
  func show(_ ps: [Summary.Proof], from l: Lang) {
    guard let p = ps.first else { return }
    // 나중에 원문을 묶었으면 적어 둔 언어와 다를 수 있다
    guard let l = [l, l == .en ? .ko : .en].first(where: { l in note.texts[l].flatMap { Digest.locate(p, in: $0) } != nil }), let own = stock.files.first(where: { $0.lang == l }) else { editor.notice = "논문에서 그 문장을 찾지 못했습니다."; return }
    leave(); let land = mode != .read; mode = .read; let near = stock.files.first { $0.lang == lang }, all = ps.compactMap { p in note.texts[l].flatMap { Digest.locate(p, in: $0) } }, ids = shown.contains(l) ? [] : all.flatMap { counterpart(note.pairs, l, $0)?.ids ?? [] }
    Task {
      if !ids.isEmpty, let near { let boxes = await study.places(ids, in: near); if !boxes.isEmpty { lead(to: lang, boxes, land: land); return } }
      let boxes = await study.places(all, in: own); let turn = !shown.contains(l); if turn { pick?(l) }; lead(to: l, boxes, land: land || turn)
    }
  }
  private func lead(to l: Lang, _ boxes: [Box], land: Bool) {
    guard let b = boxes.first else { return }
    Task {
      // 방금 연 PDF는 준비될 때까지 기다린다
      for _ in 0..<40 where readers[l] == nil { try? await Task.sleep(for: .milliseconds(50)) }
      guard let r = readers[l] else { return }
      // 막 연 PDF는 아직 자리를 잡는 중이라, 그 일이 끝난 뒤에 밝혀야 지워지지 않는다
      leader = l; if land || r.opening { r.land(.init(page: b.page, x: b.rect.minX, y: max(1, b.rect.minY)), flash: boxes) } else { r.go(boxes) }
    }
  }
  func lead(to l: Lang, page: Int) { leader = l; readers[l]?.land(.init(page: page, x: 0, y: 0)) }
  func find() { mode = .read; active?.find() }

  // MARK: 내보내기

  /// 저장할 자리를 묻고 쓴다
  func exportNote(_ title: String) { save(Self.name(title) + ".md") { [note, store, paper] in Data(markdown(title, note.rows, links: try store.links(of: paper)).utf8) } }
  func exportSummary(_ title: String, _ s: Summary) { save(Self.name(title) + " (요약).md") { Data("# \(title)\n\n\(s.markdown)\n".utf8) } }
  func exportPDF(_ title: String) {
    guard let f = stock.files.first(where: { $0.lang == lang }) ?? stock.files.first else { return }
    save(Self.name(title) + (f.lang == .ko ? " (번역)" : "") + ".pdf") { [store] in try store.annotated(f) ?? { throw CocoaError(.fileReadCorruptFile) }() }
  }
  private func save(_ name: String, _ make: @escaping @Sendable () throws -> Data) {
    let p = NSSavePanel(); p.nameFieldStringValue = name; p.canCreateDirectories = true
    let done: (NSApplication.ModalResponse) -> Void = { [weak self, p] r in guard r == .OK, let url = p.url else { return }; Task { await self?.write(to: url, make) } }
    if let w = active?.view.window ?? NSApp.keyWindow { p.beginSheetModal(for: w, completionHandler: done) } else { p.begin(completionHandler: done) }
  }
  func write(to url: URL, _ make: @escaping @Sendable () throws -> Data) async {
    let r = await Task.detached { Result { try make().write(to: url, options: .atomic) } }.value
    if case .failure(let e) = r { editor.notice = "내보내지 못했습니다. \(e.localizedDescription)" }
  }
  static func name(_ title: String) -> String { let t = title.replacing(/[\\\/:*?"<>|]+/, with: " ").trimmingCharacters(in: .whitespaces); return t.isEmpty ? "논문" : String(t.prefix(120)) }
}
