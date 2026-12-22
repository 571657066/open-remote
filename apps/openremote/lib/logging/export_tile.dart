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
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/diagnostic_io.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'app_logger.dart';
import 'export.dart';

class ExportTile extends StatefulWidget {
  const ExportTile({super.key});
  @override
  State<ExportTile> createState() => _ExportTileState();
}

Future<int> _usage() async {
  final path = DiagnosticIO.instance.directory;
  if (path == null) return 0;
  return Isolate.run(
    () => logFiles(Directory(path)).fold<int>(0, (n, f) => n + f.lengthSync()),
  );
}

Future<Bundle> _prepare() async {
  final path = DiagnosticIO.instance.directory!;
  final info = await PackageInfo.fromPlatform();
  final details = await OpenRemoteNative.deviceDetails();
  const commit = String.fromEnvironment('OPENREMOTE_GIT_COMMIT');
  final metadata = <String, Object>{
    'version': info.version,
    'build': info.buildNumber,
    'commit': RegExp(r'^[a-f0-9]{7,40}$').hasMatch(commit) ? commit : 'unknown',
    'os': Platform.operatingSystem,
    'osVersion':
        RegExp(r'\d+(?:\.\d+){0,2}')
            .firstMatch(Platform.operatingSystemVersion)?[0] ??
        'unknown',
    'gpuDriverVersion':
        RegExp(r'^\d{1,5}(?:\.\d{1,5}){1,3}$')
            .stringMatch('${details?['gpuDriverVersion']}') ??
        'unknown',
    for (final field in ['cpu', 'gpu'])
      field:
          RegExp(
            r'Apple M\d(?: Pro| Max| Ultra)?|(?:NVIDIA )?GeForce RTX \d{4}|NVIDIA|AMD|Intel|Adreno|Mali|Radeon|Snapdragon',
          ).firstMatch('${details?[field]}')?[0] ??
          'unknown',
    'uiFrameSummary': AppLogger.frames.summary(),
    'dropped': DiagnosticIO.instance.dropped,
  };
  final snapshot = AppLogger.stall?.call();
  return Isolate.run(() => buildBundle(path, metadata, snapshot));
}

class _ExportTileState extends State<ExportTile> {
  final _size = _usage();
  bool _busy = false;
  bool get zh => Localizations.localeOf(context).languageCode == 'zh';
  String get title => zh ? '导出诊断日志' : 'Export diagnostic logs';

  @override
  Widget build(BuildContext context) => FutureBuilder<int>(
    future: _size,
    builder: (context, s) => ORListRow(
      // Phone and tablet rows carry a line icon and a chevron; desktop rows
      // have no icon and end in a button.
      icon: context.or.metrics.isMobileLayout ? AppIcons.notes : null,
      plainIcon: true,
      showChevron: context.or.metrics.isMobileLayout,
      title: title,
      subtitle: context.or.metrics.isMobileLayout
          ? null
          : '${zh ? "最近 7 天" : "Last 7 days"} · ${((s.data ?? 0) / mib).toStringAsFixed(1)} MB',
      onTap: _busy ? null : _export,
      trailing: context.or.metrics.isMobileLayout
          ? null
          : ORButton(
              label: zh ? '导出' : 'Export',
              variant: ORButtonVariant.secondary,
              size: ORButtonSize.small,
              onPressed: _busy ? null : _export,
            ),
    ),
  );

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final bundle = await _prepare();
      if (!mounted) return;
      final mobile = Platform.isAndroid || Platform.isIOS;
      final sizeLabel = bundle.bytes.length >= mib
          ? '${(bundle.bytes.length / mib).toStringAsFixed(1)} MB'
          : '${(bundle.bytes.length / 1024).toStringAsFixed(1)} KB';
      final ok = await showOUDialog<bool>(
        context,
        builder: (ctx) => ORDialog(
          width: 420,
          title: title,
          actions: [
            ORButton(
              label: zh ? '取消' : 'Cancel',
              variant: ORButtonVariant.secondary,
              onPressed: () => Navigator.pop(ctx),
            ),
            ORButton(
              label: mobile ? (zh ? '分享' : 'Share') : (zh ? '保存' : 'Save'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                zh
                    ? '只在本机打包，不包含画面、输入内容、账号与网络地址。'
                    : 'Created locally. Excludes screen content, input, accounts and network addresses.',
                style: ctx.or.text.body.copyWith(
                  color: ctx.or.colors.textSecondary,
                ),
              ),
              const SizedBox(height: ORSpace.md),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: Text(
                    ['$sizeLabel (${bundle.bytes.length} B)', ...bundle.names]
                        .join('\n'),
                    style: ctx.or.text.caption.copyWith(
                      color: ctx.or.colors.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final stamp = DateTime.now()
          .toIso8601String()
          .substring(0, 19)
          .replaceAll(RegExp('[-:]'), '')
          .replaceFirst('T', '-');
      final name = 'openremote-diag-$stamp.zip';
      if (mobile) {
        final root = Platform.isAndroid
            ? await getApplicationSupportDirectory()
            : await getApplicationDocumentsDirectory();
        final folder = await Directory('${root.path}/Transfers/Diagnostics')
            .create(recursive: true);
        final file = await File('${folder.path}/$name')
            .writeAsBytes(bundle.bytes);
        if (Platform.isAndroid) {
          await const MethodChannel('openremote/session_window')
              .invokeMethod<void>('shareTransferFile', file.path);
        } else {
          await const MethodChannel('openremote/downloads')
              .invokeMethod<void>('share', {'location': file.path});
        }
      } else {
        final folder =
            await getDownloadsDirectory() ??
            await getApplicationDocumentsDirectory();
        await folder.create(recursive: true);
        final file = await File('${folder.path}/$name').create(exclusive: true);
        await file.writeAsBytes(bundle.bytes);
        await OpenRemoteNative.revealInFileManager(file.path);
        if (mounted) {
          showOUToast(
            context,
            zh ? '已保存：$name' : 'Saved: $name',
          );
        }
      }
    } catch (_) {
      if (mounted) {
        showOUToast(
          context,
          zh ? '诊断日志导出失败' : 'Could not export diagnostics',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
