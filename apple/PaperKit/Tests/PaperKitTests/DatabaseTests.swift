import Foundation
import GRDB
import Testing
@testable import PaperKit

/// 자료 파일을 여는 방식과, 저장이 화면을 붙잡지 않는지
@Suite struct DatabaseTests {
  private func folder() throws -> URL { let u = FileManager.default.temporaryDirectory.appending(path: "store-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }

  /// 예전 판은 읽기와 쓰기가 한 줄로 서는 방식으로 파일을 만들었다. 그 파일을 열어도 자료가 그대로여야 한다.
  @Test func opensAFileMadeByTheOldVersion() throws {
    let at = try folder(); defer { try? FileManager.default.removeItem(at: at) }
    let id = try { let s = try Store(folder: at); let id = try s.addFolder(name: "옛 폴더", parent: nil); try s.db.close(); return id }()
    let path = at.appending(path: "library.sqlite").path
    // 예전 방식으로 되돌려 놓는다
    let old = try DatabaseQueue(path: path), mode = try old.writeWithoutTransaction { try String.fetchOne($0, sql: "pragma journal_mode = delete") }; try old.close(); #expect(mode == "delete")
    let s = try Store(folder: at), kept = try s.library().folders.map(\.id); #expect(kept == [id])
    _ = try s.addFolder(name: "새 폴더", parent: nil); try s.db.close()
    // 예전 판으로 다시 열어도 읽힌다
    let q = try DatabaseQueue(path: path), n = try q.read { try Int.fetchOne($0, sql: "select count(*) from record where kind = 'folder'") }; #expect(n == 2)
  }

  /// 바뀐 값을 다시 읽는 일이 오래 걸려도 저장은 바로 끝나야 한다. 저장은 화면을 그리는 줄에서 부른다.
  @Test func savingDoesNotWaitForWatchers() async throws {
    let at = try folder(); defer { try? FileManager.default.removeItem(at: at) }; let s = try Store(folder: at)
    let slow = ValueObservation.tracking(regions: Store.watched) { db -> Int in let n = try Int.fetchOne(db, sql: "select count(*) from record") ?? 0; if n > 0 { Thread.sleep(forTimeInterval: 0.6) }; return n }
    var seen = slow.values(in: s.db).makeAsyncIterator(); let first = try await seen.next(); #expect(first == 0)
    let t = ContinuousClock.now; _ = try s.addFolder(name: "폴더", parent: nil); let took = ContinuousClock.now - t
    let next = try await seen.next(); #expect(took < .milliseconds(300)); #expect(next == 1)
  }
}
