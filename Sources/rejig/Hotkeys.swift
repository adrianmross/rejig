import Carbon.HIToolbox

/// Global hotkeys using Carbon's RegisterEventHotKey, which needs no permission.
final class Hotkeys {
  private var refs: [EventHotKeyRef?] = []
  private var actions: [UInt32: () -> Void] = [:]
  private var held: Set<UInt32> = []  // ids that repeat while held
  private var again: Timer?

  init() {
    // Carbon only reports press and release, so key repeat is up to us.
    var spec = [
      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
    ]
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, ctx in
        var id = EventHotKeyID()
        GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &id)
        let me = Unmanaged<Hotkeys>.fromOpaque(ctx!).takeUnretainedValue()
        me.again?.invalidate()
        guard GetEventKind(event) == UInt32(kEventHotKeyPressed), let action = me.actions[id.id] else { return noErr }
        action()
        if me.held.contains(id.id) {
          me.again = Timer(fire: Date() + 0.3, interval: 0.12, repeats: true) { _ in action() }
          RunLoop.main.add(me.again!, forMode: .common)
        }
        return noErr
      }, 2, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
  }

  /// Replaces all hotkeys. Returns the bindings that couldn't be registered.
  func set(_ bindings: [(String, () -> Void)], held holdable: Set<String> = []) -> [String] {
    refs.forEach { UnregisterEventHotKey($0) }
    refs = []
    actions = [:]
    held = []
    again?.invalidate()
    var refused: [String] = []
    for (i, (name, action)) in bindings.enumerated() {
      var ref: EventHotKeyRef?
      if let (key, mods) = Hotkeys.parse(name),
        RegisterEventHotKey(
          key, mods, EventHotKeyID(signature: 0x544C_5350, id: UInt32(i)), GetApplicationEventTarget(), 0, &ref)
          == noErr
      {
        refs.append(ref)
        actions[UInt32(i)] = action
        if holdable.contains(name) { held.insert(UInt32(i)) }
      } else {
        refused.append(name)
      }
    }
    return refused
  }

  /// "alt-shift-h" -> (virtual key code, Carbon modifier mask).
  static func parse(_ binding: String) -> (UInt32, UInt32)? {
    var parts = binding.split(separator: "-").map(String.init)
    guard let key = parts.popLast().flatMap({ keys[$0] }) else { return nil }
    var mods = 0
    for m in parts {
      guard let bit = ["alt": optionKey, "ctrl": controlKey, "shift": shiftKey, "cmd": cmdKey][m] else { return nil }
      mods |= bit
    }
    return (UInt32(key), UInt32(mods))
  }

  /// Ignores the order of modifiers.
  static func same(_ a: String, _ b: String) -> Bool {
    guard let a = parse(a), let b = parse(b) else { return false }
    return a == b
  }

  /// Cache for `character`, cleared when the keyboard layout changes.
  private static var typed: [UInt64: String] = [:]
  static func forgetKeyboard() { typed = [:] }

  static func character(_ code: UInt32, _ mods: UInt32 = 0) -> String {
    let which = UInt64(mods) << 32 | UInt64(code)
    if let known = typed[which] { return known }
    guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
      let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return "" }
    let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
    var dead: UInt32 = 0, count = 0, chars = [UniChar](repeating: 0, count: 4)
    let ok = data.withUnsafeBytes { bytes in
      UCKeyTranslate(
        bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDown), mods >> 8 & 0xFF,
        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &count, &chars)
    }
    let out = ok == noErr ? String(utf16CodeUnits: chars, count: count) : ""
    typed[which] = out
    return out
  }

  /// Whether a binding would type a printable ASCII character.
  static func types(_ binding: String) -> Bool {
    guard let (key, mods) = parse(binding), mods & UInt32(optionKey) != 0, mods & UInt32(cmdKey | controlKey) == 0,
      let c = character(key, mods).unicodeScalars.first
    else { return false }
    return (0x21...0x7E).contains(c.value) && !named.contains(key)
  }
  /// Keys that don't type anything visible.
  private static let named: Set<UInt32> = [36, 48, 49, 51, 53, 123, 124, 125, 126]

  /// A key's label on the current keyboard. Nil for named keys and for digits, which need Shift on a French
  /// layout.
  static func mark(_ name: String) -> String? {
    guard let code = keys[name], !named.contains(UInt32(code)), Int(name) == nil else { return nil }
    let c = character(UInt32(code)).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    return c.isEmpty ? nil : c.uppercased()
  }

  /// Posts a key press. Refuses bare keys, which would type text.
  static func press(_ binding: String) {
    guard let (key, mods) = parse(binding), mods & UInt32(cmdKey | optionKey | controlKey) != 0 else { return }
    var flags = CGEventFlags()
    for (bit, flag) in [
      (cmdKey, CGEventFlags.maskCommand), (optionKey, .maskAlternate), (controlKey, .maskControl),
      (shiftKey, .maskShift),
    ] where Int(mods) & bit != 0 { flags.insert(flag) }
    for down in [true, false] {
      let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)
      e?.flags = down ? flags : []
      e?.post(tap: .cghidEventTap)
    }
  }

  // ANSI virtual key codes
  static let keys: [String: Int] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
    "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "equal": 24,
    "9": 25, "7": 26, "minus": 27, "8": 28, "0": 29, "rightSquareBracket": 30, "o": 31, "u": 32,
    "leftSquareBracket": 33, "i": 34, "p": 35, "enter": 36, "l": 37, "j": 38, "quote": 39, "k": 40,
    "semicolon": 41, "backslash": 42, "comma": 43, "slash": 44, "n": 45, "m": 46, "period": 47, "tab": 48,
    "space": 49, "backtick": 50, "backspace": 51, "esc": 53, "left": 123, "right": 124, "down": 125, "up": 126,
  ]
}
