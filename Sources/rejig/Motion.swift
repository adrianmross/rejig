import AppKit
import TileCore

/// Animates windows. Each write is a round trip to the window's app, so every app has its own queue and gets
/// a new frame only after finishing the last one. Slow apps drop frames without holding up the others.
final class Motion {
  private struct Move {
    var glide: Glide
    var at: CGRect  // last frame written
    let turn: Int
    let done: (CGRect?) -> Void
  }

  /// Everything except `busy` is only used on the queue.
  private final class Writer {
    let queue = DispatchQueue(label: "rejig.motion", qos: .userInteractive)
    var busy = false  // main thread only
    var enhanced = false  // restore AXEnhancedUserInterface when done
  }

  private var moves: [Win: Move] = [:]
  private var writers: [pid_t: Writer] = [:]
  private var turn = 0
  private var timer: Timer?
  var onStep: () -> Void = {}

  var moving: Bool { !moves.isEmpty }
  func target(_ w: Win) -> CGRect? { moves[w]?.glide.to }
  func at(_ w: Win) -> CGRect? { moves[w]?.at }

  /// Starts a glide, or redirects one from its current position. `done` gets the final frame on the main
  /// thread, and isn't called if the glide is interrupted.
  func go(_ w: Win, from: CGRect, to: CGRect, length: Double, delay: Double = 0, done: @escaping (CGRect?) -> Void) {
    turn += 1
    let from = moves[w]?.at ?? from
    let glide = Glide(from: from, to: to, start: CACurrentMediaTime() + delay, length: length)
    if !moves.keys.contains(where: { $0.pid == w.pid }) { quieten(w.pid, true) }
    moves[w] = Move(glide: glide, at: from, turn: turn, done: done)
    guard timer == nil else { return }
    // A display link would stop when the display sleeps, leaving windows halfway.
    let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [unowned self] _ in self.tick() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stop(_ w: Win) {
    guard moves.removeValue(forKey: w) != nil else { return }
    rest(w.pid)
  }

  /// Moves a window immediately, waiting for any frame still being written.
  func place(_ w: Win, _ r: CGRect, from now: CGRect? = nil) {
    stop(w)
    // Our own app answers on the main thread, so waiting on its queue would deadlock.
    if w.pid != getpid(), let writer = writers[w.pid] { writer.queue.sync { w.setFrame(r) } } else { w.setFrame(r, from: now) }
  }

  private func tick() {
    let now = CACurrentMediaTime()
    for (pid, mine) in Dictionary(grouping: moves, by: { $0.key.pid }) {
      let writer = self.writer(pid)
      guard !writer.busy else { continue }
      let steps = mine.compactMap { w, m -> (w: Win, to: CGRect, from: CGRect, last: Bool, turn: Int)? in
        let r = m.glide.frame(at: now), last = m.glide.over(at: now)
        return last || r != m.at ? (w, r, m.at, last, m.turn) : nil
      }
      guard !steps.isEmpty else { continue }
      let write = { () -> [CGRect?] in
        steps.map { s in
          // Verify the last frame, since the window may not accept it.
          if s.last { s.w.setFrame(s.to) } else { s.w.step(s.to, from: s.from) }
          return s.last ? s.w.frame : s.to
        }
      }
      let wrote = { [unowned self] (got: [CGRect?]) in
        writer.busy = false
        var over: [() -> Void] = []
        for (s, r) in zip(steps, got) where self.moves[s.w]?.turn == s.turn {
          if s.last, let m = self.moves.removeValue(forKey: s.w) { over.append { m.done(r) } } else { self.moves[s.w]?.at = s.to }
        }
        self.rest(pid)
        over.forEach { $0() }
        self.onStep()
      }
      if pid == getpid() {
        wrote(write())
      } else {
        writer.busy = true
        writer.queue.async {
          let got = write()
          DispatchQueue.main.async { wrote(got) }
        }
      }
    }
  }

  private func rest(_ pid: pid_t) {
    if !moves.keys.contains(where: { $0.pid == pid }) { quieten(pid, false) }
    if moves.isEmpty {
      timer?.invalidate()
      timer = nil
    }
  }

  private func writer(_ pid: pid_t) -> Writer {
    if let w = writers[pid] { return w }
    let w = Writer()
    writers[pid] = w
    return w
  }

  func forget(_ pid: pid_t) { writers[pid] = nil }

  /// AXEnhancedUserInterface, set by Shortcat and VoiceOver, makes apps animate every frame. Turn it off
  /// during a glide.
  private func quieten(_ pid: pid_t, _ on: Bool) {
    guard pid != getpid() else { return }
    let writer = self.writer(pid)
    writer.queue.async {
      let app = Win(el: AXUIElementCreateApplication(pid), pid: pid)
      if on, app.get(Win.enhanced) == true {
        writer.enhanced = true
        AXUIElementSetAttributeValue(app.el, Win.enhanced as CFString, kCFBooleanFalse)
      } else if !on, writer.enhanced {
        writer.enhanced = false
        AXUIElementSetAttributeValue(app.el, Win.enhanced as CFString, kCFBooleanTrue)
      }
    }
  }
}
