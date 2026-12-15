import Foundation
import Observation
import SkyCore

/// Owns the user's `AppSettings` and persists them as JSON in
/// `Application Support/SkyControl/settings.json`.
///
/// Views bind through the app model: `@Environment(AppModel.self) var model`, then in
/// `body` `@Bindable var model = model` and `Toggle("Airspaces", isOn: $model.settings.map.showAirspaces)`.
/// Every change schedules a debounced save; call `flush()` when the app goes to the background.
@Observable
final class SettingsController {
    /// The current settings. Mutating any field schedules a save.
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            scheduleSave()
        }
    }

    /// Message of the last failed save, for diagnostics.
    private(set) var lastSaveError: String?

    /// Where the settings live.
    let fileURL: URL
    /// Debounce interval between the last change and the write.
    @ObservationIgnored var saveDelay: Duration = .milliseconds(600)
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    /// Loads the settings from `fileURL` (defaults when absent or unreadable).
    init(fileURL: URL = SettingsController.defaultFileURL) {
        self.fileURL = fileURL
        self.settings = Self.load(from: fileURL)
    }

    /// `Application Support/SkyControl/settings.json`.
    static var defaultFileURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "SkyControl", directoryHint: .isDirectory)
            .appending(path: "settings.json", directoryHint: .notDirectory)
    }

    // MARK: Convenience

    /// Formatter configured with the pilot's units and the transition altitude.
    var formatter: DisplayFormatter {
        DisplayFormatter(units: settings.units, transitionAltitudeFt: settings.planning.transitionAltitudeFt)
    }

    /// The pilot's unit preferences.
    var units: UnitPreferences { settings.units }

    // MARK: Persistence

    /// Restores factory defaults but keeps the one-time flags (disclaimer, onboarding).
    func resetToDefaults() {
        var fresh = AppSettings()
        fresh.flags = settings.flags
        settings = fresh
    }

    /// Writes pending changes immediately (call on `scenePhase == .background`).
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        save()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let delay = saveDelay
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [.atomic])
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    /// Reads settings from disk. A corrupt file is moved aside (`settings.corrupt.json`)
    /// so it can be inspected, and defaults are returned.
    static func load(from url: URL) -> AppSettings {
        guard let data = try? Data(contentsOf: url) else { return AppSettings() }
        do {
            return try JSONDecoder().decode(AppSettings.self, from: data)
        } catch {
            let backup = url.deletingLastPathComponent().appending(path: "settings.corrupt.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: url, to: backup)
            return AppSettings()
        }
    }
}
