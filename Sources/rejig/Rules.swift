import AppKit

extension Manager {
  func awaitRules(_ id: Int) {
    guard !ruled.contains(id), awaitingRules[id] == nil else { return }
    awaitingRules[id] = Date()
  }

  func skipRules(_ id: Int) {
    awaitingRules[id] = nil
    ruled.insert(id)
  }

  func applyRules() {
    for (id, since) in awaitingRules.sorted(by: { $0.key < $1.key }) {
      guard !config.rules.isEmpty, heldBy[id] == nil, let w = wins[id], let app = NSRunningApplication(processIdentifier: w.pid) else {
        skipRules(id)
        continue
      }
      guard let seen = cache[w.pid]?.first(where: { $0.id == id }) else { continue }
      // Dialogs and palettes belong with their window.
      guard !seen.fullscreen, seen.standard || config.tile.contains(app.bundleIdentifier ?? "") else {
        skipRules(id)
        continue
      }
      let names = Apps.names(app)
      let title = config.rules.contains { $0.title != nil && $0.fits(names) } ? w.get(kAXTitleAttribute) ?? "" : ""
      let untitled = title.isEmpty && config.rules.contains { $0.title != nil && $0.fits(names) }
      learnNumber(id)
      if untitled || numbers[id] == nil, Date().timeIntervalSince(since) < 5 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.schedule() }
        continue
      }
      skipRules(id)
      ruleQueue += config.rules.filter { $0.fits(names, title) }.flatMap(\.run).map { (id, $0) }
    }
    runNextRule()
  }

  /// One at a time, because only one window can be carried to another desktop at once.
  private func runNextRule() {
    guard !ruleRunning, let (id, command) = ruleQueue.first else { return }
    ruleRunning = true
    let next = {
      self.ruleRunning = false
      self.runNextRule()
    }
    // Carrying a window takes the pointer.
    guard !locked, NSEvent.pressedMouseButtons == 0 else {
      return DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: next)
    }
    ruleQueue.removeFirst()
    guard wins[id] != nil, let number = numbers[id] else { return next() }
    run("\(command) --window-id \(number)") { ok, why in
      self.showFailure(ok, why)
      DispatchQueue.main.async(execute: next)
    }
  }
}
