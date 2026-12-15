import SwiftUI

// The ONLY file that touches the iOS 26 Liquid Glass APIs (`glassEffect`,
// `GlassEffectContainer`, `.glass` / `.glassProminent` button styles). Every other view
// goes through these small wrappers, so adapting to SDK changes is a one-file edit.

extension View {
    /// Applies a Liquid Glass background in `shape`.
    /// - Parameters:
    ///   - shape: the glass shape (capsule, circle, rounded rectangle…).
    ///   - tint: optional tint (alert colours, night accent).
    ///   - interactive: whether the glass reacts to touches (buttons).
    func skyGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
    }

    /// Liquid Glass in a capsule — the default for bars and pills.
    func skyGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        skyGlass(in: Capsule(), tint: tint, interactive: interactive)
    }

    /// Liquid Glass in a rounded rectangle — the default for cards and strips.
    func skyGlassCard(cornerRadius: CGFloat = 20, tint: Color? = nil) -> some View {
        skyGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), tint: tint)
    }

    /// The system glass button style (`.glass`), or `.glassProminent` when `prominent`.
    @ViewBuilder
    func skyGlassButtonStyle(prominent: Bool = false) -> some View {
        if prominent {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.glass)
        }
    }
}

/// Groups glass elements so they blend and morph together (wraps `GlassEffectContainer`).
struct SkyGlassContainer<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        GlassEffectContainer(spacing: spacing) {
            content
        }
    }
}

/// A custom button style with an interactive glass background in a chosen shape.
/// Used by map controls and pills where the system `.glass` style's metrics are not wanted.
struct SkyGlassButtonStyle<S: Shape>: ButtonStyle {
    var shape: S
    var tint: Color?

    init(shape: S, tint: Color? = nil) {
        self.shape = shape
        self.tint = tint
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(shape)
            .skyGlass(in: shape, tint: tint, interactive: true)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == SkyGlassButtonStyle<Circle> {
    /// Circular glass button style (map controls): `.buttonStyle(.skyGlassCircle)`.
    static var skyGlassCircle: SkyGlassButtonStyle<Circle> { SkyGlassButtonStyle(shape: Circle()) }

    /// Circular glass button style with a tint: `.buttonStyle(.skyGlassCircle(tint: .orange))`.
    static func skyGlassCircle(tint: Color?) -> SkyGlassButtonStyle<Circle> {
        SkyGlassButtonStyle(shape: Circle(), tint: tint)
    }
}

extension ButtonStyle where Self == SkyGlassButtonStyle<Capsule> {
    /// Capsule glass button style (pills): `.buttonStyle(.skyGlassCapsule)`.
    static var skyGlassCapsule: SkyGlassButtonStyle<Capsule> { SkyGlassButtonStyle(shape: Capsule()) }

    /// Capsule glass button style with a tint: `.buttonStyle(.skyGlassCapsule(tint: .red))`.
    static func skyGlassCapsule(tint: Color?) -> SkyGlassButtonStyle<Capsule> {
        SkyGlassButtonStyle(shape: Capsule(), tint: tint)
    }
}
