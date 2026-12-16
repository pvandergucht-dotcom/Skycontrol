import Foundation
import SkyCore

/// How current one data layer is: download date, AIRAC cycle, and whether it is outdated.
///
/// Rules (app policy, not regulation):
/// * Layers whose kind follows the AIRAC cycle (openAIP, seed) are **outdated** when the cycle
///   they were valid for — `airacCycle`, or the cycle in force on `downloadedAt` — is older than
///   the cycle in force now. openAIP is maintained continuously rather than per cycle, so this is
///   a reminder to re-download, not a statement that the data changed.
/// * NOTAM layers are outdated when older than `notamMaximumAge` (default 3 h).
/// * User imports without a cycle have `.unknown` status and are never flagged outdated.
/// * Approximate (seed) data is always flagged `needsAttention`.
public struct AviationDataFreshness: Identifiable, Hashable, Sendable {
    /// Overall assessment.
    public enum Status: String, Codable, CaseIterable, Sendable {
        /// Valid for the current AIRAC cycle (or recent enough).
        case current
        /// Older than the current cycle / maximum age.
        case outdated
        /// Unverified seed data with no cycle — not for navigation.
        case approximate
        /// Not enough information to judge.
        case unknown

        public var displayName: String {
            switch self {
            case .current: "Current"
            case .outdated: "Outdated"
            case .approximate: "Approximate — not for navigation"
            case .unknown: "Unknown"
            }
        }
    }

    /// Default maximum age of a NOTAM layer before it is flagged outdated.
    public static let defaultNotamMaximumAge: TimeInterval = 3 * 3600

    public var id: String { layerID }
    public var layerID: String
    public var layerName: String
    public var kind: AviationDataLayer.Kind
    public var isApproximate: Bool
    public var downloadedAt: Date?
    /// Cycle the data is valid for (layer cycle or cycle in force at download), if known.
    public var dataCycle: String?
    /// Cycle in force at the evaluation date.
    public var currentCycle: String
    /// Effective date of the next cycle after the evaluation date.
    public var nextCycleDate: Date
    /// Whole cycles between the data cycle and the current one (0 when current or unknown).
    public var cyclesBehind: Int
    public var status: Status
    /// The evaluation date.
    public var evaluatedAt: Date

    public init(layer: AviationDataLayer, at date: Date = Date(), notamMaximumAge: TimeInterval = defaultNotamMaximumAge) {
        layerID = layer.id
        layerName = layer.name
        kind = layer.kind
        isApproximate = layer.isApproximate
        downloadedAt = layer.downloadedAt
        evaluatedAt = date
        let current = AIRACCycle.current(at: date)
        currentCycle = current.ident
        nextCycleDate = current.expiryDate
        let data = layer.airacCycle.flatMap(AIRACCycle.cycle(ident:)) ?? layer.downloadedAt.map { AIRACCycle.current(at: $0) }
        dataCycle = data?.ident ?? layer.airacCycle
        if let data, data < current {
            cyclesBehind = max(1, Int((current.effectiveDate.timeIntervalSince(data.effectiveDate) / AIRACCycle.cycleLength).rounded()))
        } else {
            cyclesBehind = 0
        }

        if layer.kind == .notam {
            if let d = layer.downloadedAt {
                status = date.timeIntervalSince(d) > notamMaximumAge ? .outdated : .current
            } else {
                status = .unknown
            }
        } else if layer.isApproximate && data == nil {
            status = .approximate
        } else if let data {
            status = data < current ? .outdated : .current
        } else {
            status = .unknown
        }
    }

    /// True when the data is older than the current cycle (or the NOTAM maximum age).
    public var isOutdated: Bool { status == .outdated }

    /// True when the pilot should act: outdated, approximate, or AIRAC data of unknown age.
    public var needsAttention: Bool {
        isOutdated || isApproximate || status == .approximate || (status == .unknown && kind.followsAIRAC)
    }

    /// Age of the download, if known.
    public var age: TimeInterval? { downloadedAt.map { evaluatedAt.timeIntervalSince($0) } }

    /// One-line description, e.g. "AIRAC 2612 · 1 cycle behind (current 2613)".
    public var summary: String {
        switch status {
        case .approximate:
            return "Approximate seed data — not for navigation"
        case .unknown:
            if let downloadedAt { return "Imported \(SkyDataTime.dayString(downloadedAt)) · AIRAC unknown" }
            return "Age unknown"
        case .current, .outdated:
            if kind == .notam {
                let hours = (age ?? 0) / 3600
                return String(format: "Updated %.1f h ago", hours) + (status == .outdated ? " — refresh NOTAMs" : "")
            }
            let cycle = dataCycle.map { "AIRAC \($0)" } ?? "AIRAC unknown"
            if status == .current { return "\(cycle) · current" }
            return "\(cycle) · \(cyclesBehind) cycle\(cyclesBehind == 1 ? "" : "s") behind (current \(currentCycle))"
        }
    }
}
