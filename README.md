# Astra Escape: Infinite Drift

3D-Endless-Runner für iOS (SwiftUI + SceneKit/Metal). Du bist auf der beschädigten
Raumstation *Astra-7* gestrandet, rüstest im Hub Anzug und Station auf und stößt dich
durch die Luftschleuse ab – hinein in ein unendliches Asteroidenfeld Richtung Zielplanet.

```
open AstraEscape.xcodeproj      # Scheme "AstraEscape", iPhone-Simulator oder Gerät
swift test                      # Spiellogik-Tests (läuft auf dem Mac, ohne Simulator)
```

Debug-Startargumente (Scheme → Run → Arguments), Auswahl: `-AstraStartEscape`, `-AstraAutopilot YES`,
`-AstraOpenShop`, `-AstraDemoWallet`, `-AstraStartSpacewalk`, `-AstraUnlockAllModules [Stufe]`, `-AstraOpenModules`,
`-AstraOpenMissions`, `-AstraOpenMinigame reactorCalibration|sensorScan`, `-AstraHubPose "x,z,yaw,pitch"`,
`-AstraIncident bug|wires|component|asteroid` (+ `-AstraIncidentSite <Ort>`), `-AstraNoIncidents`, `-AstraAirlockSkippable`.

## Spielinhalte (Stand)

- **Escape-Run:** Vogelperspektive, Kopfüber-Flug, prozedurales Asteroidenfeld mit Fairness-Korridor, Power-ups
  (Schild, ×2, EMP, Boost), Weiterfliegen per Werbung/Schrott, Credits verdoppeln
- **Station (Hub):** begehbarer Korridor, Tap-to-Walk, Schnellzugriff, Minikarte, 5 ausbaubare Module
  (Hydroponik, Hangar/EVA, Werkstatt, Reaktor, Observatorium) mit Echtzeit-Bau und passiver Produktion
- **Stationsnotfälle:** zufällig in Echtzeit (15–45 Min., max. 3 offen, Offline-Nachholen gedeckelt): Systemfehler
  (Codezeile finden), Kabelschaden (Kabel verbinden), defektes Bauteil (Modul tauschen), Asteroideneinschlag
  (Hüllenbruch → Notfall-Spacewalk). 3D-Marker am Ort, Banner mit „hinlaufen“, lokale Push-Benachrichtigungen
  (auch Lager voll, Bau fertig, neue Missionen); offene Notfälle bremsen die Produktion
- **Spacewalk:** über die EVA-Schleuse (Kammer mit Innen-/Außentür, Kamerafahrt mit Druckausgleich, nach dem
  ersten Mal überspringbar). Steuerung wie im Hub: Gleiten = schweben/drehen, Auf/Ab-Knöpfe, Höhenassistent;
  Hüllenschäden reparieren (Halten), Asteroiden abbauen, Halteleine + Sauerstoff, Tageslimit (Notfälle zählen nicht)
- **Minispiele:** Reaktor-Kalibrierung, Sensor-Scan; **tägliche Missionen** (auch für Escape-Runs)
- **Wirtschaft:** ~100–150 Credits pro typischem Run, Upgrades bis Stufe 10, Module 2.000–31.500 Credits
- **Werbung (vorbereitet):** `docs/Ads.md`; Ideen für Retention/Monetarisierung: `docs/Retention-und-Monetarisierung.md`
- **Audio:** CC0-Musik und -Effekte (Quellen: `App/Audio/CREDITS.md`)
- **Grafik:** KI-generierte Texturen (Prompts: `Tools/texture_prompts.md`), App-Icons in Code (`Tools/make_app_icon_*.py`)

---

## 1. Architektur

Zwei Schichten mit klarer Abhängigkeitsrichtung **App → AstraCore**:

| Schicht | Inhalt | Kennt SceneKit/SwiftUI? |
|---|---|---|
| `Sources/AstraCore` (Swift Package) | Bewegung, Spawner, Kollision, Power-ups, Schwierigkeit, Upgrades, Persistenz | **Nein** – reine Logik, deterministisch, per `swift test` testbar |
| `App/` (iOS-Target) | Rendering, Eingabe, UI-Flow, Haptik | Ja |

```
┌──────────────────────────── App (iOS) ─────────────────────────────┐
│  AstraEscapeApp ─▶ RootView ─▶ GameCoordinator (@Observable, Flow) │
│                                   │                                │
│        ┌──────────────────────────┼───────────────────────┐        │
│        ▼                          ▼                       ▼        │
│   HubView                     EscapeView            UpgradeShopView│
│   └ HubSceneController        ├ EscapeControlLayer  (UI-Layer)     │
│     (3D-Station, TPV/FPV,     │   Touch → SteeringInput            │
│      Konsolen, FrameLoop)     ├ EscapeHUDView / Overlay            │
│                               └ EscapeGameController               │
│                                  ├ FrameLoop (CADisplayLink 120 Hz)│
│                                  └ EscapeRenderer (SceneKit,       │
│                                     Node-Pooling, Effekte)         │
│                                     └ MeshLibrary (prozedurale     │
│                                        Meshes), AstronautFactory   │
└──────────────────────────────────┬─────────────────────────────────┘
                                   │ importiert
┌────────────────────────── AstraCore ───────────────────────────────┐
│  EscapeSimulation ── PlaneMovementController  (Player-Controller)  │
│        │          ── ObstacleSpawner          (Spawner-System)     │
│        │             └ DifficultyCurve                             │
│        │          ── PowerUpState                                  │
│        ▼                                                           │
│  RunLoadout ◀── UpgradeManager ◀── UpgradeCatalog (Balancing-Daten)│
│                     └ ProgressStore (UserDefaults / InMemory)      │
└────────────────────────────────────────────────────────────────────┘
```

### Manager & Verantwortlichkeiten

| Klasse | Aufgabe |
|---|---|
| `GameCoordinator` | Zustandsmaschine des UI-Flows (Hub ↔ Escape, Shop-Sheet), Steuerungs-Einstellung |
| `UpgradeManager` | **Einzige** Quelle für Währung, Upgrade-Stufen, Highscore. Berechnet `RunLoadout` und `StationStats`, persistiert über `ProgressStore` |
| `UpgradeCatalog` | Datengetriebene Upgrade-Definitionen (Preise, Effekte, Max-Stufe) – Balancing nur hier |
| `EscapeSimulation` | Ein Run als reine Logik: Bewegung + Spawner + Kollision + Power-ups + Score → liefert `SimulationEvent`s |
| `PlaneMovementController` | 2D-Ebenen-Steuerung (X/Y) + automatische, progressiv schnellere Vorwärtsbewegung (Z) |
| `ObstacleSpawner` | Prozedurale Wellen (Streufeld, Asteroidenring, Trümmerwand, Wrack) mit **Fairness-Garantie** |
| `DifficultyCurve` | Distanz → Dichte, Wellenabstand, Lückengröße, Drift, Muster-Wahrscheinlichkeiten |
| `EscapeGameController` | Verbindet Simulation, Renderer und Eingabe; Countdown/Pause/Game-Over; HUD-Drosselung |
| `EscapeRenderer` | Spiegelt die Simulation in SceneKit (Pooling, Kamera-Follow, FOV-Boost, Partikel) |
| `HubSceneController` | Station: freie Bewegung, Kamera-Orbit, Konsolen-Erkennung |

### UI-Flow

```
App-Start ─▶ Hub (Station, TPV/FPV)
              ├─ Upgrade-Terminal ─▶ Shop (fullScreenCover) ─┬─▶ zurück zum Hub
              │                                              └─▶ „Zur Luftschleuse“ ─┐
              ├─ Luftschleuse / Schnellstart ────────────────────────────────────────┤
              ├─ Wartungsluke ──▶ Spacewalk (Reparatur/Bergbau) ──▶ Ergebnis ──▶ Hub   │
              └─ Module/Missionen/Minispiele (Sheets über Schnellzugriff)             ▼
                                    Escape: Countdown 3‑2‑1 ─▶ Run ⇄ Pause ─▶ Crash
                                                                                ▼
                                         Game Over (Score, Credits, Rekord) ─┬─▶ Erneut fliehen
                                                                             └─▶ Hub
```

### Wichtige Designentscheidungen

* **Welt bewegt sich, Spieler bleibt bei z = 0** – keine Float-Präzisionsprobleme in sehr langen Runs.
* **Framerate-unabhängig**: exponentielle Glättung `1 - e^(-k·dt)`, dt-Clamp gegen Spikes. 60 Hz und 120 Hz fühlen sich gleich an (Test `movementIsFrameRateIndependent`).
* **Fairness**: Pro Welle wird ein Korridor-Wegpunkt gewählt, der mit 50 % der seitlichen Maximalgeschwindigkeit erreichbar ist. Kein Collider (inkl. Drift-Bahn) schneidet ihn. Ein Autopilot, der dem Korridor folgt, überlebt in Tests 4 Minuten bzw. >10 km ohne Power-ups. Die Credit-Spur verläuft entlang des Korridors und führt den Spieler intuitiv.
* **Deterministisch**: `SplitMix64`-Seed → identisches Feld (Replays, „Daily Escape“, Tests).
* **Main-Thread-Loop** per `CADisplayLink` statt SceneKit-Render-Delegate → keine Datenrennen unter Swift 6 Strict Concurrency.
* **Prozedurale Meshes** (Low-Poly-Asteroiden aus verformten Icosphären, Wracks aus Primitiven) – keine Asset-Pipeline nötig, später durch `.usdz`-Modelle in `MeshLibrary` austauschbar.
* **Unity-Port**: AstraCore ist bewusst engine-frei; die Klassen lassen sich 1:1 in C#-Plain-Classes übertragen, `EscapeRenderer` entspricht dann einem MonoBehaviour mit Object-Pool.

## 2.–4. Code-Einstieg

| Aufgabe | Datei |
|---|---|
| 2D-Plane-Movement + Vorwärtsbewegung/Speed-Ramp | `Sources/AstraCore/Escape/PlaneMovementController.swift` |
| Prozeduraler Spawner | `Sources/AstraCore/Escape/ObstacleSpawner.swift`, `Difficulty.swift` |
| Upgrade-Shop-UI | `App/Shop/UpgradeShopView.swift` (+ `Sources/AstraCore/Upgrades/*`) |
| Touch-Steuerung (Ziehen / Joystick) | `App/Escape/EscapeView.swift` → `EscapeControlLayer` |

## Upgrades

| Upgrade | Kategorie | Wirkung |
|---|---|---|
| Schubdüsen | Anzug | +6 %/Stufe Basis-Geschwindigkeit |
| Manövrierdüsen | Anzug | +8 %/Stufe seitliche Geschwindigkeit, direkteres Handling |
| Energiezellen | Anzug | +15 %/Stufe Power-up-Dauer |
| Credit-Magnet | Anzug | Anziehungsradius 1,5–3,75 m |
| Start-Schild | Anzug | Jeder Run startet mit Schild |
| Reparatur-Werkzeug | Station | Reparaturtempo beim Spacewalk |
| Luftschleusen-Katapult | Station | Boost-Start (40 m/Stufe) + längere Spacewalk-Leine |
| Sensor-Array | Station | +12 %/Stufe Power-up-Häufigkeit |
| Bergungsbucht | Station | +15 %/Stufe Schrott-Funde |

Power-ups im Run: **Schild** (absorbiert einen Treffer), **×2 Punkte** (auch Credits), **EMP** (räumt 80 m vor dir frei), **Boost** (+60 % Tempo, rammt Hindernisse weg).

## Roadmap

- [x] Spacewalk-Modus, Stationsmodule, Minispiele, Missionen
- [x] Sound/Musik (CC0)
- [x] App-Icon (Haupt- und Alternativ-Icon)
- [ ] AdMob-SDK einbinden und Anzeigenblöcke anlegen (`docs/Ads.md`)
- [ ] Eigene Bundle-ID statt `com.example.astraescape`
- [ ] Game Center Leaderboard, Daily-Escape-Seed, tägliche Login-Belohnung
- [ ] Kosmetik (Anzüge, Flammen, Spuren), Werbefrei-Kauf (StoreKit 2)
- [ ] `.usdz`-Modelle statt Primitiven
