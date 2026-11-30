# Ideen für Retention und Werbeeinnahmen

Grundsatz: **Werbung als freiwilliger, fairer Tausch** („Schau 30 s → spürbarer Vorteil“) bringt langfristig mehr
als aufdringliche Pflichtwerbung. Rewarded Ads haben den höchsten eCPM und schaden der Bindung kaum;
Interstitials sparsam (Frequenzlimit steht bereits).

## Bereits umgesetzt / in Arbeit

- Knappe Wirtschaft: ~100–150 Credits pro typischem Run, Upgrades bis Stufe 10 (Langzeitziele)
- Weiterfliegen per Werbung (1× pro Run), Credits verdoppeln, Gratis-Stufe / Credit-Zuschuss im Shop mit Tageslimits
- Stationsmodule mit passiver Produktion (Lager voll nach 8–12 h → Grund zum täglichen Öffnen), Spacewalks
  mit Tageslimit, Minispiele mit täglicher Belohnung

## Retention – Vorschläge (nach erwartetem Nutzen sortiert)

| # | Idee | Warum es wirkt | Werbe-Hook | Aufwand |
|---|---|---|---|---|
| 1 | **Tägliche Belohnung mit Serie** (Tag 1–7, Tag 7 = Schrott-Paket/Kosmetik) | Gewohnheit; Abbruch der Serie schmerzt | Belohnung ×2; verpassten Tag „retten“ | klein |
| 2 | **Tägliche & wöchentliche Missionen** („Fliege 3 km ohne Schild“, „Sammle 50 Credits“) | Klare Kurzziele, Abwechslung | Mission neu würfeln; Belohnung ×2 | mittel |
| 3 | **Daily Escape**: fester Seed für alle, eigene Bestenliste | Fairer Wettbewerb, Gesprächsstoff | Zweiter Versuch per Werbung | klein (Seed existiert) |
| 4 | **Game Center-Bestenlisten & Erfolge** | Sozialer Vergleich, kostenlos von Apple | – | klein |
| 5 | **Kosmetik**: Anzug-Farben, Jetpack-Flammen, Helmvisiere, Spuren | Sammeltrieb, Identität | Kosmetik-Truhe per Werbung (Tageslimit) | mittel |
| 6 | **Stations-Story in Kapiteln**: Funksprüche, Logbücher, Reparatur-Meilensteine bis zur Flucht | Neugier, Fortschrittsgefühl | – | mittel |
| 7 | **Push-Benachrichtigungen** (opt-in): „Hydroponik-Lager voll“, „Neue Daily Escape“ | Holt Spieler gezielt zurück | – | klein |
| 8 | **Ereignisse am Wochenende**: Meteoritenschauer (doppelter Schrott), Sonnensturm (mehr Power-ups) | Termine, FOMO | Event-Bonus ×2 | mittel |
| 9 | **Season-/Expeditions-Pass** (gratis + Premium-Spur) | Langfristige Ziele über Wochen | Fortschrittsboost per Werbung | groß |
| 10 | **Freunde & Geister-Runs**: gegen den Geist eines Freundes fliegen | Sozial, wiederholbar | – | groß |

## Werbeeinnahmen – Vorschläge

- **Belohnte Truhe im Hub** (1× alle 4 h): zufällige Credits/Schrott/Kosmetik – hoher Rewarded-Anteil, freiwillig
- **Boost vor dem Start**: „Starte mit Schild / Magnet / 300 m Katapult“ per Werbung (pro Run, Tageslimit)
- **Werbung statt Wartezeit** bei Modulbau/-ausbau (`moduleSpeedup` vorbereitet)
- **Rewarded-Multiplikator nach Rekord**: „Neuer Rekord! Credits ×3 per Werbung“ (seltener, wertvoller Moment)
- **Werbefrei-Kauf** (3,99 €) + **Starterpaket** (einmalig, z. B. 1,99 € für Credits + Kosmetik) – zahlende Spieler
  sind oft keine Werbeseher, beides ergänzt sich
- **Mediation** (später): AdMob-Mediation mit AppLovin/Unity/ironSource erhöht die Füllrate und den eCPM
- **Interstitial-Disziplin**: nie während des Spiels, nie direkt nach einer Rewarded-Werbung, nicht in den ersten
  2–3 Sitzungen eines neuen Spielers (schützt die Day-1-Retention)

## Kennzahlen zum Beobachten

Day-1/7/30-Retention, Sitzungen pro Tag, Rewarded-Views pro täglich aktivem Nutzer (Ziel 2–4),
Opt-in-Rate je Platzierung, ARPDAU, Abbruchpunkte (welcher Run/welches Upgrade). Für Analysen eignen sich
z. B. Firebase Analytics oder TelemetryDeck (datenschutzfreundlich).
