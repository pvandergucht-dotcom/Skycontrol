// Linux-only stand-ins for Apple Foundation APIs that swift-corelibs/swift-foundation
// on Linux does not provide. Used ONLY by scripts/app-core-check.sh to typecheck the
// app's platform-independent files; never part of the iOS app.
#if !canImport(Darwin)
import Foundation

extension String {
    /// Stand-in for Apple's `String.LocalizationValue`.
    nonisolated struct LocalizationValue: ExpressibleByStringInterpolation, Sendable {
        nonisolated struct StringInterpolation: StringInterpolationProtocol, Sendable {
            var text = ""
            init(literalCapacity: Int, interpolationCount: Int) {}
            mutating func appendLiteral(_ literal: String) { text += literal }
            mutating func appendInterpolation<T>(_ value: T) { text += String(describing: value) }
            mutating func appendInterpolation<T>(_ value: T, specifier: String) { text += String(describing: value) }
        }
        let text: String
        init(stringLiteral value: String) { text = value }
        init(stringInterpolation: StringInterpolation) { text = stringInterpolation.text }
        init(_ value: String) { text = value }
    }

    /// Stand-in for Apple's `String(localized:)`.
    nonisolated init(localized value: LocalizationValue, table: String? = nil, bundle: Bundle? = nil,
                     locale: Locale = .current, comment: StaticString? = nil) {
        self = value.text
    }

    /// Stand-in for Apple's `String(localized:defaultValue:)`.
    nonisolated init(localized key: StaticString, defaultValue: LocalizationValue, table: String? = nil,
                     bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = defaultValue.text
    }
}

/// Stand-in for Apple's `LocalizedStringResource`.
nonisolated struct LocalizedStringResource: ExpressibleByStringInterpolation, Sendable, Hashable {
    let key: String
    init(stringLiteral value: String) { key = value }
    init(stringInterpolation: String.LocalizationValue.StringInterpolation) { key = stringInterpolation.text }
    init(_ key: String.LocalizationValue, table: String? = nil, comment: StaticString? = nil) { self.key = key.text }
}

extension String {
    nonisolated init(localized resource: LocalizedStringResource) { self = resource.key }
}

extension URL {
    nonisolated static var applicationSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ApplicationSupport")
    }
    nonisolated static var cachesDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Caches")
    }
    nonisolated static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Documents")
    }
}
#endif
