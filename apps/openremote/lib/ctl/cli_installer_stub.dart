// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

enum CliInstallState {
  unavailable,
  notInstalled,
  installed,
  outdated,
  conflict,
}

class CliStatus {
  const CliStatus({
    required this.state,
    this.binPath,
    this.targetPath,
  });

  final CliInstallState state;
  final String? binPath;
  final String? targetPath;
}

class CliInstallResult {
  const CliInstallResult({
    required this.ok,
    this.cancelled = false,
    this.error,
  });

  final bool ok;
  final bool cancelled;
  final String? error;
}

String? openRemoteCliPath() => null;

bool get isFlutterTest => false;

abstract final class CliInstaller {
  static bool get supported => false;

  static Future<CliStatus> status() async =>
      const CliStatus(state: CliInstallState.unavailable);

  static Future<CliInstallResult> install() async =>
      const CliInstallResult(ok: false, error: 'Unsupported platform');

  static Future<CliInstallResult> uninstall() async =>
      const CliInstallResult(ok: false, error: 'Unsupported platform');
}
