import AppIntents
import AppKit

/// Rejig in Shortcuts, Siri and Spotlight's actions: run any command, or go to any window. Xcode's
/// processor reads these at build time (see the Makefile): without its output macOS doesn't know of them.
enum Intents {
  /// What the search panel lists, and its commands alone, which no app has to be asked for: set by the app delegate.
  static var items: () -> [SearchItem] = { [] }
  static var commands: () -> [SearchItem] = { [] }

  /// One command, heard to its end.
  @MainActor static func run(_ command: String) async throws {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      manager.run(command) { ok, why in ok ? done.resume() : done.resume(throwing: Failure(why: why)) }
    }
  }

  struct Failure: Error, CustomLocalizedStringResourceConvertible {
    let why: String
    var localizedStringResource: LocalizedStringResource { "\(why)" }
  }

  @MainActor static func offered(commands: Bool) -> [SearchItem] {
    (commands ? self.commands() : items()).filter { $0.isCommand == commands && !$0.isNotice && $0.command != nil }
  }
}

struct RejigCommand: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Rejig Command"
  static var defaultQuery = RejigCommandQuery()
  let id: String  // the command itself, "snap left-half"
  let title: String
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct RejigCommandQuery: EntityStringQuery {
  @MainActor private func all() -> [RejigCommand] {
    Intents.offered(commands: true).map { RejigCommand(id: $0.command!, title: $0.title) }
  }
  @MainActor func entities(for ids: [String]) async throws -> [RejigCommand] { all().filter { ids.contains($0.id) } }
  @MainActor func entities(matching text: String) async throws -> [RejigCommand] {
    all().filter { $0.title.localizedCaseInsensitiveContains(text) || $0.id.localizedCaseInsensitiveContains(text) }
  }
  @MainActor func suggestedEntities() async throws -> [RejigCommand] { all() }
}

struct RejigWindow: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Window"
  static var defaultQuery = RejigWindowQuery()
  let id: String  // the command that goes to it
  let title: String
  let detail: String
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(detail)") }
}

struct RejigWindowQuery: EntityStringQuery {
  @MainActor private func all() -> [RejigWindow] {
    Intents.offered(commands: false).map { RejigWindow(id: $0.command!, title: $0.title, detail: $0.detail) }
  }
  @MainActor func entities(for ids: [String]) async throws -> [RejigWindow] { all().filter { ids.contains($0.id) } }
  @MainActor func entities(matching text: String) async throws -> [RejigWindow] {
    all().filter { "\($0.title) \($0.detail)".localizedCaseInsensitiveContains(text) }
  }
  @MainActor func suggestedEntities() async throws -> [RejigWindow] { all() }
}

struct RunRejigCommand: AppIntent {
  static var title: LocalizedStringResource = "Run Rejig Command"
  static var description = IntentDescription("Snaps, moves, splits or tiles the window in use, or switches workspace.")
  @Parameter(title: "Command") var command: RejigCommand
  static var parameterSummary: some ParameterSummary { Summary("Run \(\.$command)") }

  @MainActor func perform() async throws -> some IntentResult {
    if SearchItem.drastic.contains(command.id) { try await requestConfirmation() }
    try await Intents.run(command.id)
    return .result()
  }
}

struct GoToWindow: AppIntent {
  static var title: LocalizedStringResource = "Go to Window"
  static var description = IntentDescription("Goes to an open window, minimized or on another desktop included.")
  @Parameter(title: "Window") var window: RejigWindow
  static var parameterSummary: some ParameterSummary { Summary("Go to \(\.$window)") }

  @MainActor func perform() async throws -> some IntentResult {
    try await Intents.run(window.id)
    return .result()
  }
}

struct RejigShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: RunRejigCommand(), phrases: ["Run a \(.applicationName) command", "\(.applicationName) \(\.$command)"],
      shortTitle: "Run Command", systemImageName: "rectangle.split.2x1")
    AppShortcut(
      intent: GoToWindow(), phrases: ["Go to a window with \(.applicationName)"],
      shortTitle: "Go to Window", systemImageName: "macwindow")
  }
}
