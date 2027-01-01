#if DEBUG
import AppKit
import PaperKit
import PDFKit
import QuartzCore

/// 시험에서 앱을 밖에서 부리는 통로. 디버그 빌드에서 PAPER_DIR을 준 때만 열린다.
/// PAPER_DIR/cmd에 적힌 한 줄을 실행하고 PAPER_DIR/out에 답을 쓴다. 이때는 실제 자료를 쓰지 않는다.
@MainActor enum TestHook {
  nonisolated static var folder: URL? { ProcessInfo.processInfo.environment["PAPER_DIR"].map { URL(fileURLWithPath: $0) } }

  /// PAPER_AI를 주면 진짜 OpenAI 대신 가짜 서버에 묻는다
  nonisolated static var site: ChatGPT.Site? { ProcessInfo.processInfo.environment["PAPER_AI"].map { .init($0, api: $0 + "/v1") } }
  /// 시험할 때는 가짜 Claude Code만 쓴다. 없으면 진짜를 부르지 않게 빈 곳을 가리킨다.
  nonisolated static var code: ClaudeCode? { ProcessInfo.processInfo.environment["PAPER_DIR"].map { _ in ClaudeCode(binary: URL(filePath: ProcessInfo.processInfo.environment["PAPER_CLAUDE"] ?? "/dev/null/claude")) } }
  static func start() {
    guard let folder else { return }
    NSApp.setActivationPolicy(.accessory)
    for k in ["filter", "sort", "sideLibrary", "sidePaper", "panel", "aiModel", "aiNotes", "aiEngine", "aiClaudeModel", "aiWelcomed", "aiHelps", "sideWidth", "noteWidth", "graphWidth"] { UserDefaults.standard.removeObject(forKey: k) }
    let cmd = folder.appending(path: "cmd"), out = folder.appending(path: "out")
    Task {
      while true {
        try? await Task.sleep(for: .milliseconds(120))
        guard let line = try? String(contentsOf: cmd, encoding: .utf8), !line.isEmpty else { continue }
        try? FileManager.default.removeItem(at: cmd)
        // 실제 사용처럼 명령 사이에 이벤트가 하나씩 지나가게 한다. 실행 취소는 이벤트마다 묶인다.
        if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(e, atStart: false) }
        try? await Task.sleep(for: .milliseconds(20))
        let reply = await run(line.split(separator: "\t").map(String.init))
        try? reply.write(to: out, atomically: true, encoding: .utf8)
      }
    }
  }
  private static func run(_ a: [String]) async -> String {
    let m = AppModel.shared
    switch a[0] {
    case "signin": return await m.sync.signIn(url: a[1], key: a[2], email: a[3], password: a[4]) ?? "ok"
    case "signout": await m.sync.signOut(); return "ok"
    case "terminate": NSApp.terminate(nil); return "ok"
    case "sync": await m.sync.round(force: true); await m.sync.round(force: true); return m.sync.summary + (m.sync.error.isEmpty ? "" : " " + m.sync.error)
    case "list":
      let names = Dictionary(uniqueKeysWithValues: m.library.folders.map { ($0.id, $0.name) })
      return m.library.papers.sorted { $0.title < $1.title }.map { p in "\(p.title)|\(p.status.rawValue)|\(p.folderIds.compactMap { names[$0] }.sorted().joined(separator: ","))|\(p.marks)|\(p.langs.map(\.rawValue).sorted().joined(separator: ","))|\(m.files(of: p.id).allSatisfy(m.store.has) ? "pdf" : "-")" }.joined(separator: "\n")
    case "folders": return m.library.folders.map { f in "\(f.name)<\(m.library.folders.first { $0.id == f.parentId }?.name ?? "")" }.sorted().joined(separator: "\n")
    case "add": m.add([URL(fileURLWithPath: a[1])]); while m.adding > 0 { try? await Task.sleep(for: .milliseconds(50)) }; return m.notice ?? "ok"
    case "status": guard let p = find(a[1]), let s = Status(rawValue: a[2]) else { return "없음" }; m.set(s, [p.id]); return "ok"
    case "folder": m.attempt { try m.store.addFolder(name: a[1], parent: nil) }; return "ok"
    case "into": guard let p = find(a[1]), let f = m.library.folders.first(where: { $0.name == a[2] }) else { return "없음" }; m.attempt { try m.store.setFolder(f.id, on: true, papers: [p.id]) }; return "ok"
    case "delete": guard let p = find(a[1]) else { return "없음" }; m.delete(.paper, [p.id]); return "ok"
    case "open": guard let p = find(a[1]) else { return "없음" }; m.open(p.id); try? await Task.sleep(for: .milliseconds(200)); return "ok"
    case "marks": guard let p = find(a[1]) else { return "없음" }; return m.files(of: p.id).flatMap { (try? m.store.marks(file: $0.id)) ?? [] }.map { "\($0.page + 1)쪽 \($0.name) \($0.memo.isEmpty ? "-" : $0.memo) [\($0.quote.prefix(60))]" }.joined(separator: "\n")
    case "reader":
      guard let p = find(a[1]), let d = Desk.open[p.id], let r = d.active else { return "안 열림" }
      switch a[2] {
      case "pick": r.search = a[3]; for _ in 0..<60 where r.looking || r.hits.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }; let s = r.hits.first.flatMap { r.view.document?.page(at: $0.page)?.selection(for: $0.range) }; r.search = ""; try? await Task.sleep(for: .milliseconds(100)); r.view.setCurrentSelection(s, animate: false); r.settle(); return s?.string ?? "못 찾음"
      case "find": r.search = a[3]; for _ in 0..<60 { try? await Task.sleep(for: .milliseconds(100)); if !r.looking { break } }; return "\((r.hit ?? -1) + 1)/\(r.hits.count) \(r.page + 1)쪽 \(r.hit.map { r.hits[$0].before + "«" + r.hits[$0].match + "»" + r.hits[$0].after } ?? "")"
      case "next": r.step(Int(a[3])!); try? await Task.sleep(for: .milliseconds(150)); return "\((r.hit ?? -1) + 1)/\(r.hits.count) \(r.page + 1)쪽"
      case "stopfind": r.search = ""; return "ok"
      case "escape": r.searching = false; r.view.window?.makeFirstResponder(r.view); return "ok"
      case "paint": r.paint(Pen(rawValue: a[3])!, memo: a.count > 4); return d.editor.notice ?? "ok"
      case "memo": guard let k = r.marks.first(where: { $0.quote.hasPrefix(a[3]) }) else { return "없음" }; r.write(k.id, a[4]); return "ok"
      case "color": guard let k = r.marks.first(where: { $0.quote.hasPrefix(a[3]) }) else { return "없음" }; r.recolor(k.id, Pen(rawValue: a[4])!); return "ok"
      case "erase": guard let k = r.marks.first(where: { $0.quote.hasPrefix(a[3]) }) else { return "없음" }; r.erase(k.id); return "ok"
      case "show": guard let k = r.marks.first(where: { $0.quote.hasPrefix(a[3]) }) else { return "없음" }; r.go(k); try? await Task.sleep(for: .milliseconds(300)); return "\(r.palette.map { "\($0.rect.integral)" } ?? "없음") / \(r.view.bounds.size)"
      case "undo": guard let u = d.editor.undo else { return "undo 없음" }; let n = u.undoActionName; u.undo(); return n
      case "redo": d.editor.undo?.redo(); return "ok"
      case "drag": // 첫 글자에서 마지막 글자까지 마우스로 끈다
        guard let w = r.view.window, let doc = r.view.document else { return "창 없음" }
        guard let h = TextSearch.find(a[3], in: (0..<doc.pageCount).map { doc.page(at: $0)?.string ?? "" }).first, let p = doc.page(at: h.page), let s = p.selection(for: h.range) else { return "못 찾음" }
        r.view.go(to: s); try? await Task.sleep(for: .milliseconds(300))
        let ls = s.selectionsByLine(), f = r.view.convert(ls.first!.bounds(for: p), from: p), l = r.view.convert(ls.last!.bounds(for: p), from: p)
        let from = r.view.convert(CGPoint(x: f.minX + 1, y: f.midY), to: nil), to = r.view.convert(CGPoint(x: l.maxX - 1, y: l.midY), to: nil)
        func ev(_ t: NSEvent.EventType, _ q: CGPoint) { if let e = NSEvent.mouseEvent(with: t, location: q, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) } }
        for k in 1...6 { let t = CGFloat(k) / 6; ev(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)) }; ev(.leftMouseUp, to)
        if let e = NSEvent.mouseEvent(with: .leftMouseDown, location: from, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
        try? await Task.sleep(for: .milliseconds(500)); return "\(r.view.currentSelection?.string ?? "고른 글 없음") / \(r.palette.map { "\($0)" } ?? "단추 없음")"
      case "tap": // 칠한 곳이나 빈 곳을 마우스로 누른다
        guard let w = r.view.window else { return "창 없음" }; var q = CGPoint(x: 60, y: 120)
        if a[3] != "빈 곳" { guard let k = r.marks.first(where: { $0.quote.hasPrefix(a[3]) }), let p = r.view.document?.page(at: k.page) else { return "없음" }; let b = p.bounds(for: .cropBox), z = k.rects[0]; q = r.view.convert(CGPoint(x: b.minX + z.midX, y: b.maxY - z.midY), from: p) }
        for t in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let e = NSEvent.mouseEvent(with: t, location: r.view.convert(q, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { if t == .leftMouseUp { NSApp.postEvent(e, atStart: false) } else { w.sendEvent(e) } } }
        try? await Task.sleep(for: .milliseconds(450)); return r.palette.map { "\($0)" } ?? "단추 없음"
      case "field": // 카드의 글 칸을 누른 것처럼
        func f(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.isEditable && $0.isEnabled ? $0 : nil } ?? v.subviews.lazy.compactMap(f).first }
        guard let w = r.view.window, let v = w.contentView.flatMap(f) else { return "글 칸 없음" }; return "\(w.makeFirstResponder(v))"
      case "typing": guard let w = r.view.window, let t = w.firstResponder as? NSTextView else { return "글 칸이 아님: \(r.view.window?.firstResponder.map { "\(type(of: $0))" } ?? "")" }; t.insertText(a[3], replacementRange: t.selectedRange()); try? await Task.sleep(for: .milliseconds(200)); return t.string
      case "enter": guard let t = r.view.window?.firstResponder as? NSTextView else { return "글 칸이 아님" }; t.doCommand(by: #selector(NSResponder.insertNewline(_:))); try? await Task.sleep(for: .milliseconds(300)); return "ok"
      case "cancel": guard let t = r.view.window?.firstResponder as? NSTextView else { return "글 칸이 아님" }; t.doCommand(by: #selector(NSResponder.cancelOperation(_:))); try? await Task.sleep(for: .milliseconds(300)); return "ok"
      case "lit": return "\(r.flashing)"
      case "rects": return r.marks.map { k in "\(k.page + 1) \(k.shape.rawValue) " + k.rects.map { "\(Int($0.minX.rounded())),\(Int($0.minY.rounded())),\(Int($0.maxX.rounded())),\(Int($0.maxY.rounded()))" }.joined(separator: " ") }.joined(separator: "\n")
      case "zoom": switch a[3] { case "fit": r.fit(); case "1": r.zoom(nil); default: r.zoom(CGFloat(Double(a[3])!)) }; return "\(r.view.scaleFactor)"
      case "outline": func f(_ l: [OutlineItem], _ d: Int) -> [String] { l.flatMap { [String(repeating: " ", count: d) + "\($0.title)(\($0.page + 1))"] + f($0.children ?? [], d + 1) } }; return f(r.outline, 0).joined(separator: " / ")
      case "toc": func f(_ l: [OutlineItem]) -> OutlineItem? { for i in l { if i.title.contains(a[3]) { return i }; if let x = f(i.children ?? []) { return x } }; return nil }; guard let i = f(r.outline) else { return "없음" }; r.go(i); try? await Task.sleep(for: .milliseconds(300)); return "\(r.page + 1)쪽, 지금 \(r.section == i.id ? "같은 절" : "다른 절 \(r.section ?? -1)")"
      case "page": r.go(page: Int(a[3])! - 1); try? await Task.sleep(for: .milliseconds(900)); return "\(r.page + 1)/\(r.count)"
      case "click": // 화면에 보이는 자리를 누른 것처럼
        guard let k = r.marks.first(where: { $0.quote.hasPrefix(a[3]) }), let p = r.view.document?.page(at: k.page) else { return "없음" }
        let b = p.bounds(for: .cropBox), q = k.rects[0]; r.settle(click: r.view.convert(CGPoint(x: b.minX + q.midX, y: b.maxY - q.midY), from: p)); return r.palette == nil ? "안 뜸" : "뜸"
      default: return "모르는 명령"
      }
    case "desk":
      guard let p = find(a[1]), let d = Desk.open[p.id] else { return "안 열림" }
      func row(_ q: String) -> NoteRow? { d.note.rows.first { r in r.parts.map(\.text).joined().contains(q) || r.mark.quote.contains(q) || r.mark.memo.contains(q) } }
      func place() -> String { d.shown.map { l in d.readers[l].flatMap { r in r.spot().map { "\(l.rawValue) \($0.spot.page + 1)쪽 y\(Int($0.spot.y))" } } ?? "\(l.rawValue) -" }.joined(separator: " / ") }
      switch a[2] {
      case "note": for _ in 0..<80 where !d.ready { try? await Task.sleep(for: .milliseconds(100)) }
        return "\(d.counts), 짝 \(d.note.pairs.count)\n" + d.note.rows.map { r in "[\(r.section)] \(r.page.map { "\($0 + 1)쪽" } ?? "-") \(r.mark.name) \(r.lang.rawValue)\(r.missing ? " 못 찾음" : "")\(r.unsure ? " 확인 필요" : "") | \(r.before.suffix(40)) «\(r.parts.map { $0.on ? "==\($0.text)==" : $0.text }.joined())» \(r.after.prefix(40)) | \(r.mark.memo) | \(r.other.prefix(60))" }.joined(separator: "\n")
      case "mode": d.mode = ["note": .note, "links": .links, "summary": .summary][a[3]] ?? .read; try? await Task.sleep(for: .milliseconds(400)); return d.mode.rawValue
      case "lang": if a[3] == "both" { d.sideBySide() } else { d.read(Lang(rawValue: a[3])!) }; try? await Task.sleep(for: .milliseconds(1200)); return place()
      case "rows": return JSON.array(d.note.rows.map { r in [.string(r.section), .number(Double(r.page ?? -1)), .string(r.before), .array(r.parts.map { [.string($0.text), .bool($0.on)] }), .string(r.after), .string(r.other), .string(r.mark.memo), .string(r.mark.name), .bool(r.missing), .bool(r.unsure)] }).text
      case "place": return place()
      case "near": // 화면의 같은 높이에 놓인 문장이 양쪽에서 같은지 본다
        return d.shown.map { l in guard let r = d.readers[l], let at = r.spot()?.spot, let t = d.note.texts[l] else { return "-" }; let s = t.sentences.last { ($0.pieces[0].page, $0.pieces[0].y) <= (at.page, at.y + 4) }; return "\(l.rawValue) \(at.page + 1)쪽 M" + (s?.text.firstMatch(of: /M(\d+)/).map { String($0.output.1) } ?? "?") }.joined(separator: " / ")
      case "scroll": // 사용자가 굴린 것처럼 한쪽을 움직인다
        guard let r = d.readers[Lang(rawValue: a[3])!], let s = r.view.documentView?.enclosingScrollView else { return "없음" }
        r.opening = false; d.lead(r); var o = s.contentView.bounds.origin; o.y += CGFloat(Double(a[4])!) * (r.view.documentView!.isFlipped ? 1 : -1); s.contentView.scroll(to: s.contentView.constrainBoundsRect(CGRect(origin: o, size: s.contentView.bounds.size)).origin); s.reflectScrolledClipView(s.contentView); try? await Task.sleep(for: .milliseconds(250)); return place()
      case "show": guard let r = row(a[3]) else { return "없음" }; d.show(r); try? await Task.sleep(for: .milliseconds(1100)); return "\(d.mode.rawValue) \(place())"
      case "memo": guard let r = row(a[3]) else { return "없음" }; d.editor.write(r.id, a[4]); return "ok"
      case "erase": guard let r = row(a[3]) else { return "없음" }; d.editor.erase(r.id); return "ok"
      case "mirror": return Lang.allCases.map { l in "\(l.rawValue): \(d.readers[l]?.mirrored().joined(separator: ", ") ?? "-")" }.joined(separator: " | ")
      case "touch": if let r = d.readers[Lang(rawValue: a[3])!] { d.touched(r) }; return d.lang.rawValue
      case "now": return "\(d.mode.rawValue), 패널 \(d.showsNote), 고른 줄 \(d.row(d.current)?.parts.map(\.text).joined().prefix(30) ?? "없음"), 단추 \(d.active?.palette == nil ? "없음" : "있음"), 찾기 \(d.active?.searching ?? false)"
      case "tapmirror": // 반대쪽 옅은 표시를 누른다
        guard let r = d.readers[Lang(rawValue: a[3])!], let q = r.mirrorPoint() else { return "없음" }; r.settle(click: q); return "\(d.row(d.current)?.parts.map(\.text).joined().prefix(40) ?? "없음")"
      case "command": guard let c = Command(rawValue: a[3]) else { return "없는 명령" }; let on = c.enabled(d); if on { c.run(d) }; try? await Task.sleep(for: .milliseconds(400)); return "\(on ? "함" : "꺼짐") \(d.mode.rawValue) \(place()) 뒤로 \(d.canGoBack) 앞으로 \(d.canGoForward)"
      case "cite": // 쪽에 있는 몇째 링크를 마우스로 누른다
        guard let r = d.active, let p = r.view.document?.page(at: Int(a[3])! - 1), let w = r.view.window else { return "없음" }
        let ls = p.annotations.filter { $0.type == "Link" && ($0.destination ?? ($0.action as? PDFActionGoTo)?.destination) != nil }; guard ls.indices.contains(Int(a[4])!) else { return "링크 \(ls.count)개" }
        let l = ls[Int(a[4])!], b = p.bounds(for: .cropBox); r.opening = false; r.align(.init(page: Int(a[3])! - 1, x: 0, y: b.maxY - l.bounds.maxY), at: 0.5); try? await Task.sleep(for: .milliseconds(250)); let was = place(), q = r.view.convert(CGPoint(x: l.bounds.midX, y: l.bounds.midY), from: p)
        for t in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let e = NSEvent.mouseEvent(with: t, location: r.view.convert(q, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { if t == .leftMouseUp { NSApp.postEvent(e, atStart: false) } else { w.sendEvent(e) } } }
        try? await Task.sleep(for: .milliseconds(600)); let at = r.spot(at: 0.25)?.spot, ref = d.note.texts[d.lang]?.sentences.filter { $0.aside == .ref && $0.pieces[0].page == at?.page && $0.pieces[0].y > (at?.y ?? 0) - 10 }.min { $0.pieces[0].y < $1.pieces[0].y }
        return "링크 \(ls.count)개 [\(p.selection(for: l.bounds)?.string ?? "")] \(was) → \(place()) 뒤로 \(d.canGoBack) | 간 곳: \(ref?.text.prefix(70) ?? "-") | 밝힌 곳 \(r.flashing)"
      case "stick": guard let r = d.active else { return "없음" }; r.stick(at: CGPoint(x: Double(a[3])!, y: Double(a[4])!)); try? await Task.sleep(for: .milliseconds(500)); return d.editor.notice ?? "\(r.palette.map { "\($0)" } ?? "단추 없음")"
      case "print": guard let f = m.files(of: p.id).first, let data = try? m.store.annotated(f), let doc = PDFDocument(data: data), let op = doc.printOperation(for: .shared, scalingMode: .pageScaleDownToFit, autoRotate: true) else { return "준비 못 함" }; return "프린트 준비됨 \(doc.pageCount)쪽 \(op.jobTitle ?? "")"
      case "past": return d.note.past.map(\.memo).joined(separator: ", ")
      case "restore": guard let p = d.note.past.first else { return "없음" }; d.editor.restore(p); return "ok"
      case "md": return (try? markdown(p.title, d.note.rows, links: m.store.links(of: p.id))) ?? "실패"
      case "pdf": guard let f = m.files(of: p.id).first(where: { $0.lang == d.lang }) else { return "없음" }; await d.write(to: URL(fileURLWithPath: a[3])) { [store = m.store] in try store.annotated(f) ?? Data() }; return d.editor.notice ?? "ok"
      default: return "모르는 명령"
      }
    case "link": guard let p = find(a[1]), let q = find(a[2]), let r = Relation(rawValue: a[3]) else { return "없음" }
      var ids: [String] = []; if a.count > 5 { ids = await m.noteRows(of: [p.id, q.id]).flatMap(\.rows).filter { $0.mark.quote.contains(a[5]) }.map(\.id) }
      do { try m.connect(PaperLink(from: p.id, to: q.id, relation: r, reason: a.count > 4 ? a[4] : "", marks: ids), was: nil, undo: nil); return "ok" } catch { return "\(error)" }
    case "links": return m.library.links.map { l in "\(m.paper(l.from)?.title.prefix(20) ?? "") -\(l.relation.name)-> \(m.paper(l.to)?.title.prefix(20) ?? "") | \(l.reason) | 근거 \(l.marks.count)" }.sorted().joined(separator: "\n")
    case "unlink": guard let l = m.library.links.first(where: { $0.reason.contains(a[1]) }) else { return "없음" }; m.disconnect(l.id, undo: nil); return "ok"
    case "graphpick": return "\(m.picked.compactMap { m.paper($0)?.title.prefix(16) }.joined())"
    case "graphdrag": // 창의 왼쪽 위에서 잰 두 자리 사이를 끈다
      guard let w = window(a[1]) else { return "창 없음" }; let v = a.dropFirst(2).map { Double($0)! }
      func ev(_ t: NSEvent.EventType, _ x: Double, _ y: Double) -> NSEvent? { NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: w.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) }
      ev(.leftMouseDown, v[0], v[1]).map(w.sendEvent); for k in 1...8 { let t = Double(k) / 8; ev(.leftMouseDragged, v[0] + (v[2] - v[0]) * t, v[1] + (v[3] - v[1]) * t).map(w.sendEvent); try? await Task.sleep(for: .milliseconds(20)) }; ev(.leftMouseUp, v[2], v[3]).map(w.sendEvent); try? await Task.sleep(for: .milliseconds(300)); return "고정 \(m.graph.fixed.count) 맞춤 \(m.graph.fitted) 옮김 \(Int(m.graph.offset.width)),\(Int(m.graph.offset.height)) 배율 \(String(format: "%.2f", m.graph.zoom))"
    case "filter": m.graph.relation = a[1] == "all" ? nil : Relation(rawValue: a[1]); m.graph.folder = a.count > 2 ? m.library.folders.first { $0.name == a[2] }?.id : nil; try? await Task.sleep(for: .milliseconds(700)); return "ok"
    case "help": guard let i = NSApp.mainMenu?.items.last?.submenu?.items.first(where: { $0.title.contains("단축키") }) else { return "없음" }; _ = i.target?.perform(i.action, with: i); try? await Task.sleep(for: .milliseconds(700)); return NSApp.windows.filter(\.isVisible).map(\.title).joined(separator: ", ")
    case "graph": m.showsGraph = true; try? await Task.sleep(for: .milliseconds(900)); return m.graph.points.sorted { $0.key < $1.key }.map { "\(m.paper($0.key)?.title.prefix(14) ?? "?") \(Int($0.value.x)),\(Int($0.value.y))" }.joined(separator: " | ")
    case "sheetlink": if let p = find(a[1]) { m.sheet = .link(a.count > 2 ? m.library.links.first : nil, paper: p.id) }; try? await Task.sleep(for: .milliseconds(900)); return "ok"
    case "shotsheet": guard let w = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent != nil }), let v = w.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return "시트 없음" }; v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[1])); return "ok"
    case "shotpop": guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title.isEmpty && $0.sheetParent == nil }), let v = w.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return "작은 창 없음" }; v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[1])); return "ok"
    case "nosheet": m.sheet = nil; m.notice = nil; try? await Task.sleep(for: .milliseconds(400)); return "ok"
    case "reveal": guard let p = find(a[1]), let k = m.files(of: p.id).flatMap({ (try? m.store.marks(file: $0.id)) ?? [] }).first(where: { $0.quote.contains(a[2]) }) else { return "없음" }; m.reveal(k.id); return "ok"
    case "settings": NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil); try? await Task.sleep(for: .milliseconds(700)); return NSApp.windows.filter(\.isVisible).map(\.title).joined(separator: ", ")
    case "twins": return m.twins.map { "\(m.paper($0.paper)?.title ?? "") ~ \($0.other.title)" }.joined(separator: "\n")
    case "bundle": if a.count > 2, let from = find(a[1]), let into = find(a[2]) { m.twins = []; m.bundle(from.id, into.id, undo: nil); return m.notice ?? "ok" }; if let t = m.twins.first { m.twins.removeFirst(); m.bundle(t.paper, t.other.id, undo: nil) }; return m.notice ?? "ok"
    case "keep": guard let p = find(a[1]) else { return "없음" }; m.keep([p.id], a.count < 3 || a[2] != "0"); return "ok"
    case "bundle2": guard let p = find(a[1]), let q = find(a[2]) else { return "없음" }; m.notice = nil; m.bundle(p.id, q.id, undo: nil); return m.notice ?? "ok"
    case "separate": guard let p = find(a[1]) else { return "없음" }; m.separate(p.id, undo: nil); return "ok"
    case "addto": guard let p = find(a[1]) else { return "없음" }; m.notice = nil; m.add(a.dropFirst(2).map { URL(fileURLWithPath: $0) }, to: p.id); try? await Task.sleep(for: .milliseconds(300)); while m.adding > 0 { try? await Task.sleep(for: .milliseconds(50)) }; try? await Task.sleep(for: .milliseconds(700)); return m.notice ?? "ok"
    case "front": // 화면이 잠겨 있어도 시험할 수 있게, 이 창을 앞에 있는 창으로 취급한다
      guard let w = window(a[1]) else { return "창 없음" }
      if !Self.pretending { Self.pretending = true
        for (c, n): (AnyClass, Selector) in [(NSWindow.self, #selector(getter: NSWindow.isKeyWindow)), (NSWindow.self, #selector(getter: NSWindow.isMainWindow)), (NSApplication.self, #selector(getter: NSApplication.isActive))] {
          let f: @convention(block) (AnyObject) -> Bool = { o in MainActor.assumeIsolated { o is NSApplication || o === Self.key } }
          if let m = class_getInstanceMethod(c, n) { method_setImplementation(m, imp_implementationWithBlock(f)) }
        }
        let k: @convention(block) (AnyObject) -> NSWindow? = { _ in MainActor.assumeIsolated { Self.key } }
        for n in [#selector(getter: NSApplication.keyWindow), #selector(getter: NSApplication.mainWindow)] { if let m = class_getInstanceMethod(NSApplication.self, n) { method_setImplementation(m, imp_implementationWithBlock(k)) } }
      }
      let c = NotificationCenter.default, old = Self.key; Self.key = nil
      // 창을 닫으면 시스템이 앞에서 물러났다고 알린다. 같은 창을 다시 열 때도 그 차례를 지킨다.
      if let old { c.post(name: NSWindow.didResignKeyNotification, object: old); c.post(name: NSWindow.didResignMainNotification, object: old) }
      if old != nil { try? await Task.sleep(for: .milliseconds(100)) }; Self.key = w
      c.post(name: NSApplication.didBecomeActiveNotification, object: NSApp); w.becomeMain(); w.becomeKey(); c.post(name: NSWindow.didBecomeMainNotification, object: w); c.post(name: NSWindow.didBecomeKeyNotification, object: w); try? await Task.sleep(for: .milliseconds(500)); return "\(w.isKeyWindow)"
    case "state": return "\(m.isFront ? m.tab ?? "library" : "없음") \(m.picked.count) \(m.frontDesk?.active?.canPaint.description ?? "PDF 없음")"
    case "close": if let p = find(a[1]), m.tabs.contains(p.id) { m.closeTab(p.id) } else { window(a[1])?.performClose(nil) }; try? await Task.sleep(for: .milliseconds(500)); return "ok"
    case "clickat": // 창의 왼쪽 위에서 잰 자리를 누른다
      guard let w = window(a[1]) else { return "창 없음" }; let q = CGPoint(x: Double(a[2])!, y: w.frame.height - Double(a[3])!), mods: NSEvent.ModifierFlags = a.count > 4 ? (a[4] == "@" ? .command : .shift) : []
      for t in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let e = NSEvent.mouseEvent(with: t, location: q, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { if t == .leftMouseUp { NSApp.postEvent(e, atStart: false) } else { w.sendEvent(e) } } }
      try? await Task.sleep(for: .milliseconds(600)); return "ok"
    case "press": // 사람처럼 누른다. 누름과 뗌 사이를 띄우고, 모두 앱의 이벤트 줄을 거친다.
      guard let w = window(a[1]) else { return "창 없음" }; let q = CGPoint(x: Double(a[2])!, y: w.frame.height - Double(a[3])!)
      func post(_ t: NSEvent.EventType) { if let e = NSEvent.mouseEvent(with: t, location: q, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) } }
      post(.leftMouseDown); try? await Task.sleep(for: .milliseconds(a.count > 4 ? Int(a[4])! : 70)); post(.leftMouseUp); try? await Task.sleep(for: .milliseconds(350)); return "ok"
    case "ai":
      let ai = m.ai; ai.open = { u in Task { _ = try? await URLSession.shared.data(from: u) } }
      func wait(_ f: () -> Bool) async { for _ in 0..<200 where !f() { try? await Task.sleep(for: .milliseconds(50)) } }
      switch a[1] {
      case "signin": ai.signIn(consent: a.count > 2); await wait { !ai.waiting }; return ai.error.isEmpty ? "ok \(ai.login.email) \(ai.isOn) \(ai.modelName)" : ai.error
      case "signout": await ai.signOut(); return ai.error.isEmpty ? "ok" : ai.error
      case "state": return "로그인 \(ai.login.isOn) 요금제 \(ai.login.hasPlan) 모델 \(ai.models.map(\.name).joined(separator: ",")) 고른 것 \(ai.model) 알림 \(m.notice ?? "-") 오류 \(ai.error)"
      case "stop": if let p = find(a[2]) { ai.stop(p.id); await wait { !ai.isWorking(p.id) } }; return "ok"
      case "erase": if let p = find(a[2]) { ai.erase(p.id) }; return "ok"
      case "make", "draft": guard let p = find(a[2]), let d = Desk.open[p.id] else { return "없음" }; await wait { d.ready }; guard let (l, t) = [Lang.en, .ko].lazy.compactMap({ l in d.note.texts[l].map { (l, $0) } }).first else { return "글 없음" }; ai.summarize(p.id, t, l, note: a[1] == "draft" ? d.note : nil, undo: d.undo); if a.count > 3 { try? await Task.sleep(for: .milliseconds(Int(a[3])!)); return "만드는 중 \(ai.works[p.id]?.parts.flatMap(\.lines).count ?? -1)줄" }; await wait { !ai.isWorking(p.id) }; fallthrough
      case "summary":
        guard let p = find(a[2]) else { return "없음" }; ai.load(p.id); var out = ai.works[p.id]?.error.map { "오류 " + $0.text + "\n" } ?? ""; guard let s = ai.saved[p.id] else { return out + "요약 없음" }
        for part in s.parts { out += "[\(part.title)]\n"; for l in part.lines { let ids: [String] = l.proofs.map { String($0.n) }; out += "- \(l.kind.map { "(\($0.name)) " } ?? "")\(l.text) <\(ids.joined(separator: ","))>\(l.mine ? " 내가" : "")\(l.about.map { " ← " + $0 } ?? "")\n" } }
        return out + "\(s.model) \(s.lang.rawValue) 자름 \(s.cut)"
      case "engine": ai.engine = a[2] == "claude" ? .claude : .chatgpt; if a.count > 3 { ai.claudeModel = a[3] }; if ai.engine == .claude { await ai.checkClaude() }; return "\(ai.engine.rawValue) \(ai.isOn) \(ai.claude.map { "\($0)" } ?? "-")"
      case "place": guard let p = find(a[2]) else { return "없음" }; let id = (try? m.store.place(.summary, p.id)) ?? ""; ai.heard([(.ask, id)]); return id
      case "state2": guard let p = find(a[2]) else { return "없음" }; return "\(ai.isWorking(p.id)) \(ai.works[p.id]?.parts.count ?? -1)"
      case "helps": if a.count > 2 { ai.helps = a[2] == "1" }; return "\(ai.helps) \(m.sync.opened)"
      case "notes": ai.sendsNotes = a[2] == "1"; return "\(ai.sendsNotes)"
      case "ask": guard let p = find(a[2]), let d = Desk.open[p.id] else { return "없음" }; await wait { d.ready }; guard let (l, t) = d.source else { return "글 없음" }; ai.ask(p.id, a[3], quote: d.quote, t, l, notes: ai.notes(of: d)); d.quote = nil; if a.count > 4 { try? await Task.sleep(for: .milliseconds(Int(a[4])!)); return "받는 중 \(ai.answers[p.id]?.text.count ?? -1)자" }; await wait { !ai.isAsking(p.id) }; fallthrough
      case "talk": guard let p = find(a[2]) else { return "없음" }; ai.loadTalk(p.id); var out = ai.answers[p.id]?.error.map { "오류 " + $0.text + "\n" } ?? ""; for t in ai.talks[p.id]?.turns ?? [] { let ids: [String] = t.proofs.map { String($0.n) }; out += "\(t.who.rawValue)\(t.by.map { "[" + $0 + "]" } ?? "")\(t.stopped ? "(멈춤)" : ""): \(t.quote.map { "«" + $0.prefix(40) + "» " } ?? "")\(t.text.replacing("\n", with: " ⏎ ")) <\(ids.joined(separator: ","))>\n" }; return out.isEmpty ? "대화 없음" : out
      case "visual":
        // 그림은 다른 프로세스가 그려서 창 사진에 나오지 않는다. 그림만 따로 찍고, 안의 글을 실행해 본다.
        func webs(_ v: NSView) -> [Web] { (v as? Web).map { [$0] } ?? v.subviews.flatMap(webs) }
        let all = NSApp.windows.filter(\.isVisible).flatMap { $0.contentView.map(webs) ?? [] }; guard let w = a[2] == "last" ? all.last : all[safe: Int(a[2]) ?? 0] else { return "그림 없음" }
        if a[3] == "where" { return "\(Int(w.convert(w.bounds, to: nil).minY))" }; if a[3] == "large" { NotificationCenter.default.post(name: VisualCard.enlarge, object: nil); return "ok" }
        if a[3] == "shot" { let i = try? await w.takeSnapshot(configuration: nil); guard let t = i?.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { return "못 찍음" }; try? p.write(to: URL(fileURLWithPath: a[4])); return "ok \(all.count) \(Int(w.frame.width))x\(Int(w.frame.height))" }
        do { let r = try await w.evaluateJavaScript(a[4]); return "\(r ?? "없음")" } catch { return "오류 \((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error.localizedDescription)" }
      case "hush": if let p = find(a[2]) { ai.hush(p.id); await wait { !ai.isAsking(p.id) } }; return "ok"
      case "forget": if let p = find(a[2]) { ai.forget(p.id) }; return "ok"
      case "quote": guard let p = find(a[2]), let d = Desk.open[p.id] else { return "없음" }; return "\(d.panel.rawValue) \(d.quote ?? "-")"
      case "seek": // 관계 찾기. 논문 이름을 주면 그 논문과 다른 논문 사이만 본다
        let f = a.count > 2 && !a[2].isEmpty ? find(a[2])?.id : nil, key = f ?? "graph-\(m.graph.folder ?? "")"; ai.seek(key, m.library.papers, focus: f, links: m.library.links); if a.count > 3 { try? await Task.sleep(for: .milliseconds(Int(a[3])!)); return "찾는 중 \(ai.isSeeking(key))" }; await wait { !ai.isSeeking(key) }; if let e = ai.searches[key]?.error { return "오류 \(e.text)" }; fallthrough
      case "hints": return ai.hints.isEmpty ? "제안 없음" : ai.hints.map { h in "\(m.paper(h.from)?.title.prefix(12) ?? "?") -\(h.relation.name)-> \(m.paper(h.to)?.title.prefix(12) ?? "?") | \(h.reason) | \(h.proofs.map { "\(m.paper($0.paper)?.title.prefix(5) ?? "?")\($0.n)" }.joined(separator: ","))" }.joined(separator: "\n")
      case "stopseek": let key = a.count > 2 ? find(a[2])?.id ?? "graph-" : "graph-"; ai.stopSeeking(key); await wait { !ai.isSeeking(key) }; return "ok"
      case "hint": // 제안을 하나 만들어 둔다: 논문, 논문, 관계, 이유
        guard let p = find(a[2]), let q = find(a[3]), let r = Relation(rawValue: a[4]) else { return "없음" }; let e = [p, q].compactMap { p in (try? m.store.document(of: p.id)).flatMap { d in d.map { Evidence(paper: p.id, lang: $0.0, n: 1, text: $0.1.sentences[1].text) } } }; try? m.store.setHint(Hint(from: p.id, to: q.id, relation: r, reason: a[5], proofs: e, model: "시험")); ai.loadHints(); return "\(ai.hints.count)"
      case "accept": if let h = ai.hints[safe: Int(a[2])!] { m.accept(h, undo: m.undo) }; return m.notice ?? "ok"
      case "pass": if let h = ai.hints[safe: Int(a[2])!] { m.pass(h) }; return m.notice ?? "ok"
      case "prove": guard let h = ai.hints[safe: Int(a[2])!], let e = h.proofs[safe: Int(a[3])!] else { return "없음" }; m.reveal(e); for _ in 0..<80 { try? await Task.sleep(for: .milliseconds(50)); if Desk.open[e.paper]?.active?.flashing ?? 0 > 0 { break } }; guard let d = Desk.open[e.paper] else { return "안 열림" }; return "\(m.paper(e.paper)?.title.prefix(12) ?? "") \(d.mode.rawValue) \((d.active?.page ?? -1) + 1)쪽 밝힌 곳 \(d.active?.flashing ?? 0) | \(e.text.prefix(50))"
      case "goto": guard let p = find(a[2]), let d = Desk.open[p.id], let k = ai.talks[p.id], let q = k.turns.last?.proofs.first else { return "근거 없음" }; d.show(q, from: k.lang); try? await Task.sleep(for: .milliseconds(900)); return "\(d.lang.rawValue) \(d.active.map { $0.page + 1 } ?? 0)쪽 밝힌 곳 \(d.active?.flashing ?? 0) | \(q.text.prefix(50))"
      case "proof": guard let p = find(a[2]), let d = Desk.open[p.id], let s = ai.saved[p.id] else { return "없음" }; let l = s.parts.flatMap(\.lines)[Int(a[3])!]; guard let q = l.proofs.first else { return "근거 없음" }; d.show(q, from: s.lang); try? await Task.sleep(for: .milliseconds(900))
        var at: [String] = []; for l in d.shown { if let x = d.readers[l]?.spot()?.spot { at.append("\(l.rawValue) \(x.page + 1)쪽 y\(Int(x.y))") } }
        return d.mode.rawValue + " " + at.joined(separator: " / ") + " 밝힌 곳 \(d.active?.flashing ?? 0) | " + String(q.text.prefix(60))
      default: return "모르는 명령"
      }
    case "quit": DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }; return "ok"
    case "pid": return "\(ProcessInfo.processInfo.processIdentifier)"
    case "away": NSApp.hide(nil); return "ok"
    case "key": // 키보드처럼 앱의 이벤트 줄을 거쳐 누른다: TAB, BACKTAB, RET, ESC
      guard let w = window("창"), let k = ["TAB": ("\t", 48, []), "BACKTAB": ("\u{19}", 48, .shift), "RET": ("\r", 36, []), "ESC": ("\u{1b}", 53, [])][a[1]] as (String, UInt16, NSEvent.ModifierFlags)? else { return "?" }
      Self.strike(k.0, k.1, k.2, in: w); try? await Task.sleep(for: .milliseconds(350)); return "ok"
    case "chord":
      let ch = ["TAB": "\t", "RET": "\r", "ESC": "\u{1b}", "DOWN": "\u{F701}", "UP": "\u{F700}"][a[1]] ?? a[1]; var f: NSEvent.ModifierFlags = []; for c in a[2] { switch c { case "^": f.insert(.control); case "@": f.insert(.command); case "$": f.insert(.shift); case "~": f.insert(.option); default: break } }
      guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: UInt16(a[3])!) else { return "?" }
      NSApp.sendEvent(e); let done = true
      if let k = Self.key, !k.isVisible { Self.key = nil; for n in [NSWindow.didResignKeyNotification, NSWindow.didResignMainNotification] { NotificationCenter.default.post(name: n, object: k) }; k.resignKey(); k.resignMain() }
      try? await Task.sleep(for: .milliseconds(400)); return "\(done)"
    case "windows": return NSApp.windows.filter(\.isVisible).map { w in "\(w.title) / \(w.identifier?.rawValue.hasPrefix("library") == true ? m.desk.map { d in d.mode == .read ? d.active.map { "\($0.page + 1) / \($0.count)쪽" } ?? "" : d.counts } ?? "\(m.library.papers.count)편" : w.subtitle)" }.joined(separator: "\n")
    case "size": if let w = window(a[1]) { w.setContentSize(NSSize(width: Double(a[2])!, height: Double(a[3])!)) }; return "ok"
    case "dark": NSApp.appearance = NSAppearance(named: a[1] == "1" ? .darkAqua : .aqua); return "ok"
    case "menu":
      // 메뉴 막대의 항목을 이름으로 누른다. 이름만 주면 그 메뉴의 항목을 보여 준다.
      guard let top = NSApp.mainMenu?.items.first(where: { $0.title == a[1] || (a[1] == "앱" && $0 === NSApp.mainMenu?.items.first) })?.submenu else { return NSApp.mainMenu?.items.map(\.title).joined(separator: ", ") ?? "" }
      top.delegate?.menuNeedsUpdate?(top); top.delegate?.menuWillOpen?(top); top.update(); try? await Task.sleep(for: .milliseconds(200)); defer { top.delegate?.menuDidClose?(top) }
      guard a.count > 2 else { return top.items.map { $0.isSeparatorItem ? "-" : $0.title + ($0.keyEquivalent.isEmpty ? "" : " [\($0.keyEquivalentModifierMask.contains(.shift) ? "⇧" : "")⌘\($0.keyEquivalent)]") + ($0.isEnabled ? "" : " (꺼짐)") }.joined(separator: ", ") }
      guard let i = top.items.firstIndex(where: { $0.title.hasPrefix(a[2]) }) else { return "항목 없음" }
      top.performActionForItem(at: i); return "ok"
    case "tabs": return m.tabs.map { (m.tab == $0 ? "*" : "") + String(m.paper($0)?.title.prefix(18) ?? "?") }.joined(separator: " | ") + " / 살아 있는 화면 \(m.desks.count) / 닫은 탭 \(m.closed.count)"
    case "lines": // 쪽마다 줄을 골라 표시를 많이 만든다
      guard let p = find(a[1]), let r = Desk.open[p.id]?.active, let doc = r.view.document else { return "안 열림" }; var made = 0; let want = Int(a[2])!
      for n in 0..<doc.pageCount { for y in stride(from: 640.0, to: 120, by: -90) where made < want { if let page = doc.page(at: n), let s = page.selectionForLine(at: CGPoint(x: 250, y: y)), (s.string ?? "").count > 30 { r.view.setCurrentSelection(s, animate: false); r.settle(); r.paint(Pen.highlights[made % Pen.highlights.count]); made += 1; try? await Task.sleep(for: .milliseconds(25)) } } }
      return "\(made)"
    case "wheel": // 창의 한 자리에서 굴린다. 그래프처럼 신호를 가로채는 곳까지 거친다.
      guard let w = window("창") else { return "창 없음" }; let at = w.convertPoint(toScreen: CGPoint(x: Double(a[1])!, y: w.frame.height - Double(a[2])!)), top = NSScreen.screens[0].frame.height; var seen = "창 모름"
      for _ in 0..<Int(a[3])! {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -30, wheel2: 0, wheel3: 0)!; e.location = CGPoint(x: at.x, y: top - at.y); e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        for f in [CGEventField.mouseEventWindowUnderMousePointer, .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, CGEventField(rawValue: 51)!] { e.setIntegerValueField(f, value: Int64(w.windowNumber)) }
        if let n = NSEvent(cgEvent: e) { Wheel.at = CGPoint(x: Double(a[1])!, y: w.frame.height - Double(a[2])!); object_setClass(n, Wheel.self); seen = n.window === w ? "창 맞음 \(Int(n.locationInWindow.x)),\(Int(n.locationInWindow.y))" : "창 모름 \(n.windowNumber)"; NSApp.sendEvent(n) }; try? await Task.sleep(for: .milliseconds(12))
      }
      try? await Task.sleep(for: .milliseconds(200)); return "\(seen) 그래프 \(Int(m.graph.offset.width)),\(Int(m.graph.offset.height)) 논문 \(m.desk?.active.map { r in "\(r.page + 1)쪽 \(Int(r.view.documentView?.enclosingScrollView?.contentView.bounds.minY ?? 0))" } ?? "-")"
    case "blink": // 오른쪽 판에서 작은 것 하나(메모 보내기의 체크 표시)가 바뀔 때 드는 시간을 잰다
      guard let w = window(a[1]) else { return "창 없음" }; let clock = ContinuousClock(), was = m.ai.sendsNotes; var took: [Double] = []
      for k in 0..<Int(a[2])! { try? await Task.sleep(for: .milliseconds(20)); let t = clock.now; m.ai.sendsNotes = k % 2 == 0; await Task.yield(); w.updateConstraintsIfNeeded(); w.layoutIfNeeded(); w.displayIfNeeded(); CATransaction.flush(); took.append((clock.now - t) / .milliseconds(1)) }
      m.ai.sendsNotes = was; let o = took.sorted(); return "작은 변화 \(o.count)번, 가운데 \(o[o.count / 2].formatted(.number.precision(.fractionLength(1))))ms, 느린 5% \(o[o.count * 95 / 100].formatted(.number.precision(.fractionLength(1))))ms, 가장 느림 \(o.last!.formatted(.number.precision(.fractionLength(1))))ms"
    case "roll": // 오른쪽 판을 트랙패드로 굴린 것처럼 움직이며 한 번에 걸린 시간을 잰다
      guard let w = window(a[1]), let root = w.contentView else { return "창 없음" }; var all: [NSScrollView] = []
      func walk(_ v: NSView) { if let s = v as? NSScrollView, (s.convert(s.bounds, to: nil).minX > w.frame.width * 0.65) != a.contains("pdf") { all.append(s) }; v.subviews.forEach(walk) }; walk(root)
      guard let s = all.max(by: { $0.frame.height < $1.frame.height }), let doc = s.documentView else { return "스크롤할 것 없음" }
      let count = Int(a[2])!, mouse = s.convert(CGPoint(x: s.bounds.midX, y: s.bounds.midY), to: nil), clock = ContinuousClock(); var took: [Double] = [], gaps: [Double] = [], path: [Int] = [], from = s.contentView.bounds.minY, far = 0.0, late = 0, down = true, last = clock.now
      for k in 0..<count {
        try? await Task.sleep(for: .milliseconds(6)); let t = clock.now; if k > 0 { gaps.append((t - last) / .milliseconds(1)); if t - last > .milliseconds(25) { late += 1 } }; last = t
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: down ? -24 : 24, wheel2: 0, wheel3: 0)!; e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); s.scrollWheel(with: NSEvent(cgEvent: e)!)
        if a.contains("mouse"), let m = NSEvent.mouseEvent(with: .mouseMoved, location: mouse, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { w.sendEvent(m) }
        w.layoutIfNeeded(); w.displayIfNeeded(); CATransaction.flush(); took.append((clock.now - t) / .milliseconds(1)); let y = s.contentView.bounds.minY; far += abs(y - from); if a.contains("trace") { path.append(Int(y)) }; let end = doc.frame.height - s.contentView.bounds.height; if a.contains("pdf") { if abs(y - from) < 1 { down.toggle() } } else if y <= 1 { down = true } else if y >= end - 1 { down = false }; from = y
      }
      let o = took.sorted(), g = gaps.sorted(); if !path.isEmpty { return "\(Int(s.frame.height))/\(Int(doc.frame.height)) " + path.map(String.init).joined(separator: " ") }; return "박자 가운데 \(Int(g[g.count / 2])) 느린 5% \(Int(g[g.count * 95 / 100])) 가장 느림 \(Int(g.last!))ms, "+"\(count)번, 글 높이 \(Int(doc.frame.height)), 움직인 거리 \(Int(far)), 가운데 \(o[o.count / 2].formatted(.number.precision(.fractionLength(1))))ms, 느린 5% \(o[o.count * 95 / 100].formatted(.number.precision(.fractionLength(1))))ms, 가장 느림 \(o.last!.formatted(.number.precision(.fractionLength(1))))ms, 8ms 넘음 \(o.count { $0 > 8 }), 16ms 넘음 \(o.count { $0 > 16 }), 늦은 박자 \(late)"
    case "tab": if a[1] == "+" || a[1] == "-" { m.stepTab(a[1] == "+" ? 1 : -1) } else { m.show(find(a[1])?.id) }; try? await Task.sleep(for: .milliseconds(400)); return m.tab.flatMap { m.paper($0)?.title } ?? "라이브러리"
    case "side": m.toggleSide(); try? await Task.sleep(for: .milliseconds(500)); return "ok"
    case "place": UserDefaults.standard.set(a[1] == "all" ? "all" : m.library.folders.first { $0.name == a[1] }?.id ?? a[1], forKey: "filter"); try? await Task.sleep(for: .milliseconds(400)); return "ok"
    case "picked": return m.selection.compactMap { m.paper($0)?.title.prefix(12) }.sorted().joined(separator: ",") + " 되돌리기 \(m.undoState.undo ?? "-")"
    case "responder": return "\(NSApp.windows.first { $0.isVisible }?.firstResponder.map { "\(type(of: $0))" } ?? "-")"
    case "occluded": return NSApp.windows.first { $0.isVisible }.map { $0.occlusionState.contains(.visible) ? "보임" : "가려짐" } ?? "-"
    case "above": NSApp.windows.first { $0.isVisible }?.orderFrontRegardless(); try? await Task.sleep(for: .milliseconds(300)); return "ok"
    case "extra": return NSApp.windows.filter { $0.isVisible && $0.title.isEmpty }.map { "\(type(of: $0)) \($0.frame) 자식 \($0.parent != nil)" }.joined(separator: "; ")
    case "frame": return NSApp.windows.first { $0.isVisible }.map { "\($0.frame)" } ?? "없음"
    case "toast": return m.toast?.text ?? "없음"
    case "toastundo": guard let u = m.toast?.undo else { return "되돌리기 없음" }; u(); try? await Task.sleep(for: .milliseconds(300)); return "ok"
    case "select": m.selection = Set(a.dropFirst().compactMap { find($0)?.id }); try? await Task.sleep(for: .milliseconds(400)); return "\(m.selection.count)"
    case "tool": guard let d = m.desk else { return "없음" }; d.tool = a[1] == "select" ? .select : a[1] == "note" ? .note : .pen(Pen(rawValue: a[1])!); try? await Task.sleep(for: .milliseconds(300)); return "\(d.tool)"
    case "id": return window(a[1]).map { "\($0.windowNumber)" } ?? "없음"
    case "page":
      guard let w = window(a[1]), let v = pdf(w.contentView), let p = v.currentPage else { return "PDF 없음" }
      let img = p.thumbnail(of: CGSize(width: 900, height: 1200), for: .cropBox); if let t = img.tiffRepresentation { try? NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[2])) }
      return "표시 \(p.annotations.count { ["Highlight", "Underline"].contains($0.type ?? "") })"
    case "keyloop": let w = window("창"); if a.count > 1 { w?.autorecalculatesKeyViewLoop = a[1] == "1" }; return "\(w?.autorecalculatesKeyViewLoop ?? false)"
    case "idle": // 가만히 둔 동안 화면이 멈추는 시간
      let h = Hitch(), c = Hitch.cpu(); try? await Task.sleep(for: .seconds(Double(a[1])!)); return "\(h.stop()), 한 일 \(Int((Hitch.cpu() - c) * 1000))ms"
    case "typingin": // 커서가 놓인 글 칸의 안내말
      guard let t = (NSApp.windows.first { $0.isVisible }?.firstResponder as? NSTextView) else { return "글 칸 아님" }; return ((t.delegate as? NSTextField)?.placeholderString ?? (t.delegate as? NSTextField)?.placeholderAttributedString?.string ?? "이름 없음")
    case "memolag": // 칠한 곳에 메모를 쓰고 닫을 때 화면이 얼마나 멈추는지 잰다. 논문, 몇째 표시, 글
      guard let p = find(a[1]), let d = Desk.open[p.id], let r = d.active else { return "안 열림" }; let l = r.marks.filter { $0.shape == .highlight }; guard let k = l[safe: Int(a[2])!], let w = r.view.window else { return "표시 없음 \(l.count)" }
      r.go(k); try? await Task.sleep(for: .milliseconds(500)); r.close(); w.makeFirstResponder(r.view); try? await Task.sleep(for: .milliseconds(500)); let up = Hitch(); r.open(k, memo: true); try? await Task.sleep(for: .milliseconds(1100)); let opened = up.stop()
      guard let t = w.firstResponder as? NSTextView, (t.delegate as? NSTextField)?.placeholderString?.contains("대목") ?? (t.string == k.memo) else { return "메모 칸이 아님 \(w.firstResponder.map { "\(type(of: $0))" } ?? "")" }; t.selectAll(nil)
      let typed = Hitch(); for c in a[3] { t.insertText(String(c), replacementRange: t.selectedRange()); try? await Task.sleep(for: .milliseconds(60)) }; let one = typed.stop()
      let way = a.count > 4 ? a[4] : "return", seen = Set((0..<r.count).flatMap { r.view.document?.page(at: $0)?.annotations ?? [] }.map(ObjectIdentifier.init)); try? await Task.sleep(for: .milliseconds(300))
      let shut = Hitch(), cpu = Hitch.cpu()
      switch way {
      case "click": // PDF의 빈 곳을 누른다
        for t in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let e = NSEvent.mouseEvent(with: t, location: r.view.convert(CGPoint(x: 60, y: 120), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { if t == .leftMouseUp { NSApp.postEvent(e, atStart: false) } else { w.sendEvent(e) } } }
      case "esc": t.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
      default: Self.strike("\r", 36, in: w)
      }
      try? await Task.sleep(for: .milliseconds(a.count > 5 ? Int(a[5])! : 2600)); return "열 때 \(opened) | 쓰는 동안 \(one) | 닫은 뒤 \(shut.stop()), 한 일 \(Int((Hitch.cpu() - cpu) * 1000))ms, 다시 그린 표시 \(Set((0..<r.count).flatMap { r.view.document?.page(at: $0)?.annotations ?? [] }.map(ObjectIdentifier.init)).subtracting(seen).count)개 | 카드 \(r.palette == nil ? "닫힘" : "열림") 저장 \(((try? store(r).marks(file: r.file.id)) ?? []).first { $0.id == k.id }?.memo == a[3])"
    case "shot":
      guard let w = window(a[1]), let v = w.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return "창 없음" }
      v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[2])); return "ok"
    default: return "모르는 명령"
    }
  }
  private static func store(_ r: Reader) -> Store { r.store }
  private static func strike(_ s: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = [], in w: NSWindow) { if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) } }
  static var pretending = false, key: NSWindow?
  private static func pdf(_ v: NSView?) -> PDFView? { (v as? PDFView) ?? v?.subviews.lazy.compactMap { pdf($0) }.first }
  private static func find(_ title: String) -> Paper? { AppModel.shared.library.papers.first { $0.title.hasPrefix(title) } }
  private static func window(_ title: String) -> NSWindow? { 
    // 창은 하나다. 논문 이름을 주면 그 탭을, 라이브러리의 이름을 주면 라이브러리를 앞에 놓고 그 창을 준다.
    if title == "창" { return NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix("library") == true } }
    let m = AppModel.shared, main = NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix("library") == true }
    if let w = NSApp.windows.first(where: { $0.isVisible && $0 !== main && $0.title.hasPrefix(title) }) { return w }
    if let p = m.library.papers.first(where: { $0.title.hasPrefix(title) && m.tabs.contains($0.id) }) { if m.tab != p.id { m.show(p.id) }; return main }
    if ["Paper Notes", "전체", "읽는 중", "읽을 예정", "읽음"].contains(where: title.hasPrefix) || m.library.folders.contains(where: { $0.name == title }) { if m.tab != nil { m.show(nil) }; return main }
    return nil
  }
}
/// 굴린 자리를 정해 줄 수 있는 스크롤 신호
private final class Wheel: NSEvent { nonisolated(unsafe) static var at = CGPoint.zero; override var locationInWindow: NSPoint { Self.at } }
private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
/// 화면을 그리는 줄이 멈춘 시간을 잰다. 다른 줄에서 쉬지 않고 말을 걸어, 늦게 답한 만큼을 모은다.
final class Hitch: @unchecked Sendable {
  private let lock = NSLock(), from = CACurrentMediaTime(); private var gaps: [(at: Double, ms: Double)] = [], on = true
  init() {
    Thread.detachNewThread { [self] in
      while lock.withLock({ on }) { let t = CACurrentMediaTime(), s = DispatchSemaphore(value: 0); DispatchQueue.main.async { s.signal() }; s.wait(); let ms = (CACurrentMediaTime() - t) * 1000; if ms > 12 { lock.withLock { gaps.append((t - from, ms)) } }; usleep(1500) }
    }
  }
  /// 앱이 지금까지 쓴 CPU 시간(초)
  static func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
  func stop() -> String { lock.withLock { on = false; return "멈춤 모두 \(Int(gaps.reduce(0) { $0 + $1.ms }))ms, 가장 길게 \(Int(gaps.map(\.ms).max() ?? 0))ms [" + gaps.filter { $0.ms > 16 }.map { "\(String(format: "%.2f", $0.at))초 \(Int($0.ms))" }.joined(separator: ", ") + "]" } }
}
#endif
