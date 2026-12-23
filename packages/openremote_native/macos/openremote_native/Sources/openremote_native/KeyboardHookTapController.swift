// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

/// State machine for macOS `CGEventTap` enable/disable transitions.
///
/// On macOS SkyLight, calling `CGEvent.tapEnable(tap, enable: false)` delivers
/// a `CGEventType.tapDisabledByUserInput` event to the tap callback. Re-calling
/// `CGEvent.tapEnable(tap, enable: false)` inside that callback creates an
/// infinite Mach IPC feedback storm between the app's main RunLoop and
/// WindowServer.
///
/// This controller enforces four invariants:
/// 1. `setTapEnabled` is never called when the tracked state already matches.
/// 2. When the system disables the tap while `shouldEnable == false`, it records
///    the disabled state and never calls `setTapEnabled(false)` again.
/// 3. When the system disables the tap while `shouldEnable == true`, it only
///    re-enables when the tap is actually disabled (ignoring stale user-input
///    notifications after an earlier re-enable).
/// 4. Re-entrant calls during an in-flight `setTapEnabled` are ignored.
final class KeyboardHookTapController {
  private(set) var tapEnabled = false
  private var updating = false

  /// Synchronizes the event tap to [shouldEnable], invoking [setTapEnabled]
  /// only when the state actually changes and no update is already in flight.
  func sync(
    shouldEnable: Bool,
    setTapEnabled: (Bool) -> Void
  ) {
    guard !updating, tapEnabled != shouldEnable else { return }
    updating = true
    defer { updating = false }
    tapEnabled = shouldEnable
    setTapEnabled(shouldEnable)
  }

  /// Handles `.tapDisabledByTimeout` or `.tapDisabledByUserInput` delivered to
  /// the `CGEventTap` callback.
  ///
  /// Only re-enables when [shouldEnable] is true and the tap is genuinely
  /// disabled; never calls `setTapEnabled(false)` when disabled.
  func handleSystemDisabled(
    byTimeout: Bool,
    shouldEnable: Bool,
    isTapCurrentlyEnabled: () -> Bool,
    setTapEnabled: (Bool) -> Void
  ) {
    if updating {
      if !shouldEnable {
        tapEnabled = false
      }
      return
    }
    guard shouldEnable else {
      tapEnabled = false
      return
    }
    if !byTimeout && isTapCurrentlyEnabled() {
      // Stale `.tapDisabledByUserInput` from an earlier programmatic disable
      // delivered after we already re-enabled the tap.
      tapEnabled = true
      return
    }
    updating = true
    defer { updating = false }
    tapEnabled = true
    setTapEnabled(true)
    if !byTimeout && !isTapCurrentlyEnabled() {
      tapEnabled = false
    }
  }

  /// Resets tracked state (e.g. after creating a freshly disabled tap).
  func reset(enabled: Bool = false) {
    tapEnabled = enabled
    updating = false
  }
}
