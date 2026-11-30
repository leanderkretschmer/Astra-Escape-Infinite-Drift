import SwiftUI

@main
struct AstraEscapeApp: App {
    @State private var coordinator = GameCoordinator.live()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(coordinator)
                .preferredColorScheme(.dark)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}

struct RootView: View {
    @Environment(GameCoordinator.self) private var coordinator

    var body: some View {
        @Bindable var coordinator = coordinator
        ZStack {
            Theme.void.ignoresSafeArea()
            switch coordinator.screen {
            case .hub:
                HubView()
                    .transition(.opacity)
            case .escape(let runID):
                EscapeView(loadout: coordinator.upgrades.loadout)
                    .id(runID)
                    .transition(.opacity)
            case .spacewalk(let runID):
                SpacewalkView()
                    .id(runID)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: coordinator.screen)
        .onChange(of: coordinator.screen, initial: true) { _, screen in
            AudioManager.shared.playMusic(MusicTrack(for: screen))
        }
        .fullScreenCover(isPresented: $coordinator.isShopOpen) {
            UpgradeShopView()
                .statusBarHidden()
                .overlay { MockAdOverlay(ads: coordinator.ads) }
        }
        .overlay { MockAdOverlay(ads: coordinator.ads) }
        .onAppear {
            Haptics.prepare()
            applyDebugLaunchArguments()
        }
    }

    /// Entwickler-Abkürzungen (nur DEBUG), z. B. für Screenshots/UI-Tests:
    /// `-AstraDemoWallet`, `-AstraOpenShop`, `-AstraStartEscape`
    private func applyDebugLaunchArguments() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-AstraDemoWallet"), coordinator.upgrades.wallet.credits < 1_000 {
            coordinator.upgrades.deposit(credits: 2_500, scrap: 30)
        }
        if arguments.contains("-AstraOpenShop") { coordinator.openShop() }
        if arguments.contains("-AstraStartEscape") { coordinator.startEscape() }
        #endif
    }
}
