import CoreGraphics

/// The pointer, held for a drag. The real mouse is ignored meanwhile, and the pointer goes back afterwards.
@MainActor
final class Hand {
  private(set) var at: CGPoint
  private let home: CGPoint
  private var pressed = false
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?

  init() {
    home = CGEvent(source: nil)?.location ?? .zero
    at = home
    let mouse: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .scrollWheel]
    tap = CGEvent.tapCreate(
      tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
      eventsOfInterest: mouse.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) },
      callback: { _, _, event, _ in
        // Events from hardware have no process.
        event.getIntegerValueField(.eventSourceUnixProcessID) == 0 ? nil : Unmanaged.passUnretained(event)
      }, userInfo: nil)
    guard let tap else { return }
    source = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
  }

  deinit {
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    if let tap { CFMachPortInvalidate(tap) }
    CGWarpMouseCursorPosition(home)
  }

  func move(to point: CGPoint) {
    at = point
    post(pressed ? .leftMouseDragged : .mouseMoved)
  }

  func press() {
    pressed = true
    post(.leftMouseDown)
  }

  func letGo() {
    guard pressed else { return }
    pressed = false
    post(.leftMouseUp)
  }

  private func post(_ type: CGEventType) {
    let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
    e?.flags = []
    e?.post(tap: .cghidEventTap)
  }
}
