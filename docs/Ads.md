# Werbung (Google AdMob) – Stand und nächste Schritte

## Was schon steht

| Baustein | Datei | Zweck |
|---|---|---|
| `AdService` (Protokoll) | `App/Ads/AdService.swift` | Netzwerk-unabhängige Schnittstelle: Rewarded + Interstitial |
| `AdsManager` | `App/Ads/AdService.swift` | Zentrale über `GameCoordinator.ads`; Interstitial-Frequenz (alle 3 Runs, min. 150 s), Werbefrei-Flag |
| `MockAdService` + `MockAdOverlay` | `App/Ads/AdService.swift` | Simulierte Werbung mit 5-s-Countdown (Debug/Simulator) |
| `AdMobAdService` | `App/Ads/AdMobAdService.swift` | Fertige AdMob-Anbindung inkl. DSGVO-Einwilligung (UMP); kompiliert erst mit eingebundenem SDK |
| `AdRewardLimiter` | `App/Ads/AdRewardLimiter.swift` | Tageslimits je Platzierung |

### Platzierungen (`RewardedPlacement`)

| Platzierung | Wo | Belohnung | Limit |
|---|---|---|---|
| `revive` | Nach Crash | Weiterfliegen (alternativ Schrott) | 1× pro Run |
| `doubleRunCredits` | Game Over | Credits des Runs ×2 | 8/Tag |
| `adUpgrade` | Shop, wenn Geld fehlt | Gratis-Stufe (nur Stufe 1–3) | 2/Tag |
| `coinTopUp` | Shop, wenn Geld fehlt | 60 Credits + 10 % des Preises (max. Fehlbetrag) | 5/Tag |
| `spacewalkBonus`, `dailyBonus`, `moduleSpeedup` | Station/Spacewalk | siehe Stationsmodule | 3 / 1 / 4 pro Tag |
| Interstitial | Beim Verlassen des Game-Over-Screens | – | alle 3 Runs, min. 150 s, nie mit „Werbefrei“ |

## AdMob aktivieren – Checkliste

1. **AdMob-Konto** anlegen, App registrieren (Bundle-ID muss final sein – `com.example.astraescape` ersetzen).
2. **SDK einbinden:** Xcode → File → Add Package Dependencies →
   `https://github.com/googleads/swift-package-manager-google-mobile-ads` (Produkt `GoogleMobileAds`).
   UMP ist enthalten bzw. `https://github.com/googleads/swift-package-manager-google-user-messaging-platform`.
   Danach kompiliert `AdMobAdService` automatisch; im **Release**-Build ersetzt er den Mock (Debug bleibt Mock).
3. **Info.plist:** Die App nutzt ein generiertes Info.plist. Für AdMob eine `Info.plist` im App-Ordner
   anlegen (oder `INFOPLIST_FILE` setzen) mit:
   - `GADApplicationIdentifier` = App-ID aus AdMob (Test: `ca-app-pub-3940256099942544~1458002511`)
   - `SKAdNetworkItems` = aktuelle Liste von Google (https://developers.google.com/admob/ios/privacy/skadnetwork)
   - optional `NSUserTrackingUsageDescription`, falls ATT-Abfrage gewünscht (personalisierte Werbung → höherer eCPM)
4. **Anzeigenblöcke** (Rewarded, Interstitial) anlegen und in `AdMobConfig` eintragen.
   Bis zur Freigabe die Test-IDs lassen; echte Anzeigen nie selbst anklicken.
5. **Einwilligung (EU):** In AdMob → Privacy & messaging eine GDPR-Nachricht anlegen. `AdMobAdService.start()`
   zeigt sie beim ersten Start über UMP an.
6. **App Store Connect:** App-Datenschutz („Data used to track you“ / Werbe-ID) entsprechend ausfüllen,
   `app-ads.txt` auf der Entwickler-Website hinterlegen.
7. **Exportkonformität** bleibt unverändert (`ITSAppUsesNonExemptEncryption = NO`; AdMob nutzt nur HTTPS).

> Hinweis: `AdMobAdService` ist gegen die Swift-API des Google Mobile Ads SDK 12 geschrieben, konnte ohne
> eingebundenes SDK aber nicht kompiliert werden. Nach dem Einbinden einmal bauen und ggf. API-Namen angleichen.

## Werbefrei (In-App-Kauf, vorbereitet)

`AdsManager.hasRemovedAds` schaltet Interstitials ab; Belohnungs-Werbung bleibt freiwillig verfügbar.
Ein StoreKit-2-Produkt „Werbefrei“ (Non-Consumable, z. B. 3,99 €) muss das Flag nur setzen.
