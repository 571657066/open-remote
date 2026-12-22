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

import 'dart:io';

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

bool get isFlutterTest => Platform.environment['FLUTTER_TEST'] == 'true';

/// Absolute path to the bundled `open-remote` CLI binary next to the app
/// executable, or `null` if it is not present (e.g. an unbundled dev build).
String? openRemoteCliPath({String? executablePath}) {
  if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
    return null;
  }
  final name = Platform.isWindows ? 'open-remote.exe' : 'open-remote';
  final exe = executablePath ?? Platform.resolvedExecutable;
  if (exe.isEmpty) return null;
  final file = File.fromUri(File(exe).parent.uri.resolve(name));
  if (!file.existsSync()) return null;
  try {
    return file.resolveSymbolicLinksSync();
  } on FileSystemException {
    return file.absolute.path;
  }
}

/// Manages optional PATH integration for the bundled `open-remote` CLI:
/// - macOS: symlink at `/usr/local/bin/open-remote` (direct if writable,
///   otherwise standard macOS administrator prompt).
/// - Windows: adds/removes the app folder in user-level `HKCU\Environment\Path`
///   (no UAC admin prompt required).
abstract final class CliInstaller {
  static const defaultMacLinkPath = '/usr/local/bin/open-remote';

  static bool get supported => Platform.isMacOS || Platform.isWindows;

  static Future<CliStatus> status({
    String? binPathOverride,
    String? macLinkPathOverride,
  }) async {
    final binPath = binPathOverride ?? openRemoteCliPath();
    if (binPath == null || binPath.isEmpty || !File(binPath).existsSync()) {
      return const CliStatus(state: CliInstallState.unavailable);
    }
    if (Platform.isMacOS) {
      return _macStatus(binPath, macLinkPathOverride ?? defaultMacLinkPath);
    }
    if (Platform.isWindows) {
      return _windowsStatus(binPath);
    }
    return CliStatus(state: CliInstallState.unavailable, binPath: binPath);
  }

  static Future<CliInstallResult> install({
    String? binPathOverride,
    String? macLinkPathOverride,
  }) async {
    final current = await status(
      binPathOverride: binPathOverride,
      macLinkPathOverride: macLinkPathOverride,
    );
    final binPath = current.binPath;
    if (binPath == null || current.state == CliInstallState.unavailable) {
      return const CliInstallResult(ok: false, error: 'open-remote binary not found');
    }
    if (current.state == CliInstallState.conflict) {
      return const CliInstallResult(ok: false, error: 'target_conflict');
    }
    if (current.state == CliInstallState.installed) {
      return const CliInstallResult(ok: true);
    }
    if (Platform.isMacOS) {
      return _macInstall(binPath, macLinkPathOverride ?? defaultMacLinkPath);
    }
    if (Platform.isWindows) {
      return _windowsMutatePath(File(binPath).parent.path, add: true);
    }
    return const CliInstallResult(ok: false, error: 'Unsupported platform');
  }

  static Future<CliInstallResult> uninstall({
    String? binPathOverride,
    String? macLinkPathOverride,
  }) async {
    final current = await status(
      binPathOverride: binPathOverride,
      macLinkPathOverride: macLinkPathOverride,
    );
    if (current.state == CliInstallState.notInstalled) {
      return const CliInstallResult(ok: true);
    }
    if (current.state == CliInstallState.conflict ||
        current.state == CliInstallState.unavailable) {
      return const CliInstallResult(ok: false, error: 'not_managed');
    }
    if (Platform.isMacOS) {
      return _macUninstall(macLinkPathOverride ?? defaultMacLinkPath);
    }
    if (Platform.isWindows && current.binPath != null) {
      return _windowsMutatePath(File(current.binPath!).parent.path, add: false);
    }
    return const CliInstallResult(ok: false, error: 'Unsupported platform');
  }

  static String _canonical(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return Uri.file(path).normalizePath().toFilePath();
    }
  }

  static CliStatus _macStatus(String binPath, String linkPath) {
    final type = FileSystemEntity.typeSync(linkPath, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return CliStatus(
        state: CliInstallState.notInstalled,
        binPath: binPath,
        targetPath: linkPath,
      );
    }
    if (type != FileSystemEntityType.link) {
      return CliStatus(
        state: CliInstallState.conflict,
        binPath: binPath,
        targetPath: linkPath,
      );
    }
    try {
      final rawTarget = Link(linkPath).targetSync();
      final resolvedTarget = rawTarget.startsWith('/')
          ? rawTarget
          : File(linkPath).parent.uri.resolve(rawTarget).toFilePath();
      if (_canonical(resolvedTarget) == _canonical(binPath)) {
        return CliStatus(
          state: CliInstallState.installed,
          binPath: binPath,
          targetPath: linkPath,
        );
      }
      if (resolvedTarget.endsWith('/open-remote')) {
        return CliStatus(
          state: CliInstallState.outdated,
          binPath: binPath,
          targetPath: linkPath,
        );
      }
      return CliStatus(
        state: CliInstallState.conflict,
        binPath: binPath,
        targetPath: linkPath,
      );
    } on FileSystemException {
      return CliStatus(
        state: CliInstallState.conflict,
        binPath: binPath,
        targetPath: linkPath,
      );
    }
  }

  static Future<CliInstallResult> _macInstall(
    String binPath,
    String linkPath,
  ) async {
    final link = Link(linkPath);
    try {
      await link.parent.create(recursive: true);
      if (FileSystemEntity.typeSync(linkPath, followLinks: false) ==
          FileSystemEntityType.link) {
        await link.delete();
      }
      await link.create(binPath);
      return const CliInstallResult(ok: true);
    } on FileSystemException {
      // Fall back to macOS GUI administrator prompt when /usr/local/bin is root-owned.
      final dir = link.parent.path;
      final cmd =
          'mkdir -p ${_shQuote(dir)} && ln -sfn ${_shQuote(binPath)} ${_shQuote(linkPath)}';
      return _runMacAdminShell(cmd);
    }
  }

  static Future<CliInstallResult> _macUninstall(String linkPath) async {
    final link = Link(linkPath);
    try {
      if (FileSystemEntity.typeSync(linkPath, followLinks: false) ==
          FileSystemEntityType.link) {
        await link.delete();
      }
      return const CliInstallResult(ok: true);
    } on FileSystemException {
      final cmd = 'rm -f ${_shQuote(linkPath)}';
      return _runMacAdminShell(cmd);
    }
  }

  static String _shQuote(String s) => "'${s.replaceAll("'", "'\\''")}'";

  static String _appleScriptString(String s) =>
      '"${s.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';

  static Future<CliInstallResult> _runMacAdminShell(String shellCmd) async {
    final script =
        'do shell script ${_appleScriptString(shellCmd)} with administrator privileges';
    final result = await Process.run('osascript', ['-e', script]);
    if (result.exitCode == 0) return const CliInstallResult(ok: true);
    final stderr = result.stderr.toString().trim();
    if (stderr.contains('-128') || stderr.toLowerCase().contains('cancel')) {
      return const CliInstallResult(ok: false, cancelled: true);
    }
    return CliInstallResult(
      ok: false,
      error: stderr.isEmpty ? 'exit ${result.exitCode}' : stderr,
    );
  }

  static String _normalizeWinDir(String dir) =>
      dir.trim().replaceAll('/', '\\').replaceAll(RegExp(r'\\+$'), '').toLowerCase();

  static Future<CliStatus> _windowsStatus(String binPath) async {
    final dir = File(binPath).parent.path;
    final normDir = _normalizeWinDir(dir);
    try {
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        "[Environment]::GetEnvironmentVariable('Path', 'User')",
      ]);
      if (result.exitCode == 0) {
        final raw = result.stdout.toString();
        final entries = raw
            .split(';')
            .map(_normalizeWinDir)
            .where((e) => e.isNotEmpty);
        if (entries.contains(normDir)) {
          return CliStatus(
            state: CliInstallState.installed,
            binPath: binPath,
            targetPath: dir,
          );
        }
      }
    } catch (_) {}
    return CliStatus(
      state: CliInstallState.notInstalled,
      binPath: binPath,
      targetPath: dir,
    );
  }

  static Future<CliInstallResult> _windowsMutatePath(
    String dir, {
    required bool add,
  }) async {
    final script = add
        ? r'''
$target = $env:OPENREMOTE_CLI_DIR.TrimEnd('\')
$current = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @()
if ($current) {
  $parts = $current.Split(';') | Where-Object { $_ -and $_.Trim() -ne '' }
}
$exists = $false
foreach ($p in $parts) {
  if ($p.Trim().TrimEnd('\').ToLowerInvariant() -eq $target.ToLowerInvariant()) {
    $exists = $true
    break
  }
}
if (-not $exists) {
  $parts += $target
  [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
}
'''
        : r'''
$target = $env:OPENREMOTE_CLI_DIR.TrimEnd('\').ToLowerInvariant()
$current = [Environment]::GetEnvironmentVariable('Path', 'User')
if ($current) {
  $parts = $current.Split(';') | Where-Object {
    $_ -and $_.Trim() -ne '' -and $_.Trim().TrimEnd('\').ToLowerInvariant() -ne $target
  }
  [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
}
''';
    try {
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', script],
        environment: {'OPENREMOTE_CLI_DIR': dir},
      );
      if (result.exitCode == 0) return const CliInstallResult(ok: true);
      final stderr = result.stderr.toString().trim();
      return CliInstallResult(
        ok: false,
        error: stderr.isEmpty ? 'exit ${result.exitCode}' : stderr,
      );
    } catch (e) {
      return CliInstallResult(ok: false, error: '$e');
    }
  }
}
