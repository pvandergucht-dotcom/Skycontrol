import SwiftUI

/// Floating map controls: zoom, orientation (north-up / track-up), centre on ownship
/// (follow) and, when `onLayers` is set, a layers button. Circular glass buttons in a
/// vertical column; on wide layouts the buttons are a little larger.
struct MapControlsView: View {
    @Binding var orientation: MapOrientation
    @Binding var isFollowingOwnship: Bool
    var hasOwnship: Bool
    var onZoomIn: () -> Void
    var onZoomOut: () -> Void
    var onCenterOnOwnship: () -> Void
    /// Shows a layers button when set (omit when the top bar already has one).
    var onLayers: (() -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var buttonSize: CGFloat { horizontalSizeClass == .regular ? 50 : 44 }

    var body: some View {
        SkyGlassContainer(spacing: 8) {
            VStack(spacing: 10) {
                if let onLayers {
                    MapControlButton(systemImage: "square.3.layers.3d", accessibilityLabel: String(localized: "Map layers"),
                                     size: buttonSize, action: onLayers)
                }

                MapControlButton(systemImage: orientation == .trackUp ? "location.north.line.fill" : "location.north.line",
                                 accessibilityLabel: orientation == .trackUp
                                     ? String(localized: "Track up — switch to north up")
                                     : String(localized: "North up — switch to track up"),
                                 isActive: orientation == .trackUp, size: buttonSize) {
                    orientation = orientation == .trackUp ? .northUp : .trackUp
                }

                MapControlButton(systemImage: isFollowingOwnship ? "location.fill" : "location",
                                 accessibilityLabel: String(localized: "Centre on my position"),
                                 isActive: isFollowingOwnship, size: buttonSize) {
                    isFollowingOwnship = true
                    onCenterOnOwnship()
                }
                .disabled(!hasOwnship)
                .opacity(hasOwnship ? 1 : 0.5)

                VStack(spacing: 6) {
                    MapControlButton(systemImage: "plus", accessibilityLabel: String(localized: "Zoom in"),
                                     size: buttonSize, action: onZoomIn)
                    MapControlButton(systemImage: "minus", accessibilityLabel: String(localized: "Zoom out"),
                                     size: buttonSize, action: onZoomOut)
                }
            }
        }
        .padding(.trailing, 12)
    }
}
