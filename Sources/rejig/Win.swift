import AppKit
import TileCore

/// A window, by its Accessibility element. Every read or write below is a round trip to the
/// window's app, which is what Rejig mostly waits on: hence several attributes to a trip.
struct Win: Hashable {
  let el: AXUIElement
  let pid: pid_t

  static func == (a: Win, b: Win) -> Bool { CFEqual(a.el, b.el) }
  func hash(into h: inout Hasher) { h.combine(CFHash(el)) }

  func get<T>(_ name: String) -> T? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v as? T : nil
  }

  /// Several attributes in one round trip, in the order asked; one the window has not got comes back as
  /// an error value, which casts to nothing. Empty when the app did not answer or the window is gone.
  func read(_ names: [String]) -> [CFTypeRef?] {
    var out: CFArray?
    let error = AXUIElementCopyMultipleAttributeValues(el, names as CFArray, AXCopyMultipleAttributeOptions(), &out)
    if error == .success, let values = out as? [CFTypeRef], values.count == names.count { return values }
    if error == .cannotComplete || error == .invalidUIElement { return [] }
    // an app with an Accessibility of its own making may not know the question: one at a time, then
    return names.map { name in
      var v: CFTypeRef?
      return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }
  }

  // HACK: private API, read-only. _AXUIElementGetWindow is the one direct link from an Accessibility window to the
  // window server's number for it. Looked up by name at run time; without it windows are matched by their frames.
  private static let numberOf: ((AXUIElement) -> CGWindowID?)? = {
    typealias Get = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    guard let get = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }  // RTLD_DEFAULT
    return { el in
      var n: CGWindowID = 0
      return unsafeBitCast(get, to: Get.self)(el, &n) == .success && n != 0 ? n : nil
    }
  }()

  /// The window server's number for it, if macOS will say. Asks nothing of the app.
  var number: CGWindowID? { Win.numberOf?(el) }

  static let frameNames = [kAXPositionAttribute, kAXSizeAttribute]

  /// A frame from the two values `frameNames` asks for.
  static func frame(_ values: ArraySlice<CFTypeRef?>) -> CGRect? {
    guard values.count == 2, let p = values.first ?? nil, let s = values.last ?? nil,
      CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID()
    else { return nil }
    var r = CGRect.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &r.origin), AXValueGetValue(s as! AXValue, .cgSize, &r.size)
    else { return nil }
    return r
  }

  var frame: CGRect? { Win.frame(read(Win.frameNames)[...]) }

  static let enhanced = "AXEnhancedUserInterface"

  /// One frame of a move: written and not looked at, since the next is on its way.
  func step(_ r: CGRect, from now: CGRect) {
    if r.origin != now.origin {
      var origin = r.origin
      AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
    }
    if r.size != now.size {
      var size = r.size
      AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    }
  }

  /// `now` is where the window is, when the caller has just found out: it saves asking.
  func setFrame(_ r: CGRect, from now: CGRect? = nil) {
    var origin = r.origin
    var size = r.size
    let s = AXValueCreate(.cgSize, &size)!
    let p = AXValueCreate(.cgPoint, &origin)!
    // Assistive tools (Shortcat, VoiceOver) switch this on, and apps then animate
    // every resize themselves, slowly. Off while we write.
    let app = Win(el: AXUIElementCreateApplication(pid), pid: pid)
    let enhanced = Win.enhanced
    let wasEnhanced = app.get(enhanced) == true
    if wasEnhanced { AXUIElementSetAttributeValue(app.el, enhanced as CFString, kCFBooleanFalse) }
    // each write is a visible step, so only the ones that change something
    let now = now ?? frame
    if now.map({ abs($0.minX - r.minX) > 1 || abs($0.minY - r.minY) > 1 }) ?? true {
      AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, p)
    }
    if now.map({ !$0.sized(r, 1) }) ?? true {
      AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, s)
      // a window can't outgrow its display, so the size may only have taken once it had moved; and
      // growing can push it back off the edge
      if let got = frame, abs(got.minX - r.minX) > 1 || abs(got.minY - r.minY) > 1 {
        AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, p)
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, s)
      }
    }
    if wasEnhanced { AXUIElementSetAttributeValue(app.el, enhanced as CFString, kCFBooleanTrue) }
  }

  /// The title and frame of each window. One that is gone, or whose app does not answer, is left out.
  static func details(_ windows: [Int: Win]) -> [Int: (title: String, frame: CGRect?)] {
    every(windows) { w in
      let v = w.read([kAXTitleAttribute] + frameNames)
      return v.isEmpty ? nil : (v[0] as? String ?? "", frame(v[1...]))
    }
  }

  /// The frame of each window, the same way.
  static func frames(_ windows: [Int: Win]) -> [Int: CGRect] { every(windows) { $0.frame } }

  /// Asks every window at once: the wait is the slowest, not the sum.
  private static func every<T>(_ windows: [Int: Win], _ ask: (Win) -> T?) -> [Int: T] {
    // our own app answers on the main thread, which may be the one waiting here: asked apart
    let mine = windows.filter { $0.value.pid == getpid() }
    let others = windows.filter { $0.value.pid != getpid() }.map { ($0.key, $0.value) }
    var answers = [T?](repeating: nil, count: others.count)
    answers.withUnsafeMutableBufferPointer { out in
      DispatchQueue.concurrentPerform(iterations: others.count) { out[$0] = ask(others[$0].1) }
    }
    var out = mine.compactMapValues(ask)
    for (w, answer) in zip(others, answers) { out[w.0] = answer }
    return out
  }
}

/// A window as the window server lists it: every app's, on every desktop, without asking any app.
struct ServerWindow {
  let number: CGWindowID
  let pid: pid_t
  let owner: String
  let title: String  // empty unless Rejig has Screen Recording permission, which it never asks for here
  let layer: Int
  let frame: CGRect
  let onScreen: Bool
  let alpha: Double

  init?(_ w: [String: Any]) {
    guard let number = w[kCGWindowNumber as String] as? CGWindowID, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
      let frame = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
    else { return nil }
    (self.number, self.pid, self.frame) = (number, pid, frame)
    owner = w[kCGWindowOwnerName as String] as? String ?? ""
    title = w[kCGWindowName as String] as? String ?? ""
    layer = w[kCGWindowLayer as String] as? Int ?? 0
    onScreen = w[kCGWindowIsOnscreen as String] as? Bool == true
    alpha = w[kCGWindowAlpha as String] as? Double ?? 1
  }

  /// Front to back.
  static func list(_ options: CGWindowListOption = .optionAll, _ window: CGWindowID = kCGNullWindowID) -> [ServerWindow] {
    let found = (CGWindowListCopyWindowInfo(options, window) as? [[String: Any]] ?? []).compactMap(ServerWindow.init)
    guard options == .optionAll else { return found }
    // macOS puts only those on screen in order; in a list of them all they come in any
    let showing = list(.optionOnScreenOnly), there = Set(showing.map(\.number))
    return showing + found.filter { !there.contains($0.number) }
  }

  /// Big enough to be a window someone works in, on the layer those are on.
  var ordinary: Bool { layer == 0 && frame.width > 100 && frame.height > 100 }
}

extension NSScreen {
  /// Frames in Accessibility coordinates: origin at the primary display's top-left.
  func flipped(_ r: CGRect) -> CGRect {
    CGRect(x: r.minX, y: NSScreen.top - r.maxY, width: r.width, height: r.height)
  }
  var axFrame: CGRect { flipped(frame) }
  var axVisibleFrame: CGRect { flipped(visibleFrame) }

  /// The primary display's top edge, which the two coordinate systems are turned about.
  static var top: CGFloat { screens.first?.frame.maxY ?? 0 }
  /// The pointer, in Accessibility coordinates.
  static var pointer: CGPoint { CGPoint(x: NSEvent.mouseLocation.x, y: top - NSEvent.mouseLocation.y) }
  /// The display a window at `r` (in Accessibility coordinates) is on: the one its centre is on.
  static func holding(_ r: CGRect) -> NSScreen? { screens.first { $0.axFrame.contains(r.centre) } }
}
