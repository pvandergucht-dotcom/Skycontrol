import SkyCore
import SwiftUI
import UIKit

/// Compact layers menu for toolbars: base layer picker plus the most used toggles.
/// The full set lives in `MapLayersSheet`.
struct MapLayersMenu: View {
    @Binding var map: MapSettings
    /// Opens the full layers sheet.
    var onShowAll: (() -> Void)?

    var body: some View {
        Menu {
            Picker("Base map", selection: $map.baseLayer) {
                ForEach(MapBaseLayer.allCases) { layer in
                    Label(layer.title, systemImage: layer.systemImage).tag(layer)
                }
            }
            Divider()
            Toggle("Airspace", isOn: $map.showAirspaces)
            Toggle("Aerodromes", isOn: $map.showAirports)
            Toggle("Navaids", isOn: $map.showNavaids)
            Toggle("Reporting points", isOn: $map.showReportingPoints)
            Toggle("Obstacles", isOn: $map.showObstacles)
            Toggle("Rain radar", isOn: $map.showRainRadar)
            Toggle("NOTAM areas", isOn: $map.showNOTAMAreas)
            if let onShowAll {
                Divider()
                Button("All Layers…", systemImage: "slider.horizontal.3", action: onShowAll)
            }
        } label: {
            Image(systemName: "square.3.layers.3d")
                .accessibilityLabel(Text("Map layers"))
        }
    }
}

/// Full map layer and display settings, bound to `AppSettings.map`.
struct MapLayersSheet: View {
    @Binding var map: MapSettings
    @Environment(\.dismiss) private var dismiss

    /// Airspace types offered in the "hidden types" section.
    private let filterableTypes: [AirspaceType] = [
        .ctr, .militaryCTR, .tma, .cta, .atz, .matz, .rmz, .tmz, .restricted, .danger, .prohibited,
        .tra, .tsa, .cba, .lowFlyingArea, .glidingSector, .parachuting, .fisSector, .fir, .uir, .airway, .other,
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Base map") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                        ForEach(MapBaseLayer.allCases) { layer in
                            baseLayerCard(layer)
                        }
                    }
                    .padding(.vertical, 4)
                    if let attribution = map.baseLayer.attribution {
                        Text(attribution).font(.caption2).foregroundStyle(.secondary)
                    }
                }

                Section("Aeronautical") {
                    Toggle("Airspace", isOn: $map.showAirspaces)
                    Toggle("Aerodromes", isOn: $map.showAirports)
                    Toggle("ULM and glider sites", isOn: $map.showULMAndGliderSites)
                        .disabled(!map.showAirports)
                    Toggle("Heliports", isOn: $map.showHeliports)
                        .disabled(!map.showAirports)
                    Toggle("Navaids", isOn: $map.showNavaids)
                    Toggle("Visual reporting points", isOn: $map.showReportingPoints)
                    Toggle("Obstacles", isOn: $map.showObstacles)
                    Toggle("My waypoints", isOn: $map.showUserWaypoints)
                    Toggle("Extended runway centre-lines", isOn: $map.showRunwayCenterlines)
                }

                Section {
                    Stepper(value: $map.airspaceCeilingFt, in: 1500...19500, step: 500) {
                        LabeledContent("Hide airspace starting above") {
                            Text(DisplayFormatter().altitudeOrFlightLevel(ft: map.airspaceCeilingFt))
                                .monospacedDigit()
                        }
                    }
                    NavigationLink("Hidden airspace types") {
                        hiddenTypesList
                    }
                } header: {
                    Text("Airspace filter")
                } footer: {
                    Text("Class G airspace is never drawn. Hidden airspace still appears in “What’s here?”.")
                }

                Section("Weather and NOTAMs") {
                    Toggle("Rain radar", isOn: $map.showRainRadar)
                    Toggle("METAR flight categories", isOn: $map.showMETARDots)
                    Toggle("NOTAM areas", isOn: $map.showNOTAMAreas)
                }

                Section("In flight") {
                    Picker("Track vector", selection: $map.trackVectorMinutes) {
                        ForEach(MapSettings.trackVectorOptions, id: \.self) { minutes in
                            Text(minutes == 0 ? String(localized: "Off") : String(localized: "\(minutes) min")).tag(minutes)
                        }
                    }
                    Toggle("Range rings", isOn: $map.showRangeRings)
                    Toggle("Glide range", isOn: $map.showGlideRange)
                }

                Section("Display") {
                    Picker("Orientation", selection: $map.orientation) {
                        ForEach(MapOrientation.allCases) { orientation in
                            Text(orientation.title).tag(orientation)
                        }
                    }
                    Picker("Night mode", selection: $map.nightMode) {
                        ForEach(NightModeSetting.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("Label size") {
                            Text(map.labelScale, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit()
                        }
                        Slider(value: $map.labelScale, in: 0.8...1.6, step: 0.1)
                    }
                }
            }
            .navigationTitle("Map Layers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func baseLayerCard(_ layer: MapBaseLayer) -> some View {
        let selected = map.baseLayer == layer
        return Button {
            map.baseLayer = layer
        } label: {
            VStack(spacing: 6) {
                Image(systemName: layer.systemImage)
                    .font(.title2)
                    .frame(maxWidth: .infinity, minHeight: 44)
                Text(layer.title)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.15) : Color(uiColor: .tertiarySystemFill)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var hiddenTypesList: some View {
        List(filterableTypes, id: \.self) { type in
            Toggle(isOn: Binding(
                get: { !map.hiddenAirspaceTypes.contains(type) },
                set: { visible in
                    if visible { map.hiddenAirspaceTypes.remove(type) } else { map.hiddenAirspaceTypes.insert(type) }
                })) {
                HStack {
                    StatusBadge(text: type.shortLabel, color: Palette.airspaceBadgeColor(type: type, airspaceClass: .d))
                    Text(Self.typeName(type))
                }
            }
        }
        .navigationTitle("Airspace Types")
    }

    /// Long name of an airspace type.
    static func typeName(_ type: AirspaceType) -> String {
        switch type {
        case .ctr: return String(localized: "Control zone")
        case .militaryCTR: return String(localized: "Military control zone")
        case .tma: return String(localized: "Terminal control area")
        case .cta: return String(localized: "Control area")
        case .atz: return String(localized: "Aerodrome traffic zone")
        case .matz: return String(localized: "Military aerodrome traffic zone")
        case .rmz: return String(localized: "Radio mandatory zone")
        case .tmz: return String(localized: "Transponder mandatory zone")
        case .restricted: return String(localized: "Restricted area")
        case .danger: return String(localized: "Danger area")
        case .prohibited: return String(localized: "Prohibited area")
        case .tra: return String(localized: "Temporary reserved area")
        case .tsa: return String(localized: "Temporary segregated area")
        case .cba: return String(localized: "Cross-border area")
        case .lowFlyingArea: return String(localized: "Low-flying area")
        case .glidingSector: return String(localized: "Gliding sector")
        case .parachuting: return String(localized: "Parachuting area")
        case .fisSector: return String(localized: "FIS sector")
        case .fir: return String(localized: "Flight information region")
        case .uir: return String(localized: "Upper information region")
        case .airway: return String(localized: "Airway")
        case .notam: return String(localized: "NOTAM area")
        case .other: return String(localized: "Other")
        }
    }
}
