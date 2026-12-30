import PaperKit
import SwiftUI

extension Sync {
  var summary: String {
    let left = pending > 0 ? "보낼 변경 \(pending)개" : nil
    if phase == .out { return left == nil ? "로그인 안 함" : "로그인 필요, \(left!)" }
    if offline { return ["연결 안 됨", left].compactMap { $0 }.joined(separator: ", ") }
    if !error.isEmpty { return ["동기화 멈춤", left].compactMap { $0 }.joined(separator: ", ") }
    return left ?? (last == nil ? "동기화하는 중" : "동기화됨")
  }
  var symbol: String { offline ? "icloud.slash" : phase == .out || !error.isEmpty ? "exclamationmark.icloud" : pending > 0 ? "arrow.triangle.2.circlepath.icloud" : "checkmark.icloud" }
}

/// 사이드바 아래의 한 줄. 누르면 설정이 열린다.
struct SyncStatus: View {
  @Environment(AppModel.self) private var model
  var body: some View { SettingsLink { HStack(spacing: 8) { Image(systemName: model.sync.symbol).font(.system(size: 13, weight: .medium)).frame(width: 20); Text(model.sync.summary).lineLimit(1); Spacer(minLength: 0) }.font(.row).foregroundStyle(Theme.label2).padding(.horizontal, 8).frame(height: 30) }.buttonStyle(RoundStyle(shape: RoundedRectangle(cornerRadius: 8))).help(model.sync.error.isEmpty ? "동기화 설정 열기" : model.sync.error) }
}

struct SettingsView: View {
  var body: some View {
    TabView {
      Tab("일반", systemImage: "gearshape") { GeneralSettings() }
      Tab("동기화", systemImage: "arrow.triangle.2.circlepath") { SyncSettings() }
      Tab("AI", systemImage: "sparkles") { AISettings() }
    }.frame(width: 520)
  }
}
private struct GeneralSettings: View {
  @Environment(AppModel.self) private var model
  @AppStorage("doneInNote") private var doneInNote = true
  @AppStorage("asksResume") private var asksResume = true
  @AppStorage("scrollTogether") private var together = true
  @AppStorage("showsMirrors") private var mirrors = true
  @State private var used = ""
  var body: some View {
    Form {
      Section("논문을 열 때") {
        Toggle("다 읽은 논문은 핵심 노트부터 보여 주기", isOn: $doneInNote)
        Toggle("다른 기기에서 더 읽었으면 이어 읽을지 묻기", isOn: $asksResume)
      }
      Section("원문과 번역") {
        Toggle("나란히 볼 때 함께 움직이기", isOn: $together)
        Toggle("한쪽에 칠한 문장을 다른 쪽에도 옅게 보여 주기", isOn: $mirrors)
      }
      Section {
        LabeledContent("자료", value: "논문 \(model.library.papers.count)편, 표시 \(model.library.papers.reduce(0) { $0 + $1.marks })개, 연결 \(model.library.links.count)개")
        LabeledContent("PDF") { HStack { Text(used).foregroundStyle(.secondary); Button("Finder에서 보기") { NSWorkspace.shared.open(model.store.folder) } } }
      } header: { Text("이 Mac에 저장된 자료") } footer: { Text("자료는 모두 이 Mac에 있고, 로그인하면 서버와 맞춥니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
    }
    .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    .task(id: model.library.files.count) {
      let folder = model.store.pdfs
      used = await Task.detached { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) } }.value.formatted(.byteCount(style: .file))
    }
  }
}
private struct SyncSettings: View {
  @Environment(AppModel.self) private var model
  @AppStorage("server") private var url = ""
  @AppStorage("publicKey") private var key = ""
  @AppStorage("email") private var email = ""
  @State private var password = ""
  @State private var error = ""
  @State private var waiting = false

  var body: some View {
    Form { if model.sync.phase == .on { signedIn } else { signIn } }
      .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
  }
  private var signIn: some View {
    Section {
      TextField("프로젝트 주소", text: $url, prompt: Text("https://….supabase.co"))
      TextField("공개 키", text: $key, prompt: Text("sb_publishable_…"))
      TextField("이메일", text: $email).textContentType(.username)
      SecureField("비밀번호", text: $password).textContentType(.password).onSubmit(submit)
      if !error.isEmpty { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
      HStack { Spacer(); if waiting { ProgressView().controlSize(.small) }; Button("로그인", action: submit).keyboardShortcut(.defaultAction).disabled(waiting || [url, key, email, password].contains("")) }
    } header: { Text("기기 간 동기화") } footer: { note("웹 앱과 같은 네 값을 넣으면 지금 있는 논문과 메모를 불러옵니다. 비밀번호는 저장하지 않습니다.") }
  }
  @ViewBuilder private var signedIn: some View {
    Section {
      LabeledContent("계정", value: model.sync.email)
      LabeledContent("상태") { Label(model.sync.summary, systemImage: model.sync.symbol) }
      if let d = model.sync.last { LabeledContent("마지막으로 맞춘 때", value: d.formatted(date: .abbreviated, time: .shortened)) }
      if !model.sync.error.isEmpty { Label(model.sync.error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
      HStack { Spacer(); Button("로그아웃") { Task { await model.sync.signOut() } }; Button("지금 맞추기") { Task { await model.sync.round(force: true) } }.disabled(model.sync.busy) }
    } header: { Text("기기 간 동기화") } footer: { note("로그아웃해도 이 Mac의 자료는 남습니다.") }
  }
  private func note(_ t: String) -> some View { Text(t).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
  private func submit() {
    guard !waiting else { return }
    waiting = true; error = ""
    Task { error = await model.sync.signIn(url: url, key: key, email: email, password: password) ?? ""; waiting = false; if error.isEmpty { password = "" } }
  }
}
