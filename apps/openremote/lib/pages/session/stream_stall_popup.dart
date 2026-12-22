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

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../file_transfer/transfer_locations.dart';
import '../../strings.dart';
import 'stream_stall_monitor.dart';

/// An in-session popup, so the viewer can continue using the remote screen.
class StreamStallPopup extends StatefulWidget {
  const StreamStallPopup({
    super.key,
    required this.monitor,
    this.hostPlatform,
    this.cardKey,
  });

  final StreamStallMonitor monitor;
  final String? hostPlatform;
  final GlobalKey? cardKey;

  @override
  State<StreamStallPopup> createState() => _StreamStallPopupState();
}

class _StreamStallPopupState extends State<StreamStallPopup> {
  static const _downloads = MethodChannel('openremote/downloads');
  bool _saving = false;
  bool _failed = false;
  String? _savedLocation;

  Future<void> _save() async {
    final s = S.of(context);
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      String? version;
      try {
        final info = await PackageInfo.fromPlatform();
        version = '${info.version}+${info.buildNumber}';
      } on MissingPluginException {
        // A version is optional when the package metadata isn't available.
      } on PlatformException {
        // A version is optional when the package metadata isn't available.
      }
      if (!mounted) return;
      final platform = defaultTargetPlatform;
      final desktop =
          platform == TargetPlatform.macOS ||
          platform == TargetPlatform.windows;
      // Desktop reports go to the file receive folder (default
      // ~/Downloads/OpenRemote), like the phones' Download/OpenRemote.
      final folder = desktop ? await TransferLocations.receiveFolder() : null;
      if (!mounted || (desktop && (folder == null || folder.isEmpty))) return;
      if (folder != null) await Directory(folder).create(recursive: true);
      final report = widget.monitor.report(
        viewerPlatform: platform.name,
        hostPlatform: widget.hostPlatform,
        appVersion: version,
      );
      if (report == null) return;
      final name =
          'openremote-stream-stall-${DateTime.now().microsecondsSinceEpoch}.json';
      String? location;
      if (folder != null) {
        final path = Uri.file(folder, windows: Platform.isWindows);
        final directory = Directory.fromUri(path);
        final file = File.fromUri(directory.uri.resolve(name));
        await file.create(exclusive: true);
        try {
          await file.writeAsString(report, flush: true);
        } on FileSystemException {
          try {
            await file.delete();
          } on FileSystemException {
            // Preserve the original write failure.
          }
          rethrow;
        }
        location = file.path;
      } else {
        final saved = await _downloads.invokeMethod<String>(
          'saveStreamDiagnostics',
          {'name': name, 'bytes': Uint8List.fromList(utf8.encode(report))},
        );
        if (saved != null) {
          location = platform == TargetPlatform.iOS
              ? s.streamDiagnosticsInFiles(saved)
              : saved;
        }
      }
      if (mounted && location != null) {
        setState(() => _savedLocation = location);
      }
    } on PlatformException {
      if (mounted) setState(() => _failed = true);
    } on MissingPluginException {
      if (mounted) setState(() => _failed = true);
    } on FileSystemException {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.monitor,
    builder: (context, _) {
      final reason = widget.monitor.notice;
      if (reason == null) return const SizedBox.shrink();
      final s = S.of(context);
      final colors = context.or.colors;
      final text = context.or.text;
      final saved = _savedLocation;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: ORGlass.popover(
            key: widget.cardKey,
            padding: const EdgeInsets.all(ORSpace.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    reason == StreamStallReason.bandwidthDrop
                        ? s.streamBandwidthDropped
                        : s.streamStallDetected,
                    style: text.bodyStrong.copyWith(color: colors.textPrimary),
                  ),
                ),
                const SizedBox(height: ORSpace.xs),
                Text(
                  saved != null
                      ? s.streamDiagnosticsSaved(saved)
                      : _failed
                      ? s.streamDiagnosticsFailed
                      : s.streamStallDetails,
                  style: text.body.copyWith(color: colors.textSecondary),
                ),
                const SizedBox(height: ORSpace.sm),
                Wrap(
                  spacing: ORSpace.sm,
                  runSpacing: ORSpace.xs,
                  children: [
                    if (saved == null)
                      ORButton(
                        label: _saving
                            ? s.savingStreamDiagnostics
                            : s.saveStreamDiagnostics,
                        size: ORButtonSize.small,
                        onPressed: _saving ? null : _save,
                      ),
                    ORButton(
                      label: s.close,
                      size: ORButtonSize.small,
                      variant: ORButtonVariant.secondary,
                      onPressed: _saving
                          ? null
                          : () {
                              setState(() {
                                _savedLocation = null;
                                _failed = false;
                              });
                              widget.monitor.dismiss();
                            },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
