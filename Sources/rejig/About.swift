import SwiftUI

struct AboutView: View {
  let checkForUpdates: () -> Void
  private let info = Bundle.main.infoDictionary ?? [:]
  private let releases = Release.all
  @State private var open = Set(Release.all.prefix(1).map(\.version))

  var body: some View {
    Form {
      Section {
        VStack(spacing: 6) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
          Text("Rejig").font(.title.bold())
          Text("Version \(text("CFBundleShortVersionString")) (\(text("CFBundleVersion")))").foregroundStyle(.secondary).textSelection(.enabled)
          Button("Check for Updates…", action: checkForUpdates).padding(.vertical, 6)
          HStack(spacing: 16) {
            Link("GitHub", destination: URL(string: "https://github.com/adrianmross/rejig")!)
            Link("Report a Problem", destination: URL(string: "https://github.com/adrianmross/rejig/issues/new")!)
            Link("Credits", destination: URL(string: "https://github.com/adrianmross/rejig#credits")!)
          }
          Text(text("NSHumanReadableCopyright")).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
      }
      if !releases.isEmpty {
        Section("What's New") {
          ForEach(releases) { release in
            let expanded = isOpen(release.version)
            DisclosureGroup(isExpanded: expanded) {
              notes(release)
            } label: {
              HStack {
                Text(release.version)
                Spacer()
                Text(release.date?.formatted(day) ?? "").foregroundStyle(.secondary)
              }
              .contentShape(Rectangle())
              .onTapGesture { withAnimation { expanded.wrappedValue.toggle() } }
            }
          }
        }
      }
    }
    .formStyle(.grouped)
  }

  private func text(_ key: String) -> String { info[key] as? String ?? "" }

  /// The changelog's dates have no time, so another time zone would show the day before.
  private var day: Date.FormatStyle {
    var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
    style.timeZone = .gmt
    return style
  }

  private func isOpen(_ version: String) -> Binding<Bool> {
    Binding(get: { open.contains(version) }, set: { if $0 { open.insert(version) } else { open.remove(version) } })
  }

  private func notes(_ release: Release) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(release.blocks.enumerated()), id: \.offset) { _, block in
        switch block {
        case .heading(let title): Text(title).font(.headline).padding(.top, 4)
        case .text(let line): Text(styled(line))
        case .item(let line):
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(styled(line))
          }
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .textSelection(.enabled)
  }

  private func styled(_ line: String) -> AttributedString {
    (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(line)
  }
}
