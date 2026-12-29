import Foundation

public enum Lang: String, Sendable, CaseIterable { case en, ko }
public enum Status: String, Sendable, CaseIterable, Comparable {
  case todo, reading, done
  public var name: String { switch self { case .todo: "읽을 예정"; case .reading: "읽는 중"; case .done: "정리됨" } }
  public static func < (a: Status, b: Status) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}
/// 어느 기기에서 어디까지 읽었는지
public struct Place: Sendable, Hashable { public var name: String, lang: Lang, page: Int, at: Double }

public struct Paper: Identifiable, Sendable, Hashable {
  public var id: String, title: String, authors: String, year: String, status: Status, folderIds: [String], lang: Lang
  public var createdAt: Double, openedAt: Double, places: [String: Place]
  /// 표에 함께 보여 주려고 채우는 값
  public var marks = 0, keptHere = false, langs: Set<Lang> = [], folderNames = ""
  public var openedDate: Date? { openedAt > 0 ? Date(timeIntervalSince1970: openedAt / 1000) : nil }

  init(id: String, _ f: Fields) {
    self.id = id
    title = f["title"]?.string ?? "제목 없음"; authors = f["authors"]?.string ?? ""; year = f["year"]?.string ?? ""
    status = f["status"]?.string.flatMap(Status.init) ?? .todo
    folderIds = f["folderIds"]?.array.compactMap(\.string) ?? []
    lang = f["lang"]?.string.flatMap(Lang.init) ?? .en
    createdAt = f["createdAt"]?.double ?? 0; openedAt = f["openedAt"]?.double ?? 0
    places = f.filter { $0.key.hasPrefix("place:") }.reduce(into: [:]) { out, e in
      if let page = e.value["page"].int { out[String(e.key.dropFirst(6))] = Place(name: e.value["name"].string ?? "", lang: e.value["lang"].string.flatMap(Lang.init) ?? .en, page: page, at: e.value["at"].double ?? 0) }
    }
  }
}
public struct Folder: Identifiable, Sendable, Hashable {
  public var id: String, name: String, parentId: String?, order: Double
  init(id: String, _ f: Fields) { self.id = id; name = f["name"]?.string ?? ""; parentId = f["parentId"]?.string; order = f["order"]?.double ?? 0 }
}
public struct PaperFile: Identifiable, Sendable, Hashable {
  public var id: String, paperId: String, lang: Lang, name: String, sha256: String, pages: Int
  init(id: String, _ f: Fields) {
    self.id = id; paperId = f["paperId"]?.string ?? ""; lang = f["lang"]?.string.flatMap(Lang.init) ?? .en
    name = f["name"]?.string ?? ""; sha256 = f["sha256"]?.string ?? ""; pages = f["pages"]?.int ?? 0
  }
}
public struct Library: Sendable, Equatable {
  public var papers: [Paper] = [], folders: [Folder] = [], files: [PaperFile] = [], /** 양쪽 논문이 모두 있는 연결만 */ links: [PaperLink] = []
  public init(papers: [Paper] = [], folders: [Folder] = [], files: [PaperFile] = [], links: [PaperLink] = []) { (self.papers, self.folders, self.files, self.links) = (papers, folders, files, links) }
  public func links(of paper: String) -> [PaperLink] { links.filter { $0.touches(paper) } }
  public func children(of id: String?) -> [Folder] { folders.filter { x in x.parentId == id || (id == nil && !folders.contains { $0.id == x.parentId }) }.sorted { $0.order < $1.order } }
  /// 폴더와 그 아래 폴더에 든 논문
  public func papers(in folder: String) -> [Paper] { let ids = Set([folder] + folders.filter { $0.parentId == folder }.map(\.id)); return papers.filter { !ids.isDisjoint(with: $0.folderIds) } }
}
