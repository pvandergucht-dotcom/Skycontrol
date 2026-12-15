import Foundation
import SwiftUI
import UIKit
import SkyCore

// MARK: - Layout

/// Pure layout of the vertical airspace profile: an altitude scale that stretches the low
/// levels VFR pilots care about, and lane assignment so overlapping volumes sit side by side.
nonisolated struct AirspaceStackLayout: Sendable {
    /// One airspace volume placed on the diagram.
    nonisolated struct Slab: Identifiable, Sendable, Equatable {
        var id: String
        /// Column index (0-based) so vertically overlapping volumes do not cover each other.
        var lane: Int
        var lowerFt: Double
        /// Clamped to `topFt` for unlimited/very high volumes.
        var upperFt: Double
        var isUnlimited: Bool
    }

    var slabs: [Slab]
    var laneCount: Int
    /// Altitude (ft AMSL) at the top of the diagram.
    var topFt: Double

    /// Exponent of the power scale. Below 1 it expands the bottom of the diagram.
    static let scaleExponent = 0.65
    /// Tick candidates in feet; the 500 ft offsets match Belgian VFR levels and limits.
    static let tickCandidates: [Double] = [0, 500, 1000, 1500, 2000, 2500, 3000, 3500, 4500, 5500, 6500, 7500,
                                           9500, 12_500, 14_500, 19_500, 24_500, 29_500, 45_500, 66_000]

    /// - Parameters:
    ///   - groundElevationFt: terrain under the point, used for GND/AGL limits.
    ///   - qnh: actual QNH to convert flight levels (standard when `nil`).
    init(airspaces: [Airspace], groundElevationFt: Double? = nil, qnh: Double? = nil) {
        var entries: [(id: String, lower: Double, upper: Double, unlimited: Bool)] = []
        var highestFinite = 0.0
        var hasUnlimited = false
        for airspace in airspaces {
            let lower = max(0, airspace.lower.altitudeFt(groundElevationFt: groundElevationFt, qnh: qnh))
            let upper = airspace.upper.altitudeFt(groundElevationFt: groundElevationFt, qnh: qnh)
            let unlimited = !upper.isFinite
            hasUnlimited = hasUnlimited || unlimited
            highestFinite = max(highestFinite, lower)
            if !unlimited { highestFinite = max(highestFinite, upper) }
            entries.append((id: airspace.id, lower: lower, upper: upper, unlimited: unlimited))
        }

        var top = max(3000, highestFinite + (hasUnlimited ? 1500 : 500))
        top = min(top, 66_000)
        top = (top / 1000).rounded(.up) * 1000

        entries.sort { lhs, rhs in
            lhs.lower != rhs.lower ? lhs.lower < rhs.lower : lhs.upper < rhs.upper
        }
        var laneTops: [Double] = []
        var placed: [Slab] = []
        for entry in entries {
            let upper = max(min(entry.upper, top), entry.lower)
            let lane: Int
            if let free = laneTops.firstIndex(where: { $0 <= entry.lower }) {
                lane = free
                laneTops[free] = upper
            } else {
                lane = laneTops.count
                laneTops.append(upper)
            }
            placed.append(Slab(id: entry.id, lane: lane, lowerFt: entry.lower, upperFt: upper,
                               isUnlimited: entry.unlimited))
        }
        slabs = placed
        laneCount = max(1, laneTops.count)
        topFt = top
    }

    /// 0 at the ground, 1 at `topFt`.
    func fraction(forAltitudeFt altitudeFt: Double) -> Double {
        guard topFt > 0 else { return 0 }
        let clamped = min(max(altitudeFt, 0), topFt)
        return pow(clamped / topFt, Self.scaleExponent)
    }

    /// Axis ticks that fit `plotHeight` points with at least `minimumSpacing` between labels.
    func ticks(plotHeight: Double, minimumSpacing: Double = 16) -> [Double] {
        var result: [Double] = []
        var lastPosition = -Double.infinity
        for tick in Self.tickCandidates where tick <= topFt {
            let position = fraction(forAltitudeFt: tick) * plotHeight
            if position - lastPosition >= minimumSpacing {
                result.append(tick)
                lastPosition = position
            }
        }
        return result
    }
}

// MARK: - Stack view

/// "What's here?": every airspace overhead a point, bottom-up, with a vertical profile.
/// Tapping a volume (in the profile or the list) toggles its highlight on the map.
struct AirspaceStackView: View {
    var airspaces: [Airspace]
    var coordinate: Coordinate?
    var formatter: DisplayFormatter
    var isNight: Bool
    var militaryCTRsActive: Bool
    var currentAltitudeFt: Double?
    var groundElevationFt: Double?
    @Binding var highlightedIDs: Set<String>

    init(airspaces: [Airspace], coordinate: Coordinate? = nil, formatter: DisplayFormatter,
         isNight: Bool = false, militaryCTRsActive: Bool = true, currentAltitudeFt: Double? = nil,
         groundElevationFt: Double? = nil, highlightedIDs: Binding<Set<String>>) {
        self.airspaces = airspaces
        self.coordinate = coordinate
        self.formatter = formatter
        self.isNight = isNight
        self.militaryCTRsActive = militaryCTRsActive
        self.currentAltitudeFt = currentAltitudeFt
        self.groundElevationFt = groundElevationFt
        self._highlightedIDs = highlightedIDs
    }

    /// Unique by id, sorted by lower then upper limit.
    private var sortedAirspaces: [Airspace] {
        var seen = Set<String>()
        let unique = airspaces.filter { seen.insert($0.id).inserted }
        return unique.sorted { lhs, rhs in
            let lhsLower = lhs.lower.altitudeFt(groundElevationFt: groundElevationFt)
            let rhsLower = rhs.lower.altitudeFt(groundElevationFt: groundElevationFt)
            if lhsLower != rhsLower { return lhsLower < rhsLower }
            return lhs.upper.altitudeFt(groundElevationFt: groundElevationFt)
                < rhs.upper.altitudeFt(groundElevationFt: groundElevationFt)
        }
    }

    var body: some View {
        let items = sortedAirspaces
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(count: items.count)
                if items.isEmpty {
                    EmptyStateView(String(localized: "No charted airspace"),
                                   systemImage: "square.stack.3d.up.slash",
                                   message: String(localized: "Uncontrolled (class G) airspace from the surface, as far as the loaded data shows."))
                } else {
                    SectionCard(String(localized: "Vertical profile"), systemImage: "square.stack.3d.up") {
                        AirspaceProfileDiagram(airspaces: items,
                                               layout: AirspaceStackLayout(airspaces: items,
                                                                           groundElevationFt: groundElevationFt),
                                               formatter: formatter, isNight: isNight,
                                               currentAltitudeFt: currentAltitudeFt,
                                               highlightedIDs: highlightedIDs,
                                               onToggle: toggle)
                            .frame(height: 260)
                    }
                    ForEach(items) { airspace in
                        AirspaceStackRow(airspace: airspace, formatter: formatter,
                                         isHighlighted: highlightedIDs.contains(airspace.id),
                                         isMilitaryOff: airspace.type == .militaryCTR && !militaryCTRsActive) {
                            toggle(airspace.id)
                        }
                    }
                }
            }
            .padding()
        }
    }

    private func header(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("What's here?")
                .font(.title3.bold())
            if let coordinate {
                Text(CoordinateFormat.format(coordinate, style: .degreesMinutesSeconds))
                    .font(.aviationCodeSmall)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if count > 0 {
                Text("^[\(count) airspace](inflect: true) from the surface up")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func toggle(_ id: String) {
        if highlightedIDs.contains(id) {
            highlightedIDs.remove(id)
        } else {
            highlightedIDs.insert(id)
        }
    }
}

// MARK: - Profile diagram

/// Side view of the stack: altitude axis on the left (feet below the transition altitude,
/// flight levels above), one slab per volume, and the ownship altitude when known.
private struct AirspaceProfileDiagram: View {
    var airspaces: [Airspace]
    var layout: AirspaceStackLayout
    var formatter: DisplayFormatter
    var isNight: Bool
    var currentAltitudeFt: Double?
    var highlightedIDs: Set<String>
    var onToggle: (String) -> Void

    private let axisWidth: CGFloat = 54
    private let verticalInset: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            let plotHeight = max(proxy.size.height - verticalInset * 2, 1)
            let plotWidth = max(proxy.size.width - axisWidth - 4, 1)
            let laneWidth = plotWidth / CGFloat(layout.laneCount)
            let byID = Dictionary(airspaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

            ZStack(alignment: .topLeading) {
                ForEach(layout.ticks(plotHeight: Double(plotHeight)), id: \.self) { tick in
                    let y = yPosition(tick, plotHeight: plotHeight)
                    Rectangle()
                        .fill(Color.secondary.opacity(0.25))
                        .frame(width: plotWidth, height: 0.5)
                        .position(x: axisWidth + 4 + plotWidth / 2, y: y)
                    Text(tickLabel(tick))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: axisWidth - 6, alignment: .trailing)
                        .position(x: (axisWidth - 6) / 2, y: y)
                }

                ForEach(layout.slabs) { slab in
                    if let airspace = byID[slab.id] {
                        let top = yPosition(slab.upperFt, plotHeight: plotHeight)
                        let bottom = yPosition(slab.lowerFt, plotHeight: plotHeight)
                        let height = max(bottom - top, 6)
                        slabView(airspace: airspace, slab: slab, width: max(laneWidth - 3, 4), height: height)
                            .position(x: axisWidth + 4 + laneWidth * CGFloat(slab.lane) + laneWidth / 2,
                                      y: top + height / 2)
                    }
                }

                if let altitude = currentAltitudeFt, altitude.isFinite {
                    let y = yPosition(altitude, plotHeight: plotHeight)
                    Rectangle()
                        .fill(Palette.ownship)
                        .frame(width: plotWidth, height: 2)
                        .position(x: axisWidth + 4 + plotWidth / 2, y: y)
                        .accessibilityLabel(Text("Current altitude \(formatter.altitudeOrFlightLevel(ft: altitude))"))
                    Image(systemName: "airplane")
                        .font(.caption)
                        .foregroundStyle(Palette.ownship)
                        .position(x: axisWidth + 4 + plotWidth - 8, y: y - 9)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func yPosition(_ altitudeFt: Double, plotHeight: CGFloat) -> CGFloat {
        verticalInset + plotHeight * CGFloat(1 - layout.fraction(forAltitudeFt: altitudeFt))
    }

    private func tickLabel(_ tick: Double) -> String {
        tick <= 0 ? "GND" : formatter.altitudeOrFlightLevel(ft: tick)
    }

    private func slabView(airspace: Airspace, slab: AirspaceStackLayout.Slab, width: CGFloat, height: CGFloat) -> some View {
        let highlighted = highlightedIDs.contains(airspace.id)
        let style = Palette.airspaceStyle(for: airspace, night: isNight, highlighted: highlighted)
        let color = style.isVisible ? style.color : Color.gray
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return Button {
            onToggle(airspace.id)
        } label: {
            shape
                .fill(color.opacity(highlighted ? 0.45 : 0.2))
                .overlay(
                    shape.strokeBorder(color, style: StrokeStyle(lineWidth: highlighted ? 2 : 1,
                                                                 dash: style.dashPattern == nil ? [] : [4, 3]))
                )
                .overlay(alignment: .topLeading) {
                    if height >= 14 {
                        Text(slab.isUnlimited ? "\(airspace.name) ↑" : airspace.name)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(height >= 30 ? 2 : 1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 2)
                    }
                }
                .frame(width: width, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(airspace.title), \(formatter.verticalBand(lower: airspace.lower, upper: airspace.upper))"))
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }
}

// MARK: - Row

/// One airspace in the list: badges, name, limits, activation, frequencies and source.
private struct AirspaceStackRow: View {
    var airspace: Airspace
    var formatter: DisplayFormatter
    var isHighlighted: Bool
    var isMilitaryOff: Bool
    var onToggle: () -> Void

    private var badgeText: String {
        airspace.airspaceClass == .unclassified
            ? airspace.type.shortLabel
            : "\(airspace.type.shortLabel) \(airspace.airspaceClass.rawValue)"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            StatusBadge(text: badgeText,
                                        color: Palette.airspaceBadgeColor(type: airspace.type,
                                                                          airspaceClass: airspace.airspaceClass))
                            if isMilitaryOff {
                                StatusBadge(text: String(localized: "MIL OFF"), color: Color.secondary, filled: false)
                            }
                            if airspace.activation.needsActivationCheck {
                                StatusBadge(text: airspace.activation.kind.displayName, color: Palette.caution, filled: false)
                            }
                        }
                        Text(airspace.name)
                            .font(.headline)
                            .multilineTextAlignment(.leading)
                        Text(MapLayersSheet.typeName(airspace.type))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    AltitudeLimitsLabel(lower: airspace.lower, upper: airspace.upper, formatter: formatter)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(isHighlighted ? "Removes the highlight on the map" : "Highlights this airspace on the map"))

            if let schedule = airspace.activation.schedule, !schedule.isEmpty {
                Label(schedule, systemImage: "clock")
                    .font(.footnote)
            }
            if !airspace.frequencies.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(airspace.frequencies.enumerated()), id: \.offset) { _, frequency in
                        FrequencyLabel(frequency)
                    }
                }
            }
            if let remarks = airspace.remarks, !remarks.isEmpty {
                Text(remarks)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let source = airspace.source, !source.isEmpty {
                Text("Source: \(source)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(isHighlighted ? Color.accentColor.opacity(0.15) : Color(uiColor: .secondarySystemBackground)))
        .overlay(shape.strokeBorder(isHighlighted ? Color.accentColor : Color.clear, lineWidth: 1.5))
    }
}
