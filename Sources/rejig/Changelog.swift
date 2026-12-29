import Foundation

/// A version's section of CHANGELOG.md: "## 0.6.1 (2026-12-26)", then "###" headings, "-" items and plain text.
struct Release: Identifiable {
  enum Block: Equatable { case heading(String), item(String), text(String) }
  let version: String
  let date: Date?
  var blocks: [Block] = []
  var id: String { version }

  static let all: [Release] = {
    guard let file = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"), let text = try? String(contentsOf: file, encoding: .utf8)
    else { return [] }
    return parse(text)
  }()

  static func parse(_ markdown: String) -> [Release] {
    var found: [Release] = []
    for line in markdown.split(whereSeparator: \.isNewline).map(String.init) {
      if line.hasPrefix("## ") {
        let words = line.dropFirst(3).split(separator: " ")
        let day = words.dropFirst().first?.trimmingCharacters(in: CharacterSet(charactersIn: "()")) ?? ""
        found.append(Release(version: String(words.first ?? ""), date: try? Date(day, strategy: .iso8601.year().month().day())))
      } else if !found.isEmpty {
        let block: Block =
          line.hasPrefix("### ") ? .heading(String(line.dropFirst(4))) : line.hasPrefix("- ") ? .item(String(line.dropFirst(2))) : .text(line)
        found[found.count - 1].blocks.append(block)
      }
    }
    return found
  }
}
