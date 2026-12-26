import AppKit

/// The Accessibility permission, which System Settings has called three different things.
enum Access {
  /// Since macOS 27.3 access can be limited to chosen apps, and AXIsProcessTrusted is true even then. These
  /// options ask about all apps. Looked up at run time because older SDKs don't have them.
  private static let everyApp: [String: Any] = {
    func constant(_ name: String) -> String? {
      dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)?  // RTLD_DEFAULT
        .assumingMemoryBound(to: Unmanaged<CFString>.self).pointee.takeUnretainedValue() as String?
    }
    guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
      let all = constant("kAXTrustedCheckTargetAllApplications")
    else { return [:] }  // same as AXIsProcessTrusted
    return [target: all]
  }()

  /// Access to all apps. Partial access isn't enough for a window manager.
  static var granted: Bool { AXIsProcessTrustedWithOptions(everyApp as CFDictionary) }
  /// Granted for chosen apps only.
  static var partial: Bool { !granted && AXIsProcessTrusted() }
  static func request() {
    let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _ = AXIsProcessTrustedWithOptions(everyApp.merging([prompt: true]) { $1 } as CFDictionary)
  }

  /// Since macOS 27.3 apps are added with the + button and can't be dragged into the list.
  static let added = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
  static let name =
    added
    ? "System & App Protection Override"
    : ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "Device Control and Data Access" : "Accessibility"

  /// Homebrew and `make install` use different folders.
  private static var folder: String {
    let at = Bundle.main.bundleURL.deletingLastPathComponent().path
    return at == "/Applications" ? "Applications" : (at as NSString).abbreviatingWithTildeInPath
  }

  static var steps: String {
    if !added { return "Grant Access, then switch Rejig on in the list" }
    return partial
      ? "Rejig is limited to chosen apps. Remove it with −, then\nadd it with + and choose Override System Protections, not Choose Apps"
      : "Grant Access, click + and choose Rejig from \(folder). Then Override System Protections,\nOK beside each item, Allow System & App Protection Override, and Modify Settings"
  }
}
