import AVFoundation
import Foundation
import Observation

/// Spoken alerts ("Airspace ahead, two minutes: Brussels CTR, class C").
///
/// Uses a `.playback` / `.voicePrompt` audio session that ducks other audio (music,
/// another navigation app) and interrupts spoken audio (podcasts), and releases it with
/// `.notifyOthersOnDeactivation` when the queue is empty. Identical phrases spoken
/// within `deduplicationInterval` are dropped so a lingering condition does not nag.
@Observable
final class SpeechService: NSObject {
    /// Urgency of an utterance.
    nonisolated enum Priority: Int, Comparable, Sendable {
        /// Queued after whatever is being said.
        case normal
        /// Interrupts the current utterance (warnings).
        case high

        static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Master switch (bound to `AppSettings.alerts.spokenAlerts`).
    var isEnabled = true
    /// When false, English is always used (`AppSettings.alerts.voiceFollowsAppLanguage`).
    var followsAppLanguage = true
    /// Identical phrases are not repeated within this interval, seconds.
    var deduplicationInterval: TimeInterval = 20
    /// Speech rate (AVSpeechUtterance rate).
    var rate: Float = AVSpeechUtteranceDefaultSpeechRate
    /// True while something is being spoken.
    private(set) var isSpeaking = false

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var recentlySpoken: [String: Date] = [:]
    @ObservationIgnored private var sessionActive = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Speaks `text` unless disabled or said within the de-duplication interval.
    /// - Returns: whether the text was queued.
    @discardableResult
    func speak(_ text: String, priority: Priority = .normal) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !trimmed.isEmpty else { return false }
        let now = Date()
        recentlySpoken = recentlySpoken.filter { now.timeIntervalSince($0.value) < deduplicationInterval }
        if recentlySpoken[trimmed] != nil { return false }
        recentlySpoken[trimmed] = now

        activateSession()
        if priority == .high, synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .word)
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = Self.voice(followingAppLanguage: followsAppLanguage)
        utterance.rate = rate
        utterance.prefersAssistiveTechnologySettings = true
        synthesizer.speak(utterance)
        isSpeaking = true
        return true
    }

    /// Stops speaking immediately and releases the audio session.
    func stopAll() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        deactivateSession()
    }

    /// Forgets the de-duplication history (e.g. after acknowledging all alerts).
    func resetDeduplication() {
        recentlySpoken.removeAll()
    }

    // MARK: Voices

    /// BCP-47 language for spoken alerts: the app's current localisation (en, nl, fr, de)
    /// mapped to a Belgian/European voice.
    static func speechLanguage(followingAppLanguage: Bool) -> String {
        guard followingAppLanguage else { return "en-GB" }
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        switch language.prefix(2) {
        case "nl": return "nl-BE"
        case "fr": return "fr-BE"
        case "de": return "de-DE"
        default: return "en-GB"
        }
    }

    /// The best available voice for the app language, with fallbacks
    /// (nl-BE → nl-NL, fr-BE → fr-FR, en-GB → en-US).
    static func voice(followingAppLanguage: Bool) -> AVSpeechSynthesisVoice? {
        let preferred = speechLanguage(followingAppLanguage: followingAppLanguage)
        let fallbacks: [String: [String]] = [
            "nl-BE": ["nl-NL"], "fr-BE": ["fr-FR"], "de-DE": ["de-AT"], "en-GB": ["en-US"],
        ]
        for code in [preferred] + (fallbacks[preferred] ?? []) {
            if let voice = AVSpeechSynthesisVoice(language: code) { return voice }
        }
        return AVSpeechSynthesisVoice(language: "en-US")
    }

    // MARK: Audio session

    private func activateSession() {
        guard !sessionActive else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .voicePrompt,
                                    options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)
            sessionActive = true
        } catch {
            sessionActive = false
        }
    }

    private func deactivateSession() {
        guard sessionActive else { return }
        sessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    fileprivate func utteranceEnded() {
        guard !synthesizer.isSpeaking else { return }
        isSpeaking = false
        deactivateSession()
    }
}

extension SpeechService: AVSpeechSynthesizerDelegate {
    // AVSpeechSynthesizer calls its delegate on an arbitrary queue, so the callbacks are
    // nonisolated and hop to the main actor.

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.utteranceEnded()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.utteranceEnded()
        }
    }
}
