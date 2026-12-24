import AppKit
import CoreSpotlight

/// The search panel's list in Spotlight, so that what Rejig can do is found where everything else is.
final class Spotlight {
  private static let domain = "rejig"
  private let search: SearchPanel
  private var there: [String: String]?  // what Spotlight has, command -> title and detail; nil before the first time
  private var due = false

  init(_ search: SearchPanel) { self.search = search }

  /// Brings Spotlight up to date, soon: one event is seldom the last of its kind.
  func refresh() {
    guard !due, CSSearchableIndex.isIndexingAvailable() else { return }
    due = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
      self.due = false
      self.update()
    }
  }

  func clear() { CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [Spotlight.domain]) }

  /// The command a chosen result stands for.
  static func command(_ activity: NSUserActivity) -> String? {
    guard activity.activityType == CSSearchableItemActionType else { return nil }
    return activity.userInfo?[CSSearchableItemActivityIdentifier] as? String
  }

  /// What is new or reads differently, and what is gone.
  static func change(_ old: [String: String], _ new: [String: String]) -> (add: Set<String>, remove: Set<String>) {
    (Set(new.filter { old[$0.key] != $0.value }.keys), Set(old.keys).subtracting(new.keys))
  }

  private func update() {
    let wanted = manager.config.spotlight
    // the windows can't be read then, which is not to say they are gone
    if wanted == "windows", manager.locked { return }
    let items = (wanted == "off" ? [] : wanted == "windows" ? search.items() : search.commands())
      // nothing asks first in Spotlight; and what needs you is over before Spotlight would forget it
      .filter { !$0.isNotice }.filter { $0.command.map { !SearchItem.drastic.contains($0) } ?? false }
    // a window's entry lasts a day: it reads differently each half day, so one still open is put in again
    let half = Int(Date().timeIntervalSince1970 / 43200)
    let now = Dictionary(
      items.map { ($0.command!, "\($0.title)\n\($0.detail)\($0.isCommand ? "" : "\n\(half)")") }, uniquingKeysWith: { a, _ in a })
    let (add, remove) = Spotlight.change(there ?? [:], now)
    let first = there == nil
    guard first || !add.isEmpty || !remove.isEmpty else { return }
    there = now
    let index = CSSearchableIndex.default()
    let fresh = items.filter { add.contains($0.command!) }.map(entry)
    // whatever an earlier run left, an upgrade having ended it without a goodbye
    if first {
      index.deleteSearchableItems(withDomainIdentifiers: [Spotlight.domain]) { _ in index.indexSearchableItems(fresh) }
    } else {
      if !remove.isEmpty { index.deleteSearchableItems(withIdentifiers: Array(remove)) }
      if !fresh.isEmpty { index.indexSearchableItems(fresh) }
    }
  }

  private func entry(_ item: SearchItem) -> CSSearchableItem {
    let about = CSSearchableItemAttributeSet(contentType: .item)
    about.title = item.title
    about.contentDescription = [item.isCommand ? "Rejig command" : item.detail, item.keys.joined()].filter { !$0.isEmpty }
      .joined(separator: " · ")
    about.keywords = ["rejig", "window"] + (item.isCommand ? item.command!.split(separator: " ").map(String.init) : [])
    let entry = CSSearchableItem(uniqueIdentifier: item.command!, domainIdentifier: Spotlight.domain, attributeSet: about)
    entry.expirationDate = item.isCommand ? .distantFuture : Date().addingTimeInterval(86400)
    return entry
  }
}
