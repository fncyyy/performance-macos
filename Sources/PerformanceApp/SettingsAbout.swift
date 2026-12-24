import AppKit
import SwiftUI

struct AboutSettings: View {
    var body: some View {
        Section {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88).accessibilityHidden(true)
                Text("Performance").font(.title2.bold())
                Text(version).foregroundStyle(.secondary).textSelection(.enabled)
                Text("Shows what your Mac is doing and which app slowed it down.")
                    .multilineTextAlignment(.center).padding(.top, 4)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
        }
        Section {
            LabeledContent("Website") { Link("GitHub", destination: ProjectLink.website) }
            LabeledContent("Something wrong?") { Link("Report a Problem", destination: ProjectLink.issues) }
            LabeledContent("License", value: "MIT, free and open source")
        }
    }

    /// Only an app bundle has a version. `swift run` makes none.
    private var version: String {
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return number.map { "Version \($0)" } ?? "Development version"
    }
}

enum ProjectLink {
    static let website = URL(string: "https://github.com/fncyyy/performance-macos")!
    static let issues = website.appending(path: "issues")
}
