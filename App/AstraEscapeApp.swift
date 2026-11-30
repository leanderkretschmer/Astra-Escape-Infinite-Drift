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
    @Environment(\.scenePhase) private var scenePhase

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
        // Stationsnotfälle: Banner auf allen Screens
        .overlay { IncidentBannerOverlay() }
        .overlay { MockAdOverlay(ads: coordinator.ads) }
        .onChange(of: scenePhase) { _, phase in
            // Lokale Benachrichtigungen planen (Hintergrund) bzw. abgleichen (Rückkehr)
            switch phase {
            case .background: Task { await LocalNotificationScheduler.scheduleForBackground(station: coordinator.station) }
            case .active: Task { await LocalNotificationScheduler.syncOnForeground(station: coordinator.station) }
            default: break
            }
        }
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
