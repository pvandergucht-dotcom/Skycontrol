import SkyCore
import SwiftUI
import UIKit

// Reusable SwiftUI building blocks. Feature screens compose these instead of styling
// their own, so the whole app has one look (and one night mode).

// MARK: - Instruments

/// Visual emphasis of an instrument value.
enum InstrumentEmphasis: Hashable {
    case normal
    /// Highlighted value (e.g. the next waypoint).
    case highlighted
    case advisory
    case caution
    case warning

    var valueColor: Color {
        switch self {
        case .normal: return .primary
        case .highlighted: return Palette.route
        case .advisory: return Palette.advisory
        case .caution: return Palette.caution
        case .warning: return Palette.warning
        }
    }
}

/// One instrument: a caption ("GS"), a value ("124") and a unit ("kt").
struct InstrumentCell: View {
    var title: String
    var value: String
    var unit: String = ""
    var emphasis: InstrumentEmphasis = .normal
    var compact: Bool = false

    init(title: String, value: String, unit: String = "", emphasis: InstrumentEmphasis = .normal, compact: Bool = false) {
        self.title = title
        self.value = value
        self.unit = unit
        self.emphasis = emphasis
        self.compact = compact
    }

    /// Convenience for a value already split by `DisplayFormatter`.
    init(title: String, value: ValueWithUnit, emphasis: InstrumentEmphasis = .normal, compact: Bool = false) {
        self.init(title: title, value: value.value, unit: value.unit, emphasis: emphasis, compact: compact)
    }

    var body: some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.instrumentTitle)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(compact ? .instrumentValueCompact : .instrumentValue)
                    .foregroundStyle(emphasis.valueColor)
                    .contentTransition(.numericText())
                if !unit.isEmpty {
                    Text(unit)
                        .font(.instrumentUnit)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .frame(minWidth: compact ? 56 : 68)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(title) \(value) \(unit)"))
    }
}

/// A value for `InstrumentStrip`.
struct InstrumentItem: Identifiable, Hashable {
    var id: String
    var title: String
    var value: ValueWithUnit
    var emphasis: InstrumentEmphasis = .normal

    init(id: String, title: String, value: ValueWithUnit, emphasis: InstrumentEmphasis = .normal) {
        self.id = id
        self.title = title
        self.value = value
        self.emphasis = emphasis
    }
}

/// Horizontal instrument strip on glass. Shows every item in one row when they fit,
/// otherwise scrolls horizontally.
struct InstrumentStrip: View {
    var items: [InstrumentItem]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(compact: false)
            row(compact: true)
            ScrollView(.horizontal, showsIndicators: false) {
                row(compact: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .skyGlassCard(cornerRadius: 22)
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: compact ? 4 : 10) {
            ForEach(items) { item in
                InstrumentCell(title: item.title, value: item.value, emphasis: item.emphasis, compact: compact)
                if item.id != items.last?.id {
                    Divider().frame(height: 28)
                }
            }
        }
    }
}

// MARK: - Rows and cards

/// "Key ........ Value" row for detail panels.
struct KeyValueRow: View {
    var key: String
    var value: String
    var monospaced: Bool = false

    init(_ key: String, value: String, monospaced: Bool = false) {
        self.key = key
        self.value = value
        self.monospaced = monospaced
    }

    var body: some View {
        LabeledContent {
            Text(value)
                .font(monospaced ? .aviationCode : .body)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        } label: {
            Text(key).foregroundStyle(.secondary)
        }
    }
}

/// A titled card grouping related content in panels and briefings.
struct SectionCard<Content: View>: View {
    var title: String?
    var systemImage: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, systemImage: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                if let systemImage {
                    Label(title, systemImage: systemImage).font(.cardTitle)
                } else {
                    Text(title).font(.cardTitle)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Small coloured capsule ("CTR D", "PPR", "VFR").
struct StatusBadge: View {
    var text: String
    var color: Color
    var filled: Bool = true

    init(text: String, color: Color, filled: Bool = true) {
        self.text = text
        self.color = color
        self.filled = filled
    }

    var body: some View {
        Text(text)
            .font(.aviationCodeSmall)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(filled ? Color.white : color)
            .background {
                if filled {
                    Capsule().fill(color)
                } else {
                    Capsule().strokeBorder(color, lineWidth: 1.2)
                }
            }
            .accessibilityLabel(Text(text))
    }
}

/// Capsule button with optional icon on glass.
struct PillButton: View {
    var title: String
    var systemImage: String?
    var prominent: Bool = false
    var role: ButtonRole?
    var action: () -> Void

    init(_ title: String, systemImage: String? = nil, prominent: Bool = false, role: ButtonRole? = nil,
         action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.prominent = prominent
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .font(.subheadline.weight(.semibold))
        .skyGlassButtonStyle(prominent: prominent)
    }
}

/// Circular glass icon button used for the map controls.
struct MapControlButton: View {
    var systemImage: String
    /// Spoken label (stored under a different name so it never shadows `View.accessibilityLabel(_:)`).
    var labelText: String
    var isActive: Bool = false
    var size: CGFloat = 46
    var action: () -> Void

    init(systemImage: String, accessibilityLabel: String, isActive: Bool = false, size: CGFloat = 46,
         action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.labelText = accessibilityLabel
        self.isActive = isActive
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                .frame(width: size, height: size)
        }
        .buttonStyle(SkyGlassButtonStyle(shape: Circle(), tint: isActive ? Color.accentColor.opacity(0.18) : nil))
        .accessibilityLabel(Text(labelText))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Aviation labels

/// Vertical limits of an airspace as a stacked label: upper over lower (chart style).
struct AltitudeLimitsLabel: View {
    var lower: VerticalLimit
    var upper: VerticalLimit
    var formatter: DisplayFormatter = DisplayFormatter()
    var axis: Axis = .vertical

    init(lower: VerticalLimit, upper: VerticalLimit, formatter: DisplayFormatter = DisplayFormatter(), axis: Axis = .vertical) {
        self.lower = lower
        self.upper = upper
        self.formatter = formatter
        self.axis = axis
    }

    var body: some View {
        Group {
            if axis == .vertical {
                VStack(alignment: .center, spacing: 0) {
                    Text(formatter.verticalLimit(upper))
                    Rectangle().frame(height: 1).frame(maxWidth: 60)
                    Text(formatter.verticalLimit(lower))
                }
            } else {
                Text(formatter.verticalBand(lower: lower, upper: upper))
            }
        }
        .font(.aviationCodeSmall)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("From \(formatter.verticalLimit(lower)) to \(formatter.verticalLimit(upper))"))
    }
}

/// A radio frequency with its call-sign; long-press to copy the frequency.
struct FrequencyLabel: View {
    var frequency: Frequency
    var showsType: Bool = true

    init(_ frequency: Frequency, showsType: Bool = true) {
        self.frequency = frequency
        self.showsType = showsType
    }

    var body: some View {
        HStack(spacing: 6) {
            if showsType {
                Text(frequency.type.rawValue)
                    .font(.aviationCodeSmall)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, alignment: .leading)
            }
            Text(frequency.formatted)
                .font(.aviationCode)
            if let name = frequency.name {
                Text(name)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                UIPasteboard.general.string = frequency.formatted
            } label: {
                Label("Copy Frequency", systemImage: "doc.on.doc")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Banners and overlays

/// "Approximate data — not for navigation" style banner. Dismissible when `onDismiss` is set.
struct DisclaimerBanner: View {
    var message: String
    var systemImage: String = "exclamationmark.triangle.fill"
    var onDismiss: (() -> Void)?

    init(_ message: String = String(localized: "Approximate data — not for navigation"),
         systemImage: String = "exclamationmark.triangle.fill", onDismiss: (() -> Void)? = nil) {
        self.message = message
        self.systemImage = systemImage
        self.onDismiss = onDismiss
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(Palette.caution)
            Text(message)
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
            if let onDismiss {
                Spacer(minLength: 4)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Dismiss"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .skyGlassCapsule(tint: Palette.caution.opacity(0.15))
    }
}

/// Full-area progress overlay.
struct LoadingOverlay: View {
    var message: String?

    init(_ message: String? = nil) { self.message = message }

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .skyGlassCard()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.08))
        .accessibilityElement(children: .combine)
    }
}

/// Error message with optional retry and dismiss actions.
struct ErrorBanner: View {
    var message: String
    var retry: (() -> Void)?
    var dismiss: (() -> Void)?

    init(_ message: String, retry: (() -> Void)? = nil, dismiss: (() -> Void)? = nil) {
        self.message = message
        self.retry = retry
        self.dismiss = dismiss
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(Palette.warning)
            Text(message)
                .font(.footnote)
                .lineLimit(3)
            Spacer(minLength: 4)
            if let retry {
                Button("Retry", action: retry)
                    .font(.footnote.weight(.semibold))
            }
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.footnote.weight(.bold))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Dismiss"))
            }
        }
        .padding(12)
        .skyGlassCard(cornerRadius: 16, tint: Palette.warning.opacity(0.12))
    }
}

/// Standard empty state.
struct EmptyStateView: View {
    var title: String
    var systemImage: String
    var message: String?

    init(_ title: String, systemImage: String, message: String? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message { Text(message) }
        }
    }
}
