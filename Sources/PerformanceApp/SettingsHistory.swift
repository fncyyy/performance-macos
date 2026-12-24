import AppKit
import PerformanceHistory
import SwiftUI

struct HistorySettings: View {
    /// Why nothing is being saved, if so.
    let problem: String?
    let delete: () -> Void

    var body: some View {
        if let problem {
            Section {
                Label {
                    Text("History isn't being saved")
                    Text(problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
        Section {
            row("What's recorded", "How much CPU and RAM your Mac and its apps use, app names and locations, and slowdowns.")
            row("What's never recorded", "File names, window titles, or what you type after a command's name.")
            row("Where it goes", "Nowhere. It stays on this Mac, and Performance never uses the internet.")
            row("How long it's kept", "30 days. Older history is deleted automatically.")
        }
        Section {
            LabeledContent {
                Button("Show in Finder", action: showInFinder)
            } label: {
                Text("Location")
                Text((folder.path as NSString).abbreviatingWithTildeInPath)
            }
            LabeledContent {
                Button("Delete All History…", role: .destructive, action: delete)
            } label: {
                Text("Delete history")
                Text("Removes everything recorded so far.")
            }
        }
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var folder: URL { Recorder.defaultURL.deletingLastPathComponent() }

    private func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
