import Foundation
import UIKit

/// Haptic feedback for alerts and confirmations. Generators are prepared lazily before
/// use so the Taptic Engine responds without latency.
final class HapticsService {
    /// Master switch.
    var isEnabled = true

    private let notification = UINotificationFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let selection = UISelectionFeedbackGenerator()

    init() {}

    /// Feedback for an alert of the given severity:
    /// advisory → light impact, caution → warning pattern, warning → error pattern.
    func alert(_ severity: AlertSeverity) {
        guard isEnabled else { return }
        switch severity {
        case .advisory:
            impact.impactOccurred(intensity: 0.6)
        case .caution:
            notification.notificationOccurred(.warning)
        case .warning:
            notification.notificationOccurred(.error)
        }
    }

    /// A successful action (route saved, waypoint added).
    func success() {
        guard isEnabled else { return }
        notification.notificationOccurred(.success)
    }

    /// A light tick for selection changes.
    func selectionChanged() {
        guard isEnabled else { return }
        selection.selectionChanged()
    }

    /// Call shortly before an expected alert to reduce latency.
    func prepare() {
        notification.prepare()
        impact.prepare()
    }
}
