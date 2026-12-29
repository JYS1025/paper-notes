import PaperKit
import SwiftUI

/// 창 위에 띄우는 시트와 알림
struct Sheets: ViewModifier {
  @Environment(AppModel.self) private var model

  private var mine: SheetKind? { model.sheet }
  private var form: Binding<SheetKind?> { Binding(get: { switch mine { case .info, .folder, .link: mine; default: nil } }, set: { if $0 == nil { model.sheet = nil } }) }
  private var picking: Binding<Bool> { Binding(get: { switch mine { case .add, .translation: true; default: false } }, set: { if !$0 { model.sheet = nil } }) }
  private var noticed: Binding<Bool> { Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } }) }
  private var asking: Binding<Bool> { Binding(get: { !model.twins.isEmpty && model.notice == nil }, set: { _ in }) }

  func body(content: Content) -> some View {
    content
      .sheet(item: form) { s in switch s { case .info(let id): InfoSheet(paper: id); case .folder(let f): FolderSheet(folder: f); case .link(let l, let p): LinkSheet(old: l, paper: p); default: EmptyView() } }
      .fileImporter(isPresented: picking, allowedContentTypes: [.pdf, .json], allowsMultipleSelection: true) { [sheet = mine] r in if case .success(let urls) = r { take(urls, sheet) } }
      .alert(model.notice ?? "", isPresented: noticed) { Button("확인") {} }
      .alert("같은 논문으로 보입니다", isPresented: asking, presenting: model.twins.first) { t in
        Button("한 논문으로 묶기") { model.twins.removeFirst(); model.bundle(t.paper, t.other.id, undo: model.libraryUndo) }.keyboardShortcut(.defaultAction)
        Button("따로 두기", role: .cancel) { model.twins.removeFirst() }
      } message: { t in Text(verbatim: "방금 넣은 PDF가 라이브러리에 있는 ‘\(t.other.title)’의 \(t.other.langs.contains(.en) ? "번역본" : "원문")으로 보입니다. 묶으면 한 편으로 보이고 표시와 메모가 한 노트에 모입니다.") }
  }
  private func take(_ urls: [URL], _ sheet: SheetKind?) {
    func kind(_ e: String) -> [URL] { urls.filter { $0.pathExtension.lowercased() == e } }
    if case .translation(let p) = sheet { model.add(Array(kind("pdf").prefix(1) + kind("json").prefix(1)), to: p) } else if case .add(let f) = sheet { model.add(urls, folder: f) }
  }
}

struct InfoSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let paper: String
  @State private var title = ""
  @State private var authors = ""
  @State private var year = ""

  var body: some View {
    Form { TextField("제목", text: $title, axis: .vertical).lineLimit(1...3); TextField("저자", text: $authors); TextField("연도", text: $year) }
      .formStyle(.grouped).frame(width: 460).fixedSize(horizontal: false, vertical: true)
      .onAppear { if let p = model.paper(paper) { (title, authors, year) = (p.title, p.authors, p.year) } }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("취소", role: .cancel) { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("저장") { model.attempt { try model.store.patch(.paper, paper, ["title": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)), "authors": .string(authors.trimmingCharacters(in: .whitespaces)), "year": .string(year.trimmingCharacters(in: .whitespaces))]) }; dismiss() }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
      }
  }
}

struct FolderSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let folder: Folder?
  @State private var name = ""
  @State private var parent = ""

  var body: some View {
    Form {
      TextField("이름", text: $name)
      Picker("상위 폴더", selection: $parent) { Text("없음").tag(""); ForEach(model.library.children(of: nil).filter { $0.id != folder?.id }) { Text($0.name).tag($0.id) } }
        .disabled(folder.map { !model.library.children(of: $0.id).isEmpty } ?? false)
    }
    .formStyle(.grouped).frame(width: 380).fixedSize(horizontal: false, vertical: true)
    .onAppear { name = folder?.name ?? ""; parent = folder?.parentId ?? "" }
    .toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("취소", role: .cancel) { dismiss() } }
      ToolbarItem(placement: .confirmationAction) { Button(folder == nil ? "만들기" : "저장") { save(); dismiss() }.disabled(clean.isEmpty) }
    }
  }
  private var clean: String { name.trimmingCharacters(in: .whitespaces) }
  private func save() {
    model.attempt {
      if let folder { try model.store.patch(.folder, folder.id, ["name": .string(clean), "parentId": parent.isEmpty ? .null : .string(parent)]) } else { try model.store.addFolder(name: clean, parent: parent.isEmpty ? nil : parent) }
    }
  }
}
