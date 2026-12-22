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

import Cocoa
import FlutterMacOS
import desktop_multi_window
import openremote_native

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    // 960 x 640, shrunk to fit the screen, centred.
    let visible = (self.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let size = NSSize(width: min(960, visible.width - 40), height: min(640, visible.height - 24))
    self.setFrame(
      NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height),
      display: true)
    self.minSize = NSSize(width: 820, height: 560)
    // Always open at this size rather than a restored one.
    self.isRestorable = false

    (NSApp.delegate as? AppDelegate)?.attach(to: flutterViewController)
    RegisterGeneratedPlugins(registry: flutterViewController)
    OpenRemoteNativePlugin.bind(controller: flutterViewController)
    // Remote sessions, file transfers, terminals and notifications open in
    // their own engines: give them the same plugins.
    FlutterMultiWindowPlugin.setOnWindowCreatedCallback { controller in
      RegisterGeneratedPlugins(registry: controller)
      OpenRemoteNativePlugin.bind(controller: controller)
    }

    super.awakeFromNib()
  }
}
