import SwiftUI
import AstraCore

/// Upgrade-Terminal im Hub. Vollständig datengetrieben über `UpgradeCatalog`;
/// alle Käufe laufen über den `UpgradeManager` (keine Spiellogik in der View).
struct UpgradeShopView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var category: UpgradeCategory = .suit
    @State private var feedback: ShopFeedback?
    @State private var isAdInProgress = false

    private var upgrades: UpgradeManager { coordinator.upgrades }

    var body: some View {
        VStack(spacing: 0) {
            header
            CategoryTabs(selection: $category)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(UpgradeCatalog.definitions(in: category)) { definition in
                        UpgradeCard(
                            definition: definition,
                            level: upgrades.level(of: definition.id),
                            nextPrice: upgrades.nextPrice(for: definition.id),
                            wallet: upgrades.wallet,
                            isHighlighted: feedback?.id == definition.id,
                            adOffer: adOffer(for: definition),
                            onBuy: { buy(definition) },
                            onAdOffer: { redeemAdOffer(for: definition) }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.snappy, value: category)
            }
            .scrollIndicators(.hidden)

            launchBar
        }
        .background(ShopBackground().ignoresSafeArea())
        .overlay(alignment: .top) {
            if let feedback {
                FeedbackToast(feedback: feedback)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: feedback)
    }

    // MARK: Abschnitte

    private var header: some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Upgrade-Terminal")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Rekord \(upgrades.highscore.formatted()) · \(Int(upgrades.bestDistance).formatted()) m")
                        .font(.hud(13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 44, height: 44)
                        .panel(cornerRadius: 22)
                }
                .accessibilityLabel("Terminal schließen")
            }

            HStack(spacing: 0) {
                CurrencyLabel(kind: .credits, amount: upgrades.wallet.credits, size: 20)
                    .frame(maxWidth: .infinity)
                Rectangle().fill(Theme.line).frame(width: 1, height: 24)
                CurrencyLabel(kind: .scrap, amount: upgrades.wallet.scrap, size: 20)
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 12)
            .panel(cornerRadius: 14)
            .animation(.snappy, value: upgrades.wallet)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    private var launchBar: some View {
        Button {
            coordinator.startEscape()
        } label: {
            Label("Zur Luftschleuse – Escape starten", systemImage: "airplane.departure")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(HoloButtonStyle())
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.void.opacity(0.9))
    }

    // MARK: Aktionen

    private func buy(_ definition: UpgradeDefinition) {
        switch upgrades.purchase(definition.id) {
        case .purchased(let level):
            Haptics.purchase()
            show(.init(id: definition.id, message: "\(definition.title) → Stufe \(level)", isError: false))
        case .insufficientFunds(let missing):
            Haptics.denied()
            var parts: [String] = []
            if missing.credits > 0 { parts.append("\(missing.credits) Credits") }
            if missing.scrap > 0 { parts.append("\(missing.scrap) Schrott") }
            show(.init(id: definition.id, message: "Es fehlen \(parts.joined(separator: " und "))", isError: true))
        case .maxLevelReached:
            break
        }
    }

    // MARK: Werbe-Angebote (wenn das Geld nicht reicht)

    private func adOffer(for definition: UpgradeDefinition) -> AdOffer? {
        guard let price = upgrades.nextPrice(for: definition.id), !upgrades.wallet.canAfford(price) else { return nil }
        let nextLevel = upgrades.level(of: definition.id) + 1
        if nextLevel <= AdRewardLimiter.adUpgradeMaxLevel, AdRewardLimiter.canUse(.adUpgrade) {
            return .freeUpgrade(remainingToday: AdRewardLimiter.remaining(.adUpgrade))
        }
        let missing = upgrades.wallet.missing(for: price)
        if missing.credits > 0, AdRewardLimiter.canUse(.coinTopUp) {
            return .topUp(credits: AdRewardLimiter.topUpAmount(missing: missing.credits, price: price.credits),
                          remainingToday: AdRewardLimiter.remaining(.coinTopUp))
        }
        return nil
    }

    private func redeemAdOffer(for definition: UpgradeDefinition) {
        guard let offer = adOffer(for: definition), !isAdInProgress else { return }
        isAdInProgress = true
        Task {
            switch offer {
            case .freeUpgrade:
                if await coordinator.ads.showRewarded(.adUpgrade) {
                    AdRewardLimiter.record(.adUpgrade)
                    upgrades.grantNextLevel(definition.id)
                    Haptics.purchase()
                    show(.init(id: definition.id, message: "\(definition.title) → Stufe \(upgrades.level(of: definition.id))", isError: false))
                }
            case .topUp(let credits, _):
                if await coordinator.ads.showRewarded(.coinTopUp) {
                    AdRewardLimiter.record(.coinTopUp)
                    upgrades.deposit(credits: credits)
                    Haptics.purchase()
                    show(.init(id: definition.id, message: "+\(credits) Credits erhalten", isError: false))
                }
            }
            isAdInProgress = false
        }
    }

    private func show(_ value: ShopFeedback) {
        feedback = value
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if feedback == value { feedback = nil }
        }
    }
}

/// Werbe-Angebot auf einer Upgrade-Karte, wenn das Guthaben nicht reicht.
enum AdOffer: Equatable {
    case freeUpgrade(remainingToday: Int)
    case topUp(credits: Int, remainingToday: Int)
}

struct ShopFeedback: Equatable {
    let token = UUID()
    let id: UpgradeID
    let message: String
    let isError: Bool
}

// MARK: - Bausteine

private struct CategoryTabs: View {
    @Binding var selection: UpgradeCategory
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(UpgradeCategory.allCases) { category in
                Button {
                    Haptics.tap()
                    selection = category
                } label: {
                    Label(category.title, systemImage: category == .suit ? "figure.walk" : "building.2")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(selection == category ? Theme.void : Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background {
                            if selection == category {
                                Capsule().fill(Theme.accent)
                                    .matchedGeometryEffect(id: "tab", in: namespace)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == category ? .isSelected : [])
            }
        }
        .padding(4)
        .panel(cornerRadius: 24)
        .animation(.snappy(duration: 0.25), value: selection)
    }
}

struct UpgradeCard: View {
    let definition: UpgradeDefinition
    let level: Int
    let nextPrice: Price?
    let wallet: Wallet
    let isHighlighted: Bool
    var adOffer: AdOffer? = nil
    let onBuy: () -> Void
    var onAdOffer: () -> Void = {}

    private var isMaxed: Bool { nextPrice == nil }
    private var canAfford: Bool { nextPrice.map(wallet.canAfford) ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: definition.symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 48, height: 48)
                    .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(definition.title)
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer(minLength: 8)
                        LevelPips(level: level, maxLevel: definition.maxLevel)
                    }
                    Text(definition.summary)
                        .font(.system(size: 14, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(alignment: .center) {
                effectRow
                Spacer(minLength: 8)
                buyButton
            }

            if let adOffer {
                Button(action: onAdOffer) {
                    HStack(spacing: 8) {
                        Image(systemName: "play.rectangle.fill")
                        switch adOffer {
                        case .freeUpgrade(let remaining):
                            Text("Gratis-Stufe per Werbung").lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            Text("\(remaining)× heute").foregroundStyle(Theme.textSecondary)
                        case .topUp(let credits, let remaining):
                            Text("+\(credits) Credits per Werbung").lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            Text("\(remaining)× heute").foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.credit)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.credit.opacity(0.1), in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.credit.opacity(0.5), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .panel(cornerRadius: 18)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.accent, lineWidth: isHighlighted ? 2 : 0)
        )
        .accessibilityElement(children: .contain)
    }

    private var effectRow: some View {
        HStack(spacing: 6) {
            Text(definition.formattedEffect(atLevel: level))
                .foregroundStyle(level > 0 ? Theme.textPrimary : Theme.textSecondary)
            if !isMaxed {
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
                Text(definition.formattedEffect(atLevel: level + 1))
                    .foregroundStyle(Theme.accent)
            }
        }
        .font(.hud(15, weight: .bold))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isMaxed
            ? "Effekt \(definition.formattedEffect(atLevel: level)), maximal"
            : "Effekt \(definition.formattedEffect(atLevel: level)), nächste Stufe \(definition.formattedEffect(atLevel: level + 1))")
    }

    @ViewBuilder
    private var buyButton: some View {
        if let price = nextPrice {
            Button(action: onBuy) {
                HStack(spacing: 10) {
                    PriceTag(value: price.credits, symbol: "circle.hexagongrid.fill",
                             affordable: wallet.credits >= price.credits, tint: Theme.credit)
                    if price.scrap > 0 {
                        PriceTag(value: price.scrap, symbol: "gearshape.2.fill",
                                 affordable: wallet.scrap >= price.scrap, tint: Theme.scrap)
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(canAfford ? Theme.accent.opacity(0.18) : Theme.panelRaised, in: Capsule())
                .overlay(Capsule().strokeBorder(canAfford ? Theme.accent : Theme.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Kaufen für \(price.credits) Credits\(price.scrap > 0 ? " und \(price.scrap) Schrott" : "")")
        } else {
            Text("MAX")
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .tracking(1.5)
                .foregroundStyle(Theme.credit)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Theme.credit.opacity(0.12), in: Capsule())
        }
    }
}

private struct PriceTag: View {
    let value: Int
    let symbol: String
    let affordable: Bool
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(tint)
            Text(value, format: .number)
                .font(.hud(15, weight: .bold))
                .foregroundStyle(affordable ? Theme.textPrimary : Theme.alert)
        }
    }
}

private struct LevelPips: View {
    let level: Int
    let maxLevel: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<maxLevel, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(index < level ? Theme.accent : Theme.textSecondary.opacity(0.25))
                    .frame(width: maxLevel > 6 ? 7 : 12, height: 6)
            }
        }
        .animation(.snappy, value: level)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stufe \(level) von \(maxLevel)")
    }
}

private struct FeedbackToast: View {
    let feedback: ShopFeedback

    var body: some View {
        Label(feedback.message, systemImage: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(feedback.isError ? Theme.alert : Theme.accent)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .panel(cornerRadius: 22)
            .accessibilityAddTraits(.isStaticText)
    }
}

private struct ShopBackground: View {
    var body: some View {
        ZStack {
            Theme.void
            // Dezentes Holo-Raster
            Canvas { context, size in
                let spacing: CGFloat = 28
                var path = Path()
                var x: CGFloat = 0
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += spacing
                }
                var y: CGFloat = 0
                while y < size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += spacing
                }
                context.stroke(path, with: .color(Theme.accent.opacity(0.05)), lineWidth: 0.5)
            }
            RadialGradient(colors: [Theme.accent.opacity(0.12), .clear], center: .top, startRadius: 0, endRadius: 420)
        }
    }
}

#Preview("Upgrade-Shop") {
    var save = SaveGame()
    save.wallet = Wallet(credits: 1_850, scrap: 24)
    save.levels = ["thrusterOutput": 2, "maneuverJets": 5, "creditMagnet": 1]
    save.highscore = 12_480
    save.bestDistance = 6_120
    let coordinator = GameCoordinator(upgrades: UpgradeManager(store: InMemoryProgressStore(initial: save)))
    return UpgradeShopView().environment(coordinator)
}
