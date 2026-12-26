import AppKit
import TileCore

/// Holding windows for scripts and agents, and the agent screen.
extension Manager {
  private static let noAgentScreen = "macOS would not make the agent screen"

  func hold(_ call: Call) -> Outcome {
    guard let id = call.id else { return .failed("no window to hold") }
    let onAgentScreen = call.flags["--agent-screen"] != nil
    // Already tiled on the agent screen, so leave it there.
    if onAgentScreen, agentTiling, let f = wins[id]?.frame, agentScreen.screen?.axFrame.contains(f.centre) == true { return .done() }
    let owner = call.flags["--owner-pid"].map { pid_t($0) ?? 0 }
    if let owner, owner <= 0 || kill(owner, 0) != 0 {
      return .failed("no process \(call.flags["--owner-pid"] ?? "") to hold it for")
    }
    if let w = wins[id] { motion.stop(w) }
    rexWaits.removeValue(forKey: id)?.terminate()
    lastHoldToken += 1
    holdTokens[id] = lastHoldToken
    let session = call.flags["--rex-session"]
    heldBy[id] = call.flags["--by"] ?? session.map { "Rex session \($0)" } ?? processName(call.caller) ?? "a script"
    releaseWhenDone(id, token: lastHoldToken, owner: owner, session: session)
    holdsChanged()

    if onAgentScreen { return park(id, call) }
    if let n = call.flags["--workspace"].flatMap({ Int($0) }) {
      let back = bookmark()
      carry(id, to: n) { error in back { call.finish(error ?? $0) } }
      return .later
    }
    return .done()
  }

  private func processName(_ pid: pid_t) -> String? {
    var name = [CChar](repeating: 0, count: 256)
    return pid > 0 && proc_name(pid, &name, 256) > 0 ? String(cString: name) : nil
  }

  /// Ends the hold when the owning process or Rex session ends.
  private func releaseWhenDone(_ id: Int, token: Int, owner: pid_t?, session: String?) {
    let release = { [unowned self] in
      guard self.holdTokens[id] == token else { return }
      self.endHold(id)
      self.holdsChanged()
    }
    if let owner {
      let exit = DispatchSource.makeProcessSource(identifier: owner, eventMask: .exit, queue: .main)
      exit.setEventHandler {
        exit.cancel()
        release()
      }
      exit.resume()
    }
    if let session {
      let wait = Process()
      wait.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
      wait.arguments = ["-lc", "rex wait '\(session.replacingOccurrences(of: "'", with: "'\\''"))'"]
      wait.terminationHandler = { p in if p.terminationStatus == 0 { DispatchQueue.main.async(execute: release) } }
      if (try? wait.run()) != nil { rexWaits[id] = wait }  // terminate() crashes on a process that never launched
    }
  }

  private func holdsChanged() {
    needsFullRefresh = true
    schedule()
    onChange()
    onEvent("held-changed", ["held": heldBy.count])
  }

  /// Moves a held window to the agent screen, making the screen if needed.
  private func park(_ id: Int, _ call: Call) -> Outcome {
    guard agentScreen.create() else { return .failed(Manager.noAgentScreen) }
    guard let w = wins[id], let f = w.frame ?? cache[w.pid]?.first(where: { $0.id == id })?.frame else {
      return .failed("the window's app is not answering; try again")
    }
    func attempt(_ left: Int) {
      guard let area = agentScreen.screen?.axFrame else {
        // NSScreen.screens lags behind the new display.
        if left > 0 { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { attempt(left - 1) } }
        return call.reply(false, "the agent screen did not appear")
      }
      if parked[id] == nil { parked[id] = f }
      let size = CGSize(width: min(f.width, area.width - 80), height: min(f.height, area.height - 80))
      let step = CGFloat(parked.count - 1) * 30
      lastLayout = Date()
      motion.place(w, CGRect(origin: CGPoint(x: area.minX + 40 + step, y: area.minY + 40 + step), size: size))
      schedule()
      onChange()
      call.reply(true, "")
    }
    attempt(10)
    return .later
  }

  func release(_ call: Call) -> Outcome {
    if call.named, let id = call.id { endHold(id) } else { heldBy.keys.forEach(endHold) }
    holdsChanged()
    return .done()
  }

  /// Ends a hold and brings the window back from the agent screen.
  func endHold(_ id: Int) {
    heldBy[id] = nil
    if let was = parked.removeValue(forKey: id), let w = wins[id] { motion.place(w, was) }
  }

  func setAgentScreen(_ call: Call) -> Outcome {
    if call.last == "off" {
      parked.keys.forEach(endHold)
      agentTiling = false
      agentScreen.remove()
      onChange()
      return .done()
    }
    let existed = agentScreen.exists
    guard agentScreen.create() else { return .failed(Manager.noAgentScreen) }
    switch call.last {
    case "tile":
      agentTiling = true
      needsFullRefresh = true
      schedule()
      onChange()
      return .done()
    case "show":
      agentScreen.show()
      onChange()
      return .done()
    default:
      onChange()
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        guard let screen = self.agentScreen.screen else { return call.reply(false, "the agent screen did not appear") }
        let f = screen.axFrame
        call.reply(
          true,
          self.json([
            "display": AgentScreen.name, "x": f.minX, "y": f.minY, "w": f.width, "h": f.height, "new": !existed,
            "workspace": self.spaces.shown[screen].map { $0 as Any } ?? NSNull(),
          ]))
      }
      return .later
    }
  }
}
