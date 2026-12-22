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

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../strings.dart';
import 'file_common.dart';
import 'file_pane.dart';
import 'file_transfer_service.dart';
import 'transfer_actions.dart';
import 'transfer_status_bar.dart';

class FileTransferPage extends StatefulWidget {
  const FileTransferPage({
    super.key,
    required this.service,
    required this.deviceName,
    this.onBack,
    this.onClose,
    this.leadingInset = 0,
    this.trailing,
  });

  final FileTransferService service;
  final String deviceName;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  /// Room for the macOS traffic lights when the window draws its own title
  /// bar (immersive); the bar also drags the window then.
  final double leadingInset;

  /// Windows caption buttons in an immersive window.
  final Widget? trailing;

  @override
  State<FileTransferPage> createState() => _FileTransferPageState();
}

class _FileTransferPageState extends State<FileTransferPage> {
  static int _visibleDropPages = 0;
  final _localKey = GlobalKey<FilePaneView>();
  final _remoteKey = GlobalKey<FilePaneView>();
  StreamSubscription<ExternalFileDropEvent>? _drops;
  FileDestination? _dropTarget;
  bool _sending = false;

  FileTransferService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _drops = OpenRemoteNative.externalFileDrops.listen(_externalDrop);
    if (_visibleDropPages++ == 0) {
      OpenRemoteNative.enableExternalFileDrop(true).ignore();
    }
  }

  void _externalDrop(ExternalFileDropEvent event) {
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final point = Offset(event.x, event.y);
    final target = event.phase == 'exited' || !_service.connected
        ? null
        : _remoteKey.currentState?.destinationAt(point);
    if (_dropTarget != target || event.phase == 'dropped') {
      setState(() => _dropTarget = event.phase == 'dropped' ? null : target);
    }
    if (event.phase != 'dropped' || event.paths.isEmpty) return;
    if (target != null) {
      unawaited(_dropFromSystem(event.paths, target.path));
    } else if (_localKey.currentState?.contains(point) == true &&
        event.paths.length == 1) {
      unawaited(_openDroppedFolder(event.paths.single));
    }
  }

  Future<void> _dropFromSystem(List<String> paths, String destination) async {
    final entries = <FileEntry>[];
    for (final path in paths) {
      try {
        final type = FileSystemEntity.typeSync(path, followLinks: false);
        if (type != FileSystemEntityType.file &&
            type != FileSystemEntityType.directory) {
          continue;
        }
        final stat = FileStat.statSync(path);
        entries.add(
          FileEntry({
            'path': path,
            'name': path.split(Platform.pathSeparator).last,
            'kind': type == FileSystemEntityType.directory ? 'dir' : 'file',
            'size': type == FileSystemEntityType.directory ? -1 : stat.size,
            'modTime': stat.modified.millisecondsSinceEpoch ~/ 1000,
          }),
        );
      } on FileSystemException {
        continue;
      }
    }
    if (entries.isEmpty || !mounted) return;
    await _transfer(false, entries, destination);
  }

  Future<void> _openDroppedFolder(String path) async {
    try {
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (mounted && type == FileSystemEntityType.directory) {
        await _service.browse(_service.local, path);
      }
    } on FileSystemException catch (e) {
      if (mounted) _report(e);
    }
  }

  void _send(FileDrag drag, String destination) =>
      unawaited(_transfer(drag.remote, drag.entries, destination));

  Future<void> _transfer(
    bool fromRemote,
    List<FileEntry> entries,
    String destination,
  ) async {
    if (_sending) return;
    _sending = true;
    try {
      final queued = await startTransfer(
        context,
        _service,
        fromRemote: fromRemote,
        entries: entries,
        destination: destination,
        report: _report,
      );
      if (queued != null && mounted) {
        _service.select(
          fromRemote ? _service.remote : _service.local,
          const [],
        );
      }
    } finally {
      _sending = false;
    }
  }

  /// The rail buttons: send what is selected on one side to the folder open
  /// on the other, or explain what is missing.
  void _railSend(bool fromRemote) {
    final s = S.of(context);
    final from = fromRemote ? _service.remote : _service.local;
    final to = fromRemote ? _service.local : _service.remote;
    final entries = from.selection.where((e) => e.transferable).toList();
    if (entries.isEmpty) {
      _notice(fromRemote ? s.fileSelectRemoteFirst : s.fileSelectLocalFirst);
    } else if (!_service.connected) {
      _notice(s.fileConnection(_service.state));
    } else if (!to.writable || to.busy) {
      _notice(s.fileCannotReceive);
    } else {
      unawaited(_transfer(fromRemote, entries, to.path));
    }
  }

  void _notice(String text) {
    showOUToast(context, text);
  }

  void _report(Object error) => _notice(S.of(context).fileError(error));

  @override
  Widget build(BuildContext context) {
    final colors = context.or.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _service,
          builder: (context, _) => Column(
            children: [
              _titleBar(context),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: ORSpace.md),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilePane(
                          key: _localKey,
                          service: _service,
                          remote: false,
                          deviceName: widget.deviceName,
                          send: _send,
                          report: _report,
                        ),
                      ),
                      _rail(context),
                      Expanded(
                        child: FilePane(
                          key: _remoteKey,
                          service: _service,
                          remote: true,
                          deviceName: widget.deviceName,
                          send: _send,
                          report: _report,
                          externalTarget: _dropTarget,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              TransferStatusBar(
                service: _service,
                onShowRemoteFolder: (folder) =>
                    unawaited(_service.browse(_service.remote, folder)),
              ),
              if (_service.tasks.isEmpty) const SizedBox(height: ORSpace.md),
            ],
          ),
        ),
      ),
    );
  }

  Widget _titleBar(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    return ORWindowDragArea(
      header: true,
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: EdgeInsets.only(
            left: ORSpace.md + widget.leadingInset,
            right: widget.trailing == null ? ORSpace.md : ORSpace.sm,
          ),
          child: Row(
            children: [
              if (widget.onBack != null)
                ORIconButton(
                  icon: AppIcons.back,
                  tooltip: s.fileHide,
                  size: 30,
                  onPressed: widget.onBack,
                ),
              const SizedBox(width: ORSpace.xs),
              Icon(AppIcons.swapHoriz, color: c.accent, size: 20),
              const SizedBox(width: ORSpace.sm),
              Flexible(
                child: Text(
                  s.fileTransferWith(widget.deviceName),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyStrong,
                ),
              ),
              const Spacer(),
              _connection(context),
              if (widget.onClose != null) ...[
                const SizedBox(width: ORSpace.xs),
                ORIconButton(
                  icon: AppIcons.close,
                  tooltip: s.fileEnd,
                  size: 30,
                  onPressed: widget.onClose,
                ),
              ],
              if (widget.trailing != null) ...[
                const SizedBox(width: ORSpace.sm),
                widget.trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _connection(BuildContext context) {
    final s = S.of(context);
    if (const {'ended', 'failed'}.contains(_service.state)) {
      return ORButton(
        key: const ValueKey('reconnect'),
        label: s.fileReconnect,
        icon: AppIcons.refresh,
        size: ORButtonSize.small,
        variant: ORButtonVariant.secondary,
        onPressed: _service.connect,
      );
    }
    if (!_service.connected) {
      return ORStatusPill(
        label: s.fileConnection(_service.state),
        presence: ORPresence.busy,
        dense: true,
      );
    }
    return ORStatusPill(
      label: [
        _service.route == 'relay' ? s.fileRelay : s.fileDirect,
        if (_service.rtt != null) '${_service.rtt} ms',
      ].join(' · '),
      dense: true,
    );
  }

  Widget _rail(BuildContext context) {
    final s = S.of(context);
    int count(FilePaneState pane) =>
        pane.selection.where((entry) => entry.transferable).length;
    final local = count(_service.local);
    final remote = count(_service.remote);
    return SizedBox(
      width: 92,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ORStackedButton(
            key: const ValueKey('rail-send'),
            icon: AppIcons.forward,
            label: s.fileSendCount(local),
            tooltip: s.fileSendHint(
              widget.deviceName,
              folderLabel(s, _service.remote, _service.remote.path),
            ),
            emphasized: local > 0 && _service.connected,
            onTap: () => _railSend(false),
          ),
          const SizedBox(height: ORSpace.md),
          ORStackedButton(
            key: const ValueKey('rail-retrieve'),
            icon: AppIcons.back,
            label: s.fileRetrieveCount(remote),
            tooltip: s.fileRetrieveHint(
              folderLabel(s, _service.local, _service.local.path),
            ),
            emphasized: remote > 0 && _service.connected,
            onTap: () => _railSend(true),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _drops?.cancel().ignore();
    if (--_visibleDropPages == 0) {
      OpenRemoteNative.enableExternalFileDrop(false).ignore();
    }
    super.dispose();
  }
}
