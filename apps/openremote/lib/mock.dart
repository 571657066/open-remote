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

import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

/// Device shown by the screens: sample data in demo mode, or built from the
/// server's list with [MockDevice.fromRemote].
class MockDevice {
  const MockDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.presence,
    required this.os,
    this.isThis = false,
    this.seed = 0,
    this.remote,
    this.inSession = false,
  });

  final String id;
  final String name;
  final ORDevicePlatform platform;
  final ORPresence presence;
  final String os;
  final bool isThis;
  final int seed;

  /// Set for devices that came from the server.
  final RemoteDevice? remote;

  /// Another device on the account is in a remote session with it.
  final bool inSession;

  /// Being viewed or controlled (by this or another device).
  bool get beingControlled => inSession || presence == ORPresence.busy;

  /// The platform can host a remote desktop session in OpenRemote.
  bool get supportsRemoteControl =>
      ORRemote.supportsRemoteHostPlatform(platform.name);

  // Directory/file presence alone does not imply a registered desktop agent.
  ORPresence get controlPresence =>
      remote?.accepts == false ? ORPresence.offline : presence;

  bool get controllable =>
      supportsRemoteControl && !isThis && controlPresence != ORPresence.offline;

  /// [thisId] is this installation's ID: that device is marked as this one.
  factory MockDevice.fromRemote(RemoteDevice d, {String? thisId}) {
    final platform = switch (d.platform) {
      'macos' => ORDevicePlatform.macos,
      'windows' => ORDevicePlatform.windows,
      'linux' => ORDevicePlatform.linux,
      'android' => ORDevicePlatform.android,
      'ios' => ORDevicePlatform.ios,
      'web' => ORDevicePlatform.web,
      _ => ORDevicePlatform.cloud,
    };
    return MockDevice(
      id: d.id,
      name: d.name,
      platform: platform,
      // A device in a session still shows as online (with the session badge).
      presence: d.online ? ORPresence.online : ORPresence.offline,
      inSession: d.online && d.busy,
      os: switch (platform) {
        ORDevicePlatform.macos => 'macOS',
        ORDevicePlatform.windows => 'Windows',
        ORDevicePlatform.linux => 'Linux',
        ORDevicePlatform.android => 'Android',
        ORDevicePlatform.ios => 'iOS',
        _ => d.platform,
      },
      seed: d.id.codeUnits.fold(0, (a, b) => a + b) % 6,
      isThis: d.id == thisId,
      remote: d,
    );
  }
}

const mockDevices = <MockDevice>[
  MockDevice(
      id: 'mac-studio',
      name: 'Studio Mac',
      platform: ORDevicePlatform.macos,
      presence: ORPresence.online,
      os: 'macOS 26.1',
      isThis: true,
      seed: 3),
  MockDevice(
      id: 'win-office',
      name: 'WIN-OFFICE-PC',
      platform: ORDevicePlatform.windows,
      presence: ORPresence.online,
      os: 'Windows 11 24H2',
      seed: 0),
  MockDevice(
      id: 'macbook',
      name: 'MacBook Air',
      platform: ORDevicePlatform.macos,
      presence: ORPresence.busy,
      os: 'macOS 15.6',
      seed: 2),
  MockDevice(
      id: 'win-home',
      name: 'HOME-GAMING',
      platform: ORDevicePlatform.windows,
      presence: ORPresence.offline,
      os: 'Windows 11 23H2',
      seed: 4),
  MockDevice(
      id: 'pixel',
      name: 'Android Phone',
      platform: ORDevicePlatform.android,
      presence: ORPresence.online,
      os: 'Android 16',
      seed: 1),
  MockDevice(
      id: 'iphone',
      name: 'iPhone',
      platform: ORDevicePlatform.ios,
      presence: ORPresence.offline,
      os: 'iOS 26.1',
      seed: 1),
];
