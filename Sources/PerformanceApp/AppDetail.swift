import AppKit
import PerformanceCore
import SwiftUI

/// The side panel for one app.
struct AppDetail: View {
    let app: AppUsage
    let cores: Double
    let isDemo: Bool
    let close: () -> Void

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        AppIcon(identity: app.identity, size: 40)
                        Spacer()
                        Button("Close Details", systemImage: "xmark.circle.fill", action: close)
                            .labelStyle(.iconOnly).buttonStyle(.plain).font(.title3).foregroundStyle(.secondary)
                            .help("Close details")
                    }
                    Text(app.name).font(.title3.weight(.semibold)).textSelection(.enabled)
                    Text(description).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                LabeledContent("CPU now", value: Headline.percent(app.cpu)).help("Share of the whole CPU")
                if app.memory > 0 { LabeledContent("RAM", value: Format.memory(app)) }
                if let started = app.started {
                    LabeledContent("Running since", value: started.formatted(date: started.isToday ? .omitted : .abbreviated, time: .shortened))
                }
            }
            if !app.identity.path.isEmpty {
                Section("Location") {
                    Text(app.identity.path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.identity.path)])
                    }
                    .disabled(isDemo)
                }
            }
            if let running {
                Section {
                    Button("Quit \(app.name)") { running.terminate() }
                    Button("Force Quit…", role: .destructive) { forceQuit(running) }
                }
            }
            if !app.members.isEmpty {
                Section(app.members.count == 1 ? "1 process" : "\(app.members.count) processes, by CPU use") {
                    ForEach(app.members.prefix(40)) { member in
                        LabeledContent {
                            Text(Headline.percent(member.cores / cores)).monospacedDigit()
                        } label: {
                            Text(member.name).lineLimit(1).truncationMode(.middle)
                            Text(verbatim: "ID \(member.id.pid)")
                        }
                        .help(member.path)
                    }
                    if app.members.count > 40 {
                        Text("And \(app.members.count - 40) more").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func forceQuit(_ running: NSRunningApplication) {
        let alert = NSAlert()
        alert.messageText = "Force \(app.name) to quit?"
        alert.informativeText = "Unsaved changes will be lost."
        alert.addButton(withTitle: "Force Quit").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { running.forceTerminate() }
    }

    private var description: String {
        if let summary = app.identity.summary { return "\(app.identity.origin). \(summary)." }
        return switch app.identity.kind {
        case .app:
            app.isOnlyHelpers ? "This app isn't open, but one of its widgets or helpers is running." : "App, including all its helpers."
        case .command: "\(app.identity.origin), including anything it started."
        case .background: "Not part of macOS. Its location below can tell you which app installed it."
        case .system: "Part of macOS."
        }
    }

    private var running: NSRunningApplication? { isDemo ? nil : app.identity.running }
}

extension AppIdentity {
    /// Only for ordinary apps, never parts of macOS or this app, so it's safe to offer to quit it.
    @MainActor var running: NSRunningApplication? {
        guard kind == .app else { return nil }
        return NSWorkspace.shared.runningApplications.first {
            $0.bundleURL?.path == path && $0.processIdentifier != getpid()
        }
    }
}

private extension Date {
    var isToday: Bool { Calendar.current.isDateInToday(self) }
}
