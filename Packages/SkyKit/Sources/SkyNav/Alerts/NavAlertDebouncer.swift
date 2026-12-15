import Foundation
import SkyCore

/// An alert that can be debounced by `NavAlertDebouncer`.
protocol NavDebounceableAlert: Sendable {
    /// Identity across updates (one alert per key).
    var debounceKey: String { get }
    var level: NavAlertLevel { get set }
    var isAcknowledged: Bool { get set }
}

/// Hysteresis for alert lists so they do not flap:
///
/// * a new alert below `.warning` must persist for `raiseDelay` before it is shown
///   (warnings are shown immediately);
/// * a level increase is applied immediately, a decrease only after it has persisted
///   for `downgradeDelay`;
/// * an alert that is no longer detected stays shown for `clearDelay`;
/// * an alert is announced (returned in `newAlerts`) when it becomes visible or escalates
///   above the highest level already announced or acknowledged.
struct NavAlertDebouncer<Alert: NavDebounceableAlert>: Sendable {
    struct Entry: Sendable {
        var alert: Alert
        var displayedLevel: NavAlertLevel
        var firstSeen: Date
        var lastSeen: Date
        var lowerSince: Date?
        var visible: Bool
        var announcedLevel: NavAlertLevel?
        var acknowledgedLevel: NavAlertLevel?
    }

    var clearDelay: TimeInterval
    var downgradeDelay: TimeInterval
    var raiseDelay: TimeInterval
    private(set) var entries: [String: Entry] = [:]

    init(clearDelay: TimeInterval, downgradeDelay: TimeInterval, raiseDelay: TimeInterval) {
        self.clearDelay = clearDelay
        self.downgradeDelay = downgradeDelay
        self.raiseDelay = raiseDelay
    }

    /// Visible alerts (unsorted), newly announced alerts and the keys of cleared alerts.
    mutating func update(detected: [Alert], now: Date) -> (visible: [Alert], new: [Alert], cleared: [String]) {
        var newAlerts: [Alert] = []
        var seen = Set<String>()
        for incoming in detected {
            let key = incoming.debounceKey
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            var entry: Entry
            if var e = entries[key] {
                e.lastSeen = max(e.lastSeen, now)
                if incoming.level > e.displayedLevel {
                    e.displayedLevel = incoming.level
                    e.lowerSince = nil
                } else if incoming.level < e.displayedLevel {
                    let since = e.lowerSince ?? now
                    if now.timeIntervalSince(since) >= downgradeDelay {
                        e.displayedLevel = incoming.level
                        e.lowerSince = nil
                    } else {
                        e.lowerSince = since
                    }
                } else {
                    e.lowerSince = nil
                }
                e.alert = incoming
                entry = e
            } else {
                entry = Entry(alert: incoming, displayedLevel: incoming.level, firstSeen: now, lastSeen: now,
                              lowerSince: nil, visible: false, announcedLevel: nil, acknowledgedLevel: nil)
            }
            if !entry.visible,
               entry.displayedLevel == .warning || now.timeIntervalSince(entry.firstSeen) >= raiseDelay {
                entry.visible = true
            }
            if entry.visible {
                let announced = max(entry.announcedLevel?.rawValue ?? -1, entry.acknowledgedLevel?.rawValue ?? -1)
                if entry.displayedLevel.rawValue > announced {
                    entry.announcedLevel = entry.displayedLevel
                    newAlerts.append(present(entry))
                }
            }
            entries[key] = entry
        }
        var cleared: [String] = []
        for (key, entry) in entries where !seen.contains(key) {
            if now.timeIntervalSince(entry.lastSeen) >= clearDelay {
                entries[key] = nil
                if entry.visible { cleared.append(key) }
            }
        }
        cleared.sort()
        let visible = entries.values.filter(\.visible).map(present)
        return (visible, newAlerts, cleared)
    }

    mutating func acknowledge(_ key: String) {
        guard var e = entries[key] else { return }
        e.acknowledgedLevel = max(e.acknowledgedLevel ?? .advisory, e.displayedLevel)
        entries[key] = e
    }

    mutating func acknowledgeAll() {
        for key in entries.keys { acknowledge(key) }
    }

    mutating func remove(_ key: String) { entries[key] = nil }

    mutating func removeAll() { entries.removeAll() }

    func visibleAlerts() -> [Alert] { entries.values.filter(\.visible).map(present) }

    private func present(_ e: Entry) -> Alert {
        var a = e.alert
        a.level = e.displayedLevel
        a.isAcknowledged = (e.acknowledgedLevel.map { $0 >= e.displayedLevel }) ?? false
        return a
    }
}
