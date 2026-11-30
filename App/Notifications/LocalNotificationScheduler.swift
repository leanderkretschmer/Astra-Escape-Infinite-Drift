import AstraCore
import Foundation
import UserNotifications

/// Lokale Push-Benachrichtigungen, solange die App im Hintergrund ist.
///
/// Beim Wechsel in den Hintergrund werden alle bekannten Zeitpunkte geplant (vorhergesagte
/// Notfälle, Lager voll, Bau fertig, neue Missionen); beim Zurückkehren werden die geplanten
/// Benachrichtigungen entfernt (im Spiel übernehmen die Banner). Jede Kategorie wird über
/// `NotificationPreferences.allows(_:push:)` geprüft.
@MainActor
enum LocalNotificationScheduler {
    private static let prefix = "astra."

    /// App geht in den Hintergrund: Benachrichtigungen neu planen.
    static func scheduleForBackground(station: StationManager) async {
        let preferences = NotificationPreferences.shared
        await preferences.refreshAuthorization()
        let center = UNUserNotificationCenter.current()
        await removePending(center)
        station.refresh()
        let now = Date()
        var requests: [UNNotificationRequest] = []

        if preferences.allows(.stationEvents, push: true) {
            for incident in station.incidentForecast(limit: 3) where incident.startedAt > now {
                requests.append(request(id: "incident.\(incident.id)", title: incident.kind.title,
                                        body: incident.message, at: incident.startedAt, critical: incident.kind == .hullBreach))
            }
        }
        if preferences.allows(.productionFull, push: true) {
            for id in StationModuleID.allCases {
                guard let date = station.storageFullDate(id), date > now else { continue }
                let title = StationCatalog.definition(id).title
                requests.append(request(id: "full.\(id.rawValue)", title: "Lager voll",
                                        body: "\(title): Das Lager ist voll – jetzt einsammeln.", at: date))
            }
        }
        if preferences.allows(.constructionDone, push: true), let job = station.construction, job.finishesAt > now {
            let title = StationCatalog.definition(job.module).title
            requests.append(request(id: "construction", title: "Bau abgeschlossen",
                                    body: "\(title) ist fertig ausgebaut (Stufe \(job.targetLevel)).", at: job.finishesAt))
        }
        if preferences.allows(.dailyMissions, push: true) {
            requests.append(request(id: "daily", title: "Neue Missionen",
                                    body: "Neue Tagesmissionen, Minispiele und Spacewalks warten auf Astra-7.",
                                    at: station.nextDayStart.addingTimeInterval(8 * 3600)))
        }
        for request in requests {
            try? await center.add(request)
        }
    }

    /// App ist wieder aktiv: geplante Benachrichtigungen verwerfen (Banner übernehmen).
    static func syncOnForeground(station: StationManager) async {
        let center = UNUserNotificationCenter.current()
        await removePending(center)
        center.removeAllDeliveredNotifications()
        station.refresh()
        await NotificationPreferences.shared.refreshAuthorization()
    }

    private static func removePending(_ center: UNUserNotificationCenter) async {
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    private static func request(id: String, title: String, body: String, at date: Date,
                                critical: Bool = false) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = critical ? .timeSensitive : .active
        content.threadIdentifier = "astra.station"
        let interval = max(1, date.timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        return UNNotificationRequest(identifier: prefix + id, content: content, trigger: trigger)
    }
}
