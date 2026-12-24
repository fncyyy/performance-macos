import PerformanceCore
import SwiftUI

/// What opens from the menu bar.
struct PanelView: View {
    @Bindable var model: AppModel

    var body: some View { Text("Panel").frame(width: 340, height: 400) }
}
