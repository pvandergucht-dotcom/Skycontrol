import SwiftUI

/// Type scale of SkyControl. All styles are based on Dynamic Type text styles so they
/// scale with the user's text size; instrument values use monospaced digits so numbers
/// do not jitter as they change.
extension Font {
    /// Large instrument value ("124").
    static let instrumentValue = Font.system(.title2, design: .rounded, weight: .semibold).monospacedDigit()
    /// Compact instrument value for dense strips.
    static let instrumentValueCompact = Font.system(.title3, design: .rounded, weight: .semibold).monospacedDigit()
    /// Instrument unit ("kt").
    static let instrumentUnit = Font.system(.caption, design: .rounded, weight: .medium)
    /// Instrument caption ("GS").
    static let instrumentTitle = Font.system(.caption2, design: .default, weight: .semibold)
    /// Monospaced aviation codes and frequencies ("EBAW", "118.705").
    static let aviationCode = Font.system(.body, design: .monospaced, weight: .semibold)
    /// Small monospaced codes in badges.
    static let aviationCodeSmall = Font.system(.caption, design: .monospaced, weight: .semibold)
    /// Section header inside cards.
    static let cardTitle = Font.system(.headline, design: .default, weight: .semibold)
}

extension View {
    /// Monospaced digits for any changing number.
    func instrumentDigits() -> some View { monospacedDigit() }
}
