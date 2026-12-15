import Foundation

/// Severity of an in-flight alert (airspace, obstacle, terrain, traffic, route check).
///
/// Shared by the design system (colours, haptics) and the services (speech priority),
/// so every feature grades alerts the same way.
nonisolated enum AlertSeverity: Int, Codable, CaseIterable, Comparable, Hashable, Sendable {
    /// Information only (e.g. "Entering Brussels FIS sector").
    case advisory
    /// Something needs attention soon (e.g. airspace ahead within the look-ahead time).
    case caution
    /// Immediate action required (e.g. inside restricted airspace, traffic collision risk).
    case warning

    static func < (lhs: AlertSeverity, rhs: AlertSeverity) -> Bool { lhs.rawValue < rhs.rawValue }
}
