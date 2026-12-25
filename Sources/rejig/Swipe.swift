import CoreGraphics
import Foundation

/// Goes from desktop to desktop as a trackpad swipe of our own: so fast that nothing is left to animate, or quick
/// enough for a short slide.
/// The Dock takes it for one from the trackpad and does the switching itself, so what follows is as after any other.
///
/// HACK: undocumented. There is no public call to switch desktops, and the fields of a swipe's event have no
/// public names. The method, and from macOS 27 the payload it must carry, are InstantSpaceSwitcher's
/// (https://github.com/jurplel/InstantSpaceSwitcher, MIT, see THIRD-PARTY.md). Where macOS does not take it,
/// `Spaces` presses the desktop's shortcut instead.
enum Swipe {
  private static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4
  private static let fling = 9999.0

  private static var rest: (() -> Void)?  // the end of a short slide still going

  /// That many Spaces to the right, or to the left when negative, on the display the pointer is on. Never ask for
  /// more than there are: macOS 27 is left on a black screen. False when the events could not be made.
  /// With a `length` the last of them slides in, over that many seconds.
  static func go(_ steps: Int, over length: Double) -> Bool {
    rest?()  // two swipes at once would be read as one
    let right = steps > 0
    let events = [began, changed, ended].compactMap { events($0, right, least) }
    guard steps != 0, events.count == 3 else { return false }
    for _ in 0..<(abs(steps) - (length > 0 ? 1 : 0)) { events.joined().forEach { $0.post(tap: .cgSessionEventTap) } }
    if length > 0 { slide(right, length) }
    return true
  }

  /// The fingers' way across, drawn by us, then let go at full speed.
  private static func slide(_ right: Bool, _ length: Double) {
    func post(_ phase: Int64, _ far: Double) { events(phase, right, far)?.forEach { $0.post(tap: .cgSessionEventTap) } }
    let start = ProcessInfo.processInfo.systemUptime
    post(began, least)
    let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
      let p = (ProcessInfo.processInfo.systemUptime - start) / length
      if p < 1 { post(changed, max(least, 1 - (1 - p) * (1 - p))) } else { rest?() }
    }
    rest = {
      rest = nil
      timer.invalidate()
      post(ended, 1)
    }
    RunLoop.main.add(timer, forMode: .common)
  }

  private static let least = 0.000016  // the smallest part of the way that can be written in 16.16

  private static func events(_ phase: Int64, _ right: Bool, _ far: Double) -> [CGEvent]? {
    ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
      ? now(phase: phase, right: right, far: far) : before27(phase: phase, right: right, far: far)
  }

  private static func event(_ whole: [UInt32: Int64], _ real: [UInt32: Double]) -> CGEvent? {
    let e = CGEvent(source: nil)
    for (field, v) in whole { e?.setIntegerValueField(CGEventField(rawValue: field)!, value: v) }
    for (field, v) in real { e?.setDoubleValueField(CGEventField(rawValue: field)!, value: v) }
    return e
  }

  // 55 the event's type (30 a Dock swipe, 29 a gesture), 110 its kind (23 a Dock swipe), 123 the way (1 across),
  // 124 how far, 125 where, 129 and 130 how fast, 132 and 134 the phase
  private static func before27(phase: Int64, right: Bool, far: Double) -> [CGEvent]? {
    let sign: Double = right ? 1 : -1
    return event([55: 30, 110: 23, 123: 1, 132: phase], [124: sign * far, 129: sign * fling, 130: sign * fling]).map { [$0] }
  }

  private static func now(phase: Int64, right: Bool, far: Double) -> [CGEvent]? {
    // right is negative here, and read by way of the natural scrolling switch
    let sign: Double = right == natural ? -1 : 1
    var real: [UInt32: Double] = [124: sign * far, 125: 0.1, 138: 3, 169: Double(mach_absolute_time())]
    if phase == ended { real[129] = sign * fling }
    // the Dock looks at the swipe only when a gesture comes with it
    guard let e = event([55: 30, 110: 23, 123: 1, 132: phase, 134: phase], real), let gesture = event([55: 29], [:]),
      let data = e.data as Data?, let whole = carrying(payload(phase: phase, sign: sign, far: far, at: e.timestamp), data),
      let swipe = CGEvent(withDataAllocator: nil, data: whole as CFData)
    else { return nil }
    return [swipe, gesture]
  }

  private static var natural: Bool {
    CFPreferencesCopyValue(
      "com.apple.swipescrolldirection" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Bool ?? true
  }

  /// The event as written down, with what the trackpad's driver would have said added at its end, as field 4205.
  /// Nil when it is not written the way this was worked out for.
  static func carrying(_ payload: Data, _ event: Data) -> Data? {
    guard event.starts(with: [0, 0, 0, 2]) else { return nil }
    let n = payload.count
    return event + [UInt8(n >> 8), UInt8(n & 0xFF), UInt8(4205 >> 8), UInt8(4205 & 0xFF)] + payload
  }

  /// A header, the swipe, and with the last phase its speed: IOHID's own records, little-endian and unpadded,
  /// with fractions in 16.16.
  static func payload(phase: Int64, sign: Double, far: Double = 0, at time: UInt64) -> Data {
    var out = Data()
    func put<T: FixedWidthInteger>(_ values: T...) {
      for v in values { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
    }
    let last = phase == ended
    put(time == 0 ? mach_absolute_time() : time, 0 as UInt64)  // when, and from what device
    put(0 as UInt32, 0, last ? 2 : 1)  // options, attributes, records
    put(40 as UInt32, 23, UInt32(phase) << 24, 0)  // size, kind, phase, depth
    put(6553 as Int32, 0, 0, 0)  // at 0.1, 0, 0, and no mask
    put(1 as UInt16, 3)  // across; the Dock's kind of gesture
    put(Int32(sign * max(1, far * 65536)))  // how far, and never nothing
    if last {
      put(28 as UInt32, 9, 0, 1)
      put(Int32(sign * fling * 65536), 0, 0)
    }
    return out
  }
}
