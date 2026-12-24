import Foundation

/// Text made ready to search: case and accents folded away, and where its words start marked.
/// Made once per item, so each key typed only has to score.
public struct Searchable {
  let letters: [Character]
  let starts: [Bool]  // the first letter of a word: "pull request", "pull-request" and "pullRequest" have two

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

/// A query, ready to score against many texts. Its words may match in any order, and every one must:
/// each as letters in order but not necessarily together, so "gh pr" finds "GitHub Pull Request".
public struct FuzzyQuery {
  private let words: [[Character]]
  public var isEmpty: Bool { words.isEmpty }

  public init(_ query: String) {
    words = query.split(whereSeparator: \.isWhitespace).map { $0.map(Searchable.fold) }
  }

  /// Higher is better; nil when some word is not there. Starts of words and unbroken runs count for most.
  public func score(_ text: Searchable) -> Int? {
    var total = 0
    for word in words {
      guard let s = FuzzyQuery.best(word, in: text) else { return nil }
      total += s
    }
    return total
  }

  /// The items that match, best first; equally good ones keep the order they came in.
  public func rank<T>(_ items: [T], by text: (T) -> Searchable) -> [T] {
    if isEmpty { return items }
    return items.enumerated().compactMap { i, item in score(text(item)).map { (score: $0, i: i, item: item) } }
      .sorted { $0.score != $1.score ? $0.score > $1.score : $0.i < $1.i }
      .map(\.item)
  }

  private static let hit = 16, start = 10, run = 12, far = -10_000

  /// The best way to lay `word` over the text, one row per letter: `ends[j]` is the best score with the
  /// letters so far placed and the last of them at `j`.
  private static func best(_ word: [Character], in text: Searchable) -> Int? {
    let n = text.letters.count
    guard word.count <= n else { return nil }
    var ends = [Int](repeating: far, count: n)
    for (i, letter) in word.enumerated() {
      var row = [Int](repeating: far, count: n)
      var open = far  // the best earlier placement, less a point for every letter skipped since
      var found = false
      for j in i..<n {
        if j >= 2 { open = max(open, ends[j - 2]) - 1 }
        guard text.letters[j] == letter else { continue }
        let bonus = hit + (text.starts[j] ? start : 0)
        // the first letter: a little better the nearer it is to the front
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
