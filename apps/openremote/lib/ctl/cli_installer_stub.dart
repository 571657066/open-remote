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
