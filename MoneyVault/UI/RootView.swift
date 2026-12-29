import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            if model.lock == .unlocked {
                MainView()
            } else {
                LockView()
            }
            // Hides balances in the app switcher snapshot.
            if phase != .active {
                PrivacyCover()
            }
        }
    }
}

struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Theme.page.ignoresSafeArea()
            Image(systemName: "lock.fill")
                .font(.system(size: 34))
                .foregroundStyle(Theme.accent)
        }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmErase = false

    var body: some View {
        ZStack {
            Theme.page.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                VStack(spacing: 8) {
                    Text("Vault")
                        .font(.system(size: 44, weight: .semibold))
                    Text("Encrypted on this iPhone. Nowhere else.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                }
                .foregroundStyle(Theme.ink)
                Spacer()
                Button {
                    Task { await model.unlock() }
                } label: {
                    Image(systemName: "faceid")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 92, height: 92)
                        .background(Circle().fill(Theme.accent))
                }
                .accessibilityLabel("Unlock with Face ID")
                .disabled(model.lock == .unlocking)

                if case .failed(let message) = model.lock {
                    VStack(spacing: 10) {
                        Text(message)
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Theme.red)
                        Button("Face ID changed? Erase vault and start over") { confirmErase = true }
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 32)
                }
                Spacer().frame(height: 40)
            }
        }
        .task { if model.lock == .locked { await model.unlock() } }
        .confirmationDialog("Erase all Vault data?", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Erase everything", role: .destructive) { model.eraseVault() }
        } message: {
            Text("If Face ID was re-enrolled, the old key is destroyed by design and the data can't be recovered. This can't be undone.")
        }
    }
}

enum AppTab { case home, monthly, cardBills, settings }

struct MainView: View {
    @State private var tab: AppTab = .home

    init() {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-tab-monthly") { _tab = State(initialValue: .monthly) }
        if args.contains("-tab-bills") { _tab = State(initialValue: .cardBills) }
        if args.contains("-tab-settings") { _tab = State(initialValue: .settings) }
        #endif
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house", value: AppTab.home) { HomeView() }
            Tab("Monthly", systemImage: "chart.bar", value: AppTab.monthly) { MonthlyView() }
            Tab("Card bills", systemImage: "creditcard", value: AppTab.cardBills) { CardBillsView() }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { SettingsView() }
        }
        .tint(Theme.accent)
    }
}
