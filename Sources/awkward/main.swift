import AppKit

// A test window that misbehaves the way some real apps do, for `make awkward`.
// It is a separate app because Rejig treats its own windows differently.
//
//   awkward --frame x,y,w,h [--title t] [--min w,h] [--fixed] [--late s] [--grow]
//
//   --min    minimum size
//   --fixed  not resizable
//   --late   applies moves after s seconds
//   --grow   resizes itself after opening
//   SIGUSR1  hides the window without notifying Accessibility
//   SIGUSR2  hangs for three seconds
//
// Frames use a top-left origin. Prints the window number.

let args = CommandLine.arguments
func value(_ flag: String) -> String? {
  args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
}
func numbers(_ flag: String) -> [Double] { (value(flag) ?? "").split(separator: ",").compactMap { Double($0) } }

let top = NSScreen.screens[0].frame.maxY
/// Converts between top-left and bottom-left origins.
func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }

/// Reverts every move and applies it after a delay.
final class Late: NSObject, NSWindowDelegate {
  let delay: Double
  var settled = CGRect.zero  // top-left origin
  var target: CGRect?
  var ours = false
  var round = 0
  init(_ delay: Double) { self.delay = delay }

  func changed(_ w: NSWindow) {
    let now = flip(w.frame)
    guard !ours, now != settled else { return }
    // Position and size arrive separately, so collect them into one target.
    var to = target ?? settled
    if now.origin != settled.origin { to.origin = now.origin }
    if now.size != settled.size { to.size = now.size }
    target = to
    set(w, settled)
    round += 1
    let mine = round
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
      guard mine == self.round, let to = self.target else { return }
      self.target = nil
      self.settled = to
      self.set(w, to)
    }
  }

  func set(_ w: NSWindow, _ r: CGRect) {
    ours = true
    w.setFrame(flip(r), display: true)
    ours = false
  }

  func windowDidMove(_ n: Notification) { changed(n.object as! NSWindow) }
  func windowDidResize(_ n: Notification) { changed(n.object as! NSWindow) }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)  // menu bar apps aren't tiled by default
app.finishLaunching()

let f = numbers("--frame")
let frame = f.count == 4 ? CGRect(x: f[0], y: f[1], width: f[2], height: f[3]) : CGRect(x: 100, y: 100, width: 500, height: 400)
var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
if !args.contains("--fixed") { style.insert(.resizable) }
let window = NSWindow(contentRect: flip(frame), styleMask: style, backing: .buffered, defer: false)
window.title = value("--title") ?? "Awkward"
window.isReleasedWhenClosed = false
let label = NSTextField(labelWithString: args.dropFirst().joined(separator: " "))
label.alignment = .center
window.contentView = label
let m = numbers("--min")
if m.count == 2 { window.minSize = NSSize(width: m[0], height: m[1]) }
window.setFrame(flip(frame), display: true)

let late = value("--late").flatMap(Double.init).map(Late.init)
late?.settled = frame
window.delegate = late
window.orderFrontRegardless()  // don't take focus

if args.contains("--grow") {
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
    var r = window.frame
    r.size.width += 150
    window.setFrame(r, display: true)
  }
}

var sources: [DispatchSourceSignal] = []
for (sig, act) in [(SIGUSR1, { window.orderOut(nil) }), (SIGUSR2, { Thread.sleep(forTimeInterval: 3) })] {
  signal(sig, SIG_IGN)
  let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
  s.setEventHandler(handler: act)
  s.resume()
  sources.append(s)
}

print(window.windowNumber)
fflush(stdout)
app.run()
