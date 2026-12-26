import AppKit
import TileCore

/// Moves windows over time, any number at once. A frame is a round trip to the window's app, so
/// each app is written to on a queue of its own and is sent the next frame only once it has taken the
/// last: a slow one drops frames, and holds up neither the others nor Rejig.
final class Motion {
  private struct Move {
    var glide: Glide
    var at: CGRect  // the last frame the window took
    let turn: Int
    let done: (CGRect?) -> Void
  }

  /// One app's queue. All but `busy` is touched only on the queue.
  private final class Writer {
    let queue = DispatchQueue(label: "rejig.motion", qos: .userInteractive)
    var busy = false  // a frame is on its way: main thread only
    var enhanced = false  // the app had AXEnhancedUserInterface on, and gets it back at the end
  }

  private var moves: [Win: Move] = [:]
  private var writers: [pid_t: Writer] = [:]
  private var turn = 0
  private var timer: Timer?
  /// Some windows have just moved a step.
  var onStep: () -> Void = {}

  var moving: Bool { !moves.isEmpty }
  /// Where a window is bound, while it is on its way.
  func target(_ w: Win) -> CGRect? { moves[w]?.glide.to }
  /// Where it has got to.
  func at(_ w: Win) -> CGRect? { moves[w]?.at }

  /// Sets a window going. One already on its way turns from where it is. `done` hears the frame it
  /// ended with, on the main thread; not if something else moves the window first.
  func go(_ w: Win, from: CGRect, to: CGRect, length: Double, delay: Double = 0, done: @escaping (CGRect?) -> Void) {
    turn += 1
    let from = moves[w]?.at ?? from
    let glide = Glide(from: from, to: to, start: CACurrentMediaTime() + delay, length: length)
    if !moves.keys.contains(where: { $0.pid == w.pid }) { quieten(w.pid, true) }
    moves[w] = Move(glide: glide, at: from, turn: turn, done: done)
    guard timer == nil else { return }
    // a timer, not the display's own link, which stops with the display and would leave windows half way
    let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [unowned self] _ in self.tick() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  /// Leaves a window where it has got to.
  func stop(_ w: Win) {
    guard moves.removeValue(forKey: w) != nil else { return }
    rest(w.pid)
  }

  /// Puts a window somewhere at once, after any frame still on its way to it.
  func place(_ w: Win, _ r: CGRect, from now: CGRect? = nil) {
    stop(w)
    // our own app answers on the main thread, this one: waiting for its queue would be waiting for ourselves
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
          // the last one is made to stick, and looked at: the window may have a mind of its own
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

  /// Called when a window of this app has come to rest: the app gets its own ways back with the last.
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

  /// With AXEnhancedUserInterface on (Shortcat, VoiceOver) an app animates each frame we send, slowly:
  /// off for as long as its windows are moving.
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
