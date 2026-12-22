// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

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
