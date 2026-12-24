import SwiftUI

/// Every reading at a glance: the window's first screen.
struct OverviewView: View {
    @Bindable var model: AppModel

    var body: some View { Text("Overview") }
}
