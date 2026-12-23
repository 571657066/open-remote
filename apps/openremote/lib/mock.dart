// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
