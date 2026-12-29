import SwiftUI

@main
struct MoneyVaultApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .onChange(of: phase) { _, newPhase in
            model.scenePhaseChanged(newPhase)
        }
    }
}
