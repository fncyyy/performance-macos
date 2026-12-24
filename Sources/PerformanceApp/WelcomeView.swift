import SwiftUI

/// Shown once, the first time the app opens.
struct WelcomeView: View {
    @Bindable var model: AppModel

    var body: some View { Text("Welcome") }
}
