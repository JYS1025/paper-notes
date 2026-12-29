import Foundation
import PDFKit
import Testing
@testable import PaperKit

@Suite struct PageObjectTests {
  /// 웹 엔진이 준 번호와 견준다: PAPER_PAGES=파일.json swift test (파일은 [{path, numbers}] 목록)
  @Test(.enabled(if: ProcessInfo.processInfo.environment["PAPER_PAGES"] != nil)) func numbersMatchTheWebEngine() throws {
    for f in try JSON(data: Data(contentsOf: URL(fileURLWithPath: ProcessInfo.processInfo.environment["PAPER_PAGES"]!))).array {
      let path = try #require(f["path"].string), want = f["numbers"].array.compactMap(\.int), t = Date(), got = PageObjects.numbers(try Data(contentsOf: URL(fileURLWithPath: path)), count: want.count)
      print("쪽 번호", URL(fileURLWithPath: path).lastPathComponent, want.count, "쪽", Int(Date().timeIntervalSince(t) * 1000), "ms", got == want ? "같음" : "다름 \(String(describing: got?.prefix(4))) \(want.prefix(4))")
      #expect(got == want)
    }
  }
  @Test func pagesAreFoundEvenWithoutATable() throws {
    let plain = "%PDF-1.4\n1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n2 0 obj\n<</Type/Pages/Kids[7 0 R 5 0 R]/Count 3>>\nendobj\n5 0 obj\n<</Kids [ 9 0 R\n3 0 R ] /Note (a \\) b)>>\nendobj\n"
      + [7, 9, 3].map { "\($0) 0 obj\n<</Type/Page/MediaBox[0 0 10 10]/Parent 2 0 R>>\nendobj\n" }.joined()
    #expect(PageObjects.numbers(Data(plain.utf8), count: 3) == [7, 9, 3])
    #expect(PageObjects.numbers(Data(plain.utf8), count: 4) == nil)
    #expect(PageObjects.numbers(Data("%PDF-1.4 (((".utf8), count: 1) == nil)
  }
}
