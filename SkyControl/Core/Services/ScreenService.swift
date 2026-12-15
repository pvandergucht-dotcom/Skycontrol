import Foundation
import Observation
import UIKit

/// Keeps the screen awake while flying (the idle timer would otherwise lock the device
/// mid-flight).
@Observable
final class ScreenService {
    /// Whether the idle timer is currently disabled by SkyControl.
    private(set) var keepsScreenAwake = false

    init() {}

    /// Enables or disables the idle timer.
    func setKeepScreenAwake(_ awake: Bool) {
        guard awake != keepsScreenAwake else { return }
        keepsScreenAwake = awake
        UIApplication.shared.isIdleTimerDisabled = awake
    }

    /// Re-applies the state (call when the scene becomes active: iOS can reset the flag).
    func reapply() {
        UIApplication.shared.isIdleTimerDisabled = keepsScreenAwake
    }
}
