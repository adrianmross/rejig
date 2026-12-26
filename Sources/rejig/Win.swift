import AppKit
import TileCore

/// A window's Accessibility element. Every read and write is a round trip to its app, so attributes are
/// batched where possible.
struct Win: Hashable {
  let el: AXUIElement
  let pid: pid_t

  static func == (a: Win, b: Win) -> Bool { CFEqual(a.el, b.el) }
  func hash(into h: inout Hasher) { h.combine(CFHash(el)) }

  func get<T>(_ name: String) -> T? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v as? T : nil
  }

  /// Reads several attributes in one round trip, in order. Missing ones come back as error values. Returns an
  /// empty array if the app didn't answer or the window is gone.
  func read(_ names: [String]) -> [CFTypeRef?] {
    var out: CFArray?
    let error = AXUIElementCopyMultipleAttributeValues(el, names as CFArray, AXCopyMultipleAttributeOptions(), &out)
    if error == .success, let values = out as? [CFTypeRef], values.count == names.count { return values }
    if error == .cannotComplete || error == .invalidUIElement { return [] }
    // Some custom Accessibility implementations don't support batched reads.
    return names.map { name in
      var v: CFTypeRef?
      return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }
  }

  // Private API, read-only: the only direct way from an Accessibility element to a CGWindowID.
  private static let numberOf: ((AXUIElement) -> CGWindowID?)? = {
    typealias Get = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    guard let get = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }  // RTLD_DEFAULT
    return { el in
      var n: CGWindowID = 0
      return unsafeBitCast(get, to: Get.self)(el, &n) == .success && n != 0 ? n : nil
    }
  }()

  /// Doesn't involve the window's app.
  var number: CGWindowID? { Win.numberOf?(el) }

  static let frameNames = [kAXPositionAttribute, kAXSizeAttribute]

  /// Decodes the values of `frameNames`.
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

  /// Writes one animation frame without checking the result.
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

  /// Pass `now` if the current frame is already known, to save a round trip.
  func setFrame(_ r: CGRect, from now: CGRect? = nil) {
    var origin = r.origin
    var size = r.size
    let s = AXValueCreate(.cgSize, &size)!
    let p = AXValueCreate(.cgPoint, &origin)!
    // Shortcat and VoiceOver set this, which makes apps animate every resize. Turn it off while writing.
    let app = Win(el: AXUIElementCreateApplication(pid), pid: pid)
    let enhanced = Win.enhanced
    let wasEnhanced = app.get(enhanced) == true
    if wasEnhanced { AXUIElementSetAttributeValue(app.el, enhanced as CFString, kCFBooleanFalse) }
    // Each write is visible, so skip the ones that change nothing.
    let now = now ?? frame
    if now.map({ abs($0.minX - r.minX) > 1 || abs($0.minY - r.minY) > 1 }) ?? true {
      AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, p)
    }
    if now.map({ !$0.sized(r, 1) }) ?? true {
      AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, s)
      // Size is limited by the display the window is on, so it may only apply after the move. Growing can
      // also push the window off its origin.
      if let got = frame, abs(got.minX - r.minX) > 1 || abs(got.minY - r.minY) > 1 {
        AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, p)
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, s)
      }
    }
    if wasEnhanced { AXUIElementSetAttributeValue(app.el, enhanced as CFString, kCFBooleanTrue) }
  }

  /// Titles and frames. Windows that don't answer are left out.
  static func details(_ windows: [Int: Win]) -> [Int: (title: String, frame: CGRect?)] {
    every(windows) { w in
      let v = w.read([kAXTitleAttribute] + frameNames)
      return v.isEmpty ? nil : (v[0] as? String ?? "", frame(v[1...]))
    }
  }

  static func frames(_ windows: [Int: Win]) -> [Int: CGRect] { every(windows) { $0.frame } }

  /// Queries all windows concurrently.
  private static func every<T>(_ windows: [Int: Win], _ ask: (Win) -> T?) -> [Int: T] {
    // Our own app answers on the main thread, which may be this one.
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

/// A window from the window server's list, which covers all apps and desktops without querying them.
struct ServerWindow {
  let number: CGWindowID
  let pid: pid_t
  let owner: String
  let title: String  // empty without Screen Recording permission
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

  /// Ordered front to back.
  static func list(_ options: CGWindowListOption = .optionAll, _ window: CGWindowID = kCGNullWindowID) -> [ServerWindow] {
    let found = (CGWindowListCopyWindowInfo(options, window) as? [[String: Any]] ?? []).compactMap(ServerWindow.init)
    guard options == .optionAll else { return found }
    // macOS only orders the on-screen windows.
    let showing = list(.optionOnScreenOnly), there = Set(showing.map(\.number))
    return showing + found.filter { !there.contains($0.number) }
  }

  /// Excludes small windows and ones on other layers.
  var ordinary: Bool { layer == 0 && frame.width > 100 && frame.height > 100 }
}

extension NSScreen {
  /// To Accessibility coordinates, with the origin at the primary display's top left.
  func flipped(_ r: CGRect) -> CGRect {
    CGRect(x: r.minX, y: NSScreen.top - r.maxY, width: r.width, height: r.height)
  }
  var axFrame: CGRect { flipped(frame) }
  var axVisibleFrame: CGRect { flipped(visibleFrame) }

  static var top: CGFloat { screens.first?.frame.maxY ?? 0 }
  /// In Accessibility coordinates.
  static var pointer: CGPoint { CGPoint(x: NSEvent.mouseLocation.x, y: top - NSEvent.mouseLocation.y) }
  /// The display containing the centre of `r` (in Accessibility coordinates).
  static func holding(_ r: CGRect) -> NSScreen? { screens.first { $0.axFrame.contains(r.centre) } }
}
