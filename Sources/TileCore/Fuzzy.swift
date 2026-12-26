import Foundation

/// Preprocessed text for fuzzy matching: case and accents folded, word starts marked.
public struct Searchable {
  let letters: [Character]
  let starts: [Bool]  // word starts, including camelCase

  public init(_ text: String) {
    let raw = Array(text)
    letters = raw.map(Searchable.fold)
    starts = raw.indices.map { i in
      guard raw[i].isLetter || raw[i].isNumber else { return false }
      guard i > 0 else { return true }
      let before = raw[i - 1]
      return !(before.isLetter || before.isNumber) || raw[i].isUppercase && before.isLowercase
    }
  }

  static func fold(_ c: Character) -> Character {
    if c.isASCII { return c.isUppercase ? Character(c.lowercased()) : c }
    return String(c).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).first ?? c
  }
}

/// A fuzzy query. All words must match, in any order. The letters of a word must appear in order but not next
/// to each other, so "gh pr" finds "GitHub Pull Request".
public struct FuzzyQuery {
  private let words: [[Character]]
  public var isEmpty: Bool { words.isEmpty }

  public init(_ query: String) {
    words = query.split(whereSeparator: \.isWhitespace).map { $0.map(Searchable.fold) }
  }

  /// Higher is better, nil if there is no match. Favours word starts and consecutive letters.
  public func score(_ text: Searchable) -> Int? {
    var total = 0
    for word in words {
      guard let s = FuzzyQuery.best(word, in: text) else { return nil }
      total += s
    }
    return total
  }

  /// Matching items, best first. The sort is stable.
  public func rank<T>(_ items: [T], by text: (T) -> Searchable) -> [T] {
    if isEmpty { return items }
    return items.enumerated().compactMap { i, item in score(text(item)).map { (score: $0, i: i, item: item) } }
      .sorted { $0.score != $1.score ? $0.score > $1.score : $0.i < $1.i }
      .map(\.item)
  }

  private static let hit = 16, start = 12, run = 12, far = -10_000

  /// Dynamic programming with one row per letter. `ends[j]` is the best score with the last letter placed at
  /// `j`.
  private static func best(_ word: [Character], in text: Searchable) -> Int? {
    let n = text.letters.count
    guard word.count <= n else { return nil }
    var ends = [Int](repeating: far, count: n)
    for (i, letter) in word.enumerated() {
      var row = [Int](repeating: far, count: n)
      var open = far  // best earlier placement, minus 1 per skipped letter
      var found = false
      for j in i..<n {
        if j >= 2 { open = max(open, ends[j - 2]) - 1 }
        guard text.letters[j] == letter else { continue }
        let bonus = hit + (text.starts[j] ? start : 0)
        // Slightly favour matches near the start.
        let from = i == 0 ? -min(j, 6) : max(j > 0 ? ends[j - 1] + run : far, open)
        guard from > far / 2 else { continue }
        row[j] = from + bonus
        found = true
      }
      guard found else { return nil }
      ends = row
    }
    return ends.max()
  }
}
