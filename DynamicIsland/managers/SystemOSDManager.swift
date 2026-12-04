/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import AppKit
import Foundation

/// Compatibility boundary for the legacy "system HUD" setting.
///
/// Older builds tried to hide Apple's HUD by signalling the private helper.
/// Apart from relying on an implementation detail of
/// macOS, that could leave brightness or keyboard-backlight feedback stuck
/// after a sleep, update, or a failed app shutdown. The Island now relies on
/// its Accessibility event tap instead: when it owns a media key it swallows
/// that key and draws its own HUD; when it cannot own it, macOS keeps its HUD.
///
/// Keeping this small facade avoids a migration break for existing settings
/// and call sites while deliberately never modifying an Apple-owned process.
final class SystemOSDManager {
    private init() {}

    /// The native HUD is always left under macOS ownership.
    static func enableSystemHUD() {}

    /// Kept for backwards compatibility. Event interception, not process
    /// suppression, provides the custom HUD.
    static func disableSystemHUD() {}

    /// There is intentionally no race against OSDUIHelper after a media key.
    static func suppressNativeOSDNow() {}

    /// There is no suspended helper to restore on termination.
    static func resumeOSDUIHelperForTermination() {}

    /// Diagnostic-only status for the legacy debug panel. This does not start,
    /// stop, signal, or otherwise alter the private helper.
    static func isOSDUIHelperRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.OSDUIHelper").isEmpty
    }

    static func isOSDUIHelperRunningAsync() async -> Bool {
        isOSDUIHelperRunning()
    }
}
