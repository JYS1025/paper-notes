import Foundation
import GRDB
import PDFKit

/// twin은 새로 넣은 PDF의 원문이나 번역으로 보이는 논문이다
public enum AddResult: Sendable, Equatable { case added(paper: String, twin: Paper?, sure: Bool), duplicate(paper: String) }
public enum AddError: Error { case unreadable, locked, /** 이 논문에 같은 언어의 PDF가 이미 있다 */ present(Lang) }

/// 새로 넣는 PDF에서 읽은 것
struct Reading {
  var title: String, authors: String, lang: Lang, pages: Int, document: Document

  init(_ data: Data, name: String) throws {
    guard let doc = PDFDocument(data: data), doc.pageCount > 0 else { throw AddError.unreadable }
    if doc.isLocked { throw AddError.locked }
    let (read, text, first) = Document.read(doc), info = doc.documentAttributes
    func trimmed(_ k: PDFDocumentAttribute) -> String { (info?[k] as? String ?? "").trimmed }
    document = read; pages = doc.pageCount; lang = Self.language(text); authors = trimmed(.authorAttribute)
    title = Self.recase(Self.title(trimmed(.titleAttribute), read.title, first, name), text)
  }
  private static let made = Rx(#"^(?:untitled|microsoft word|.*\.(?:tex|dvi|docx?|pdf|html?))"#, i: true)
  /// 첫 쪽의 가장 큰 글씨를 먼저 믿는다. 글자가 같으면 대소문자가 제대로 된 파일 정보를 쓴다.
  static func title(_ named: String, _ seen: String, _ first: String, _ file: String) -> String {
    let usable = named.count > 6 && !made.test(named)
    if (7..<300).contains(seen.count) { return usable && norm(named) == norm(seen) ? named : seen }
    if usable { return named }
    if let l = first.split(separator: "\n").map({ String($0).trimmed }).first(where: { $0.count > 8 && !$0.lowercased().hasPrefix("arxiv:") }), l.count < 160 { return l }
    return file.replacing(/(?i)\.pdf$/, with: "")
  }
  static func language(_ t: String) -> Lang {
    let all = t.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
    return Double(all.filter { (0xAC00...0xD7A3).contains($0.value) }.count) / Double(max(1, all.count)) > 0.2 ? .ko : .en
  }
  /// 전부 대문자로 찍힌 제목을 본문에 가장 자주 나온 표기로 바꾼다.
  static func recase(_ title: String, _ text: String) -> String {
    if title.contains(/\p{Ll}/) || !title.contains(/[A-Z]{3}/) { return title }
    var seen: [String: [String: Int]] = [:]
    for m in text.matches(of: /[A-Za-z][A-Za-z0-9]*/) { let w = String(m.output); seen[w.lowercased(), default: [:]][w, default: 0] += 1 }
    let small: Set = ["a", "an", "the", "of", "for", "in", "on", "and", "or", "to", "with", "by", "via", "from", "at", "as", "is", "are", "be"]
    return title.replacing(/[A-Za-z][A-Za-z0-9]*/) { m in
      let low = m.output.lowercased(), usual = seen[low]?.max { $0.value < $1.value }?.key, before = title[..<m.range.lowerBound]
      if let usual, usual.dropFirst().contains(where: \.isUppercase) { return usual }
      return small.contains(low) && !before.isEmpty && !before.contains(/[:.?!]\s*$/) ? low : low.prefix(1).uppercased() + low.dropFirst()
    }
  }
}


extension Store {
  /// PDF를 넣는다. paper를 주면 그 논문의 원문이나 번역으로 더한다.
  public func add(_ data: Data, name: String, folder: String? = nil, to paper: String? = nil) throws -> AddResult {
    let sha = sha256(data), lib = try library()
    if let f = lib.files.first(where: { $0.sha256 == sha }), lib.papers.contains(where: { $0.id == f.paperId }) { return .duplicate(paper: f.paperId) }
    let read = try Reading(data, name: name); if let paper, lib.files.contains(where: { $0.paperId == paper && $0.lang == read.lang }) { throw AddError.present(read.lang) }
    let t = now(), id = paper ?? UUID().uuidString.lowercased(), file = UUID().uuidString.lowercased()
    try data.write(to: pdfs.appending(path: "\(sha).pdf"), options: .atomic)
    try db.write { db in
      if paper == nil {
        try Self.put(db, .paper, id, ["title": .string(read.title), "authors": .string(read.authors), "year": "", "status": "todo", "folderIds": .array(folder.map { [.string($0)] } ?? []), "lang": .string(read.lang.rawValue), "createdAt": .number(t), "updatedAt": .number(t)])
      }
      try Self.put(db, .file, file, ["paperId": .string(id), "lang": .string(read.lang.rawValue), "name": .string(name), "sha256": .string(sha), "pages": .number(Double(read.pages)), "createdAt": .number(t), "updatedAt": .number(t)])
    }
    try save(read.document, for: file)
    let twin = paper == nil ? try self.library().files.first { $0.id == file }.flatMap { try self.twin(of: $0) } : nil
    return .added(paper: id, twin: twin?.paper, sure: twin?.sure ?? false)
  }
}
