import CoreGraphics
import Foundation

/// Switches desktops with a synthetic trackpad swipe, fast enough to skip the animation or shorten it. The
/// Dock handles it like a real one.
///
/// The event fields are undocumented. The method, including the payload needed since macOS 27, comes from
/// https://github.com/jurplel/InstantSpaceSwitcher (MIT, see THIRD-PARTY.md). `Spaces` falls back to the
/// shortcuts if it doesn't work.
enum Swipe {
  private static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4
  private static let fling = 9999.0

  private static var rest: (() -> Void)?  // finishes the short slide in progress

  /// Swipes right by `steps` Spaces, or left if negative, on the display under the pointer. With a `length`
  /// the last step takes that many seconds. Returns false if the events couldn't be created.
  ///
  /// Asking for more steps than there are Spaces leaves macOS 27 on a black screen.
  static func go(_ steps: Int, over length: Double) -> Bool {
    rest?()  // overlapping swipes would be read as one
    let right = steps > 0
    let one = [began, changed, ended].compactMap { events($0, right, least) }
    guard steps != 0, one.count == 3 else { return false }
    for _ in 0..<(abs(steps) - (length > 0 ? 1 : 0)) { one.joined().forEach { $0.post(tap: .cgSessionEventTap) } }
    if length > 0 { slide(right, length) }
    return true
  }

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

  private static let least = 0.000016  // smallest nonzero 16.16 value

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

  // Fields: 55 event type (30 Dock swipe, 29 gesture), 110 gesture kind (23 Dock swipe), 123 axis (1
  // horizontal), 124 progress, 125 position, 129 and 130 velocity, 132 and 134 phase.
  private static func before27(phase: Int64, right: Bool, far: Double) -> [CGEvent]? {
    let sign: Double = right ? 1 : -1
    return event([55: 30, 110: 23, 123: 1, 132: phase], [124: sign * far, 129: sign * fling, 130: sign * fling]).map { [$0] }
  }

  private static func now(phase: Int64, right: Bool, far: Double) -> [CGEvent]? {
    // The direction is inverted here and depends on natural scrolling.
    let sign: Double = right == natural ? -1 : 1
    var real: [UInt32: Double] = [124: sign * far, 125: 0.1, 138: 3, 169: Double(mach_absolute_time())]
    if phase == ended { real[129] = sign * fling }
    // The Dock ignores the swipe without an accompanying gesture event.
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

  /// Appends the HID payload to a serialized event, as field 4205. Returns nil if the event isn't in the
  /// expected format.
  static func carrying(_ payload: Data, _ event: Data) -> Data? {
    guard event.starts(with: [0, 0, 0, 2]) else { return nil }
    let n = payload.count
    return event + [UInt8(n >> 8), UInt8(n & 0xFF), UInt8(4205 >> 8), UInt8(4205 & 0xFF)] + payload
  }

  /// IOHID records: header, swipe, and velocity in the last phase. Little-endian and unpadded, with 16.16
  /// fractions.
  static func payload(phase: Int64, sign: Double, far: Double = 0, at time: UInt64) -> Data {
    var out = Data()
    func put<T: FixedWidthInteger>(_ values: T...) {
      for v in values { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
    }
    let last = phase == ended
    put(time == 0 ? mach_absolute_time() : time, 0 as UInt64)  // timestamp, sender
    put(0 as UInt32, 0, last ? 2 : 1)  // options, attributes, record count
    put(40 as UInt32, 23, UInt32(phase) << 24, 0)  // size, type, phase, depth
    put(6553 as Int32, 0, 0, 0)  // position x, y, z and mask
    put(1 as UInt16, 3)  // horizontal, Dock swipe
    put(Int32(sign * max(1, far * 65536)))  // progress, never zero
    if last {
      put(28 as UInt32, 9, 0, 1)
      put(Int32(sign * fling * 65536), 0, 0)
    }
    return out
  }
}
