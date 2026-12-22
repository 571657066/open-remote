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

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../strings.dart';
import 'file_common.dart';
import 'file_transfer_service.dart';
import 'mobile_downloads.dart';
import 'transfer_actions.dart';
import 'transfer_status_bar.dart';

/// Phone file transfer: browses the computer only. Files download with one
/// tap; uploads come from the system photo or file picker.
class MobileFilesPage extends StatefulWidget {
  const MobileFilesPage({
    super.key,
    required this.service,
    required this.deviceName,
    this.downloads,
  });

  final FileTransferService service;
  final String deviceName;

  /// Where finished downloads are recorded; the app-wide store by default.
  final MobileDownloads? downloads;

  @override
  State<MobileFilesPage> createState() => _MobileFilesPageState();
}

class _MobileFilesPageState extends State<MobileFilesPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _fade;
  bool get _inside => _selecting || _searching || _pane.history.isNotEmpty;
  double _drag = 0;

  static const _platform = MethodChannel('openremote/session_window');
  final _query = TextEditingController();
  bool _searching = false;
  bool _selecting = false;
  bool _importing = false;
  VoidCallback? _unwatch;

  FileTransferService get _service => widget.service;
  FilePaneState get _pane => _service.remote;
  MobileDownloads get _downloads => widget.downloads ?? MobileDownloads.instance;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 1,
    );
    WidgetsBinding.instance.addObserver(this);
    _unwatch = _downloads.watch(_service, widget.deviceName);
  }

  void _notice(String text) {
    if (!mounted) return;
    showOUToast(context, text);
  }

  void _report(Object error) => _notice(S.of(context).fileError(error));

  String get _folderName => folderLabel(S.of(context), _pane, _pane.path);

  List<FileEntry> get _visible {
    final s = S.of(context);
    final query = _searching ? _query.text.trim().toLowerCase() : '';
    return [
      for (final entry in _pane.entries)
        if (query.isEmpty || entryLabel(s, entry).toLowerCase().contains(query))
          entry,
    ]..sort((a, b) {
      if (a.directory != b.directory) return a.directory ? -1 : 1;
      return entryLabel(s, a).toLowerCase().compareTo(entryLabel(s, b).toLowerCase());
    });
  }

  Future<void> _browse(String path) async {
    if (_pane.busy || path == _pane.path) {
      _restore();
      return;
    }
    final previous = _pane.path;
    await _service.browse(_pane, path, mobile: true);
    if (!mounted) return;
    if (_pane.path == previous) {
      _restore();
      return;
    }
    setState(() {
      _selecting = _pane.selected.isNotEmpty;
      _searching = false;
      _query.clear();
    });
    _fade.forward(from: 0);
  }

  void _restore() => _fade.animateTo(1, curve: Curves.easeOut);

  void _back() {
    if (_selecting) {
      _exitSelection();
    } else if (_searching) {
      setState(() {
        _searching = false;
        _query.clear();
      });
    } else if (_pane.history.isNotEmpty) {
      unawaited(_browse(_pane.history.last));
    }
  }

  void _preview(double progress) {
    if (!_searching && !_selecting && !_pane.busy) {
      _fade.value = 1 - 0.75 * progress;
    }
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    if (!_inside || ModalRoute.of(context)?.isCurrent != true) return false;
    _preview(event.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) => _preview(event.progress);

  @override
  void handleCancelBackGesture() => _restore();

  @override
  void handleCommitBackGesture() => _back();

  // Cupertino disables its route recognizer when PopScope vetoes a pop.
  Widget _edge(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Positioned(
      left: 0, top: 0, bottom: 0,
      width: 20 + MediaQuery.paddingOf(context).left,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _drag = 0,
        onHorizontalDragUpdate: (details) {
          _drag = (_drag + details.delta.dx / width).clamp(0.0, 1.0);
          _preview(_drag);
        },
        onHorizontalDragCancel: _restore,
        onHorizontalDragEnd: (details) {
          final speed = details.velocity.pixelsPerSecond.dx;
          if (speed > 700 || (speed >= -700 && _drag > 0.4)) {
            _back();
          } else {
            _restore();
          }
        },
      ),
    );
  }

  void _exitSelection() {
    if (_selecting) setState(() => _selecting = false);
    if (_pane.selected.isNotEmpty) _service.select(_pane, const []);
  }

  void _toggle(FileEntry entry) {
    final selected = {..._pane.selected};
    if (!selected.remove(entry.path)) selected.add(entry.path);
    _service.select(_pane, selected);
    if (selected.isEmpty) setState(() => _selecting = false);
  }

  Future<void> _download(List<FileEntry> entries) async {
    final s = S.of(context);
    final items = entries.where((entry) => entry.transferable).toList();
    final destination = _service.local.path;
    if (items.isEmpty) return;
    if (!_service.connected || destination.isEmpty) {
      _notice(s.fileConnection(_service.state));
      return;
    }
    await _downloads.prepare();
    try {
      await _service.enqueue(
        fromRemote: true,
        items: items.map((entry) => entry.toItem()).toList(),
        destination: destination,
      );
      _exitSelection();
      _notice(s.fileDownloadStarted(items.length));
    } catch (error) {
      _report(error);
    }
  }

  Future<void> _upload(String kind) async {
    if (_importing) return;
    final s = S.of(context);
    final destination = _pane.path;
    if (!_service.connected || !_pane.writable) {
      _notice(_service.connected ? s.fileCannotReceive : s.fileConnection(_service.state));
      return;
    }
    setState(() => _importing = true);
    try {
      final paths = await _platform.invokeListMethod<String>(
        'importTransferFiles',
        {'kind': kind},
      );
      if (!mounted || paths == null || paths.isEmpty) return;
      final entries = <FileEntry>[];
      for (final path in paths) {
        final file = File(path);
        final stat = await file.stat();
        entries.add(
          FileEntry({
            'path': path,
            'name': file.uri.pathSegments.last,
            'kind': 'file',
            'size': stat.size,
            'modTime': stat.modified.millisecondsSinceEpoch ~/ 1000,
          }),
        );
      }
      if (!mounted) return;
      final queued = await startTransfer(
        context,
        _service,
        fromRemote: false,
        entries: entries,
        destination: destination,
        report: _report,
      );
      if (queued != null) _notice(s.fileUploadStarted(queued));
    } catch (error) {
      _report(error);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _chooseUpload() async {
    final s = S.of(context);
    final kind = await showOUSheet<String>(
      context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(ORSpace.lg, 0, ORSpace.lg, ORSpace.sm),
            child: Text(s.fileUploadTo(_folderName), style: context.or.text.bodyStrong),
          ),
          ORListRow(
            key: const ValueKey('upload-photos'),
            icon: AppIcons.photoLibrary,
            title: s.filePickPhotos,
            subtitle: s.filePickPhotosHint,
            onTap: () => Navigator.pop(context, 'photos'),
          ),
          ORListRow(
            key: const ValueKey('upload-files'),
            icon: AppIcons.folderOpen,
            title: s.filePickFiles,
            subtitle: s.filePickFilesHint,
            onTap: () => Navigator.pop(context, 'files'),
          ),
        ],
      ),
    );
    if (kind != null) await _upload(kind);
  }

  Future<void> _rename(FileEntry entry) async {
    final s = S.of(context);
    final parent = _pane.path;
    final name = await askName(context, title: s.rename, initial: entry.name);
    if (!mounted || name == null || name.trim().isEmpty || name == entry.name) return;
    try {
      await _service.request('remote_rename', {'path': entry.path, 'newName': name.trim()});
      _exitSelection();
      if (mounted && _pane.path == parent) _browse(parent);
    } catch (error) {
      _report(error);
    }
  }

  Future<void> _delete(List<FileEntry> entries) async {
    final s = S.of(context);
    final parent = _pane.path;
    if (!await confirmDelete(context, s.fileDeleteWarning(entries.length, true))) return;
    try {
      await _service.request('remote_delete', {
        'paths': entries.map((entry) => entry.path).toList(),
      });
      _exitSelection();
      if (mounted && _pane.path == parent) _browse(parent);
    } catch (error) {
      _report(error);
    }
  }

  void _showTransfers() => unawaited(
    showOUSheet<void>(
      context,
      builder: (_) => MobileTransferSheet(service: _service, downloads: _downloads),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) => PopScope(
        canPop: !_inside,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _back();
        },
        child: Scaffold(
          backgroundColor: c.background,
          appBar: _appBar(context),
          body: Stack(
            fit: StackFit.expand,
            children: [
              SafeArea(top: false, child: _body(context)),
              if (_inside && Theme.of(context).platform == TargetPlatform.iOS) _edge(context),
            ],
          ),
          bottomNavigationBar: _selecting ? _selectionBar(context) : null,
        ),
      ),
    );
  }

  PreferredSizeWidget _appBar(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    if (_selecting) {
      final visible = _visible;
      final all = visible.isNotEmpty && visible.every((e) => _pane.selected.contains(e.path));
      return ORTopBar.page(
        leadingWidth: ORGlassBarScope.enabled(context) ? 104 : 72,
        leading: ORGlassBarButton.leadingAction(
          context,
          ORGlassBarButton.text(s.cancel, _exitSelection),
        ),
        centerTitle: true,
        title: Text(s.fileSelectedCount(_pane.selected.length)),
        actions: [
          ORGlassBarButton.text(
            s.fileSelectAll,
            () => _service.select(
              _pane,
              all ? const [] : visible.map((entry) => entry.path),
            ),
          ),
        ],
      );
    }
    return ORTopBar.page(
      title: _searching
          ? ORTextField(
              controller: _query,
              placeholder: s.fileSearchHint,
              prefixIcon: AppIcons.search,
              autofocus: true,
              dense: true,
              onChanged: (_) => setState(() {}),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.deviceName, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (!_service.connected)
                  Text(
                    s.fileConnection(_service.state),
                    style: t.caption.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
      actions: [
        if (_searching)
          ORGlassBarButton.icon('xmark',
            ORIconButton(
              size: 48,
              iconSize: 24,
              tooltip: s.cancel,
              icon: AppIcons.close,
              onPressed: () => setState(() {
                _searching = false;
                _query.clear();
              }),
            ),
          )
        else ...[
          if (const {'ended', 'failed'}.contains(_service.state))
            ORGlassBarButton.icon('arrow.clockwise',
              ORIconButton(
                size: 48,
                iconSize: 24,
                tooltip: s.fileReconnect,
                icon: AppIcons.refresh,
                onPressed: _service.connect,
              ),
            ),
          ORGlassBarButton.icon('magnifyingglass',
            ORIconButton(
              size: 48,
              iconSize: 24,
              tooltip: s.fileSearch,
              icon: AppIcons.search,
              onPressed: _service.connected ? () => setState(() => _searching = true) : null,
            ),
          ),
        ],
      ],
    );
  }

  bool _pullRefreshing = false;

  Future<void> _refreshFolder() async {
    _pullRefreshing = true;
    try {
      await _service.browse(_pane, _pane.path);
    } finally {
      _pullRefreshing = false;
    }
  }

  Widget _body(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final entries = _visible;
    final tasks = _service.tasks;
    return LayoutBuilder(
      builder: (context, bounds) {
        final sidebar = _service.connected && bounds.maxWidth >= 900;
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: sidebar ? 1110 : 760),
            child: Row(
              children: [
                if (sidebar) SizedBox(width: 230, child: _locations(context, vertical: true)),
                Expanded(
                  child: Stack(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_service.connected) ...[if (!sidebar) _locations(context), _breadcrumbs(context)],
                          SizedBox(
                            height: 2,
                            child:
                                (_service.connected &&
                                    ((_pane.busy && !_pullRefreshing && entries.isNotEmpty) || _importing))
                                ? const ORProgressBar()
                                : null,
                          ),
                          if ((_pane.error ?? _service.error) case final error?)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: ORSpace.lg, vertical: ORSpace.sm),
                              child: Text(s.fileError(error), style: t.caption.copyWith(color: c.danger)),
                            ),
                          Expanded(
                            child: !_service.connected
                                ? (const {'ended', 'failed'}.contains(_service.state)
                                      ? OREmptyState(
                                          icon: AppIcons.linkOff,
                                          title: s.fileConnection(_service.state),
                                          action: ORButton(
                                            label: s.fileReconnect,
                                            size: ORButtonSize.small,
                                            onPressed: _service.connect,
                                          ),
                                        )
                                      : ORLoadingState(message: s.fileConnectionLoading(_service.state)))
                                : FadeTransition(
                                    opacity: _fade,
                                    child: ORPullToRefresh(
                                      onRefresh: _refreshFolder,
                                      child: entries.isEmpty && _pane.busy && !_pullRefreshing
                                          ? CustomScrollView(
                                              slivers: [
                                                SliverFillRemaining(
                                                  hasScrollBody: false,
                                                  child: ORLoadingState(message: s.loadingFiles),
                                                ),
                                              ],
                                            )
                                          : entries.isEmpty && (!_pane.busy || _pullRefreshing)
                                          ? CustomScrollView(
                                              slivers: [
                                                SliverFillRemaining(
                                                  hasScrollBody: false,
                                                  child: OREmptyState(
                                                    icon: _searching ? AppIcons.search : AppIcons.folder,
                                                    title: _searching && _query.text.isNotEmpty
                                                        ? s.fileNoMatches
                                                        : s.fileEmpty,
                                                  ),
                                                ),
                                              ],
                                            )
                                          : ListView.builder(
                                              key: PageStorageKey((_pane.side, _pane.path)),
                                              padding: const EdgeInsets.only(bottom: 140),
                                              itemCount: entries.length,
                                              itemBuilder: (context, index) =>
                                                  _row(context, entries[index], wide: bounds.maxWidth >= 600),
                                            ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
                      if (!_selecting)
                        Positioned(
                          left: ORSpace.lg,
                          right: ORSpace.lg,
                          bottom: ORSpace.lg,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              if (tasks.isNotEmpty) ...[
                                _progressPill(context, tasks),
                                const SizedBox(height: ORSpace.md),
                              ],
                              if (_service.connected && _pane.writable) _uploadButton(context),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _locations(BuildContext context, {bool vertical = false}) {
    final s = S.of(context);
    final c = context.or.colors;
    final places = [
      for (final type in const ['desktop', 'downloads', 'documents'])
        for (final entry in _pane.shortcuts)
          if (entry.special == type) entry,
      for (final entry in _pane.shortcuts)
        if (entry.kind == 'drive' || entry.special == 'computer') entry,
    ];
    if (vertical) {
      return ListView(
        padding: const EdgeInsets.all(ORSpace.md),
        children: [
          ORListGroup(
            children: [
              for (final place in places)
                ORListRow(
                  title: entryLabel(s, place),
                  icon: entryIcon(place),
                  trailing: place.path == _pane.path ? Icon(AppIcons.checkCircle, color: c.accent) : null,
                  onTap: () => _browse(place.path),
                ),
              ORListRow(title: s.localDownloads, icon: AppIcons.download, onTap: () => openDownloads(context)),
            ],
          ),
        ],
      );
    }
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: ORSpace.lg, vertical: 6),
        children: [
          for (final place in places)
            Padding(
              padding: const EdgeInsets.only(right: ORSpace.sm),
              child: ORChip(
                label: entryLabel(s, place),
                selected: place.path == _pane.path,
                onTap: () => _browse(place.path),
              ),
            ),
        ],
      ),
    );
  }

  Widget _breadcrumbs(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final crumbs = pathCrumbs(s, _pane, _pane.path);
    return SizedBox(
      height: 36,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        padding: const EdgeInsets.symmetric(horizontal: ORSpace.md),
        child: Row(
          children: [
            for (final (index, (label, path)) in crumbs.indexed) ...[
              if (index > 0) Icon(AppIcons.chevronRight, size: 16, color: c.textTertiary),
              ORActionSurface(
                radius: ORRadius.sm,
                onTap: path == _pane.path ? null : () => _browse(path),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Text(
                    label,
                    style: t.label.copyWith(
                      color: index == crumbs.length - 1 ? c.textPrimary : c.textSecondary,
                      fontWeight: index == crumbs.length - 1 ? FontWeight.w600 : null,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, FileEntry entry, {required bool wide}) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final selected = _pane.selected.contains(entry.path);
    return ORActionSurface(
      selected: selected,
      onTap: _selecting
          ? () => _toggle(entry)
          : entry.directory
          ? () => _browse(entry.path)
          : entry.transferable
          ? () => unawaited(_download([entry]))
          : null,
      onLongPress: entry.kind == 'dir' || entry.kind == 'file'
          ? () {
              HapticFeedback.selectionClick();
              setState(() => _selecting = true);
              _service.select(_pane, {..._pane.selected, entry.path});
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(ORSpace.lg, ORSpace.sm, ORSpace.sm, ORSpace.sm),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: entry.directory ? c.accentSoft : c.surfaceMuted,
                borderRadius: BorderRadius.circular(ORRadius.md),
              ),
              child: Icon(entryIcon(entry), size: 22, color: entry.directory ? c.accent : c.textSecondary),
            ),
            const SizedBox(width: ORSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entryLabel(s, entry), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body),
                  if (!wide && (entry.modified > 0 || !entry.directory))
                    Text(
                      [
                        if (!entry.directory) displayBytes(entry.size),
                        if (entry.modified > 0) displayShortTime(context, entry.modified),
                      ].join(' · '),
                      style: t.caption.copyWith(color: c.textSecondary),
                    ),
                ],
              ),
            ),
            if (wide) ...[
              SizedBox(
                width: 100,
                child: Text(
                  entry.directory ? '' : displayBytes(entry.size),
                  textAlign: TextAlign.end,
                  style: t.caption,
                ),
              ),
              SizedBox(
                width: 150,
                child: Text(
                  entry.modified > 0 ? displayShortTime(context, entry.modified) : '',
                  textAlign: TextAlign.end,
                  style: t.caption,
                ),
              ),
            ],
            if (_selecting)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: ORSpace.sm),
                child: Icon(
                  selected ? AppIcons.checkCircle : AppIcons.radioUnchecked,
                  fill: selected ? AppIcons.activeFill : AppIcons.defaultFill,
                  color: selected ? c.accent : c.textTertiary,
                ),
              )
            else if (entry.directory)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: ORSpace.sm),
                child: Icon(AppIcons.chevronRight, color: c.textTertiary),
              )
            else if (entry.transferable)
              ORIconButton(
                size: 48,
                iconSize: 24,
                key: ValueKey('download:${entry.path}'),
                tooltip: s.fileDownload,
                icon: AppIcons.download,
                color: c.accent,
                onPressed: () => unawaited(_download([entry])),
              ),
          ],
        ),
      ),
    );
  }

  Widget _selectionBar(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final entries = _pane.selection;
    final transferable = entries.where((entry) => entry.transferable).toList();
    final mutable = entries.isNotEmpty && entries.every((entry) => entry.mutable) && _pane.writable;
    Widget action(IconData icon, String label, VoidCallback? onTap, {bool danger = false}) => Expanded(
      child: ORStackedButton(icon: icon, label: label, onTap: onTap, danger: danger),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.divider)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            action(
              AppIcons.download,
              s.downloadFiles,
              transferable.isEmpty ? null : () => unawaited(_download(transferable)),
            ),
            action(
              AppIcons.edit,
              s.rename,
              mutable && entries.length == 1 ? () => unawaited(_rename(entries.single)) : null,
            ),
            action(
              AppIcons.delete,
              s.delete,
              mutable ? () => unawaited(_delete(entries)) : null,
              danger: true,
            ),
          ],
        ),
      ),
    );
  }

  Widget _uploadButton(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    return ORFloatingAction(
      key: const ValueKey('upload-button'),
      primary: true,
      onTap: _importing ? null : () => unawaited(_chooseUpload()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: ORSpace.lg, vertical: ORSpace.md),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.upload, color: c.onAccent, size: 20),
            const SizedBox(width: ORSpace.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                s.fileUploadTo(_folderName),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.or.text.bodyStrong.copyWith(color: c.onAccent),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _progressPill(BuildContext context, List<Map<String, dynamic>> tasks) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final sum = TransferSummary(tasks);
    final moving = sum.active.isNotEmpty;
    final label = moving
        ? s.fileMobileProgress(
            sum.uploads > 0,
            sum.downloads > 0,
            sum.active.length,
            (sum.progress * 100).round(),
          )
        : sum.failed > 0
        ? s.fileTransfersFailed(sum.failed)
        : s.fileTransfersDone(sum.completed);
    return ORFloatingAction(
      key: const ValueKey('transfer-pill'),
      onTap: _showTransfers,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(ORSpace.md, ORSpace.sm + 2, ORSpace.sm, ORSpace.sm + 2),
        child: Row(
          children: [
            Icon(
              moving
                  ? (sum.uploads > 0 && sum.downloads == 0
                        ? AppIcons.upload
                        : AppIcons.download)
                  : sum.failed > 0
                  ? AppIcons.error
                  : AppIcons.checkCircle,
              size: 20,
              fill: !moving && sum.failed == 0
                  ? AppIcons.activeFill
                  : AppIcons.defaultFill,
              color: !moving && sum.failed > 0 ? c.danger : moving ? c.accent : c.online,
            ),
            const SizedBox(width: ORSpace.sm),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: t.label.copyWith(fontWeight: FontWeight.w600)),
                  if (moving) ...[
                    const SizedBox(height: 5),
                    ORProgressBar(value: sum.progress),
                  ],
                ],
              ),
            ),
            Icon(AppIcons.chevronUp, color: c.textTertiary),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fade.dispose();
    _unwatch?.call();
    _query.dispose();
    super.dispose();
  }
}

/// Bottom sheet listing transfers in progress and finished ones.
class MobileTransferSheet extends StatelessWidget {
  const MobileTransferSheet({super.key, required this.service, required this.downloads});

  final FileTransferService service;
  final MobileDownloads downloads;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([service, downloads]),
      builder: (context, _) {
        final tasks = service.tasks.reversed.toList();
        final active = tasks.where((t) => activeTaskStates.contains(t['state'])).toList();
        final finished = tasks.where((t) => !activeTaskStates.contains(t['state'])).toList();
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              if (active.isNotEmpty) ...[
                _heading(context, s.fileInProgress),
                for (final task in active) _task(context, task),
              ],
              if (finished.isNotEmpty) ...[
                Row(
                  children: [
                    Expanded(child: _heading(context, s.fileFinished)),
                    if (service.connected)
                      ORButton(
                        label: s.fileClearDone,
                        size: ORButtonSize.small,
                        variant: ORButtonVariant.ghost,
                        onPressed: () => service.taskCommand('tasks_clear_finished'),
                      ),
                  ],
                ),
                for (final task in finished) _task(context, task),
              ],
              if (tasks.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(ORSpace.xl),
                  child: Center(child: Text(s.fileQueueEmpty, style: context.or.text.label)),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(ORSpace.xs, ORSpace.sm, ORSpace.xs, ORSpace.xs),
    child: Text(
      text,
      style: context.or.text.caption.copyWith(color: context.or.colors.textSecondary),
    ),
  );

  Widget _task(BuildContext context, Map<String, dynamic> task) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final id = task['id'] as String;
    final state = task['state'] as String;
    final upload = task['direction'] == 'upload';
    final active = activeTaskStates.contains(state);
    final progress = taskProgress(task);
    final records = !upload && state == 'completed' ? downloads.forTask(id) : const <DownloadRecord>[];
    final single = records.length == 1 ? records.single : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ORSpace.xs, vertical: ORSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                upload ? AppIcons.upload : AppIcons.download,
                size: 20,
                color: state == 'failed' ? c.danger : c.accent,
              ),
              const SizedBox(width: ORSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task['name'] as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body,
                    ),
                    Text(
                      [
                        s.fileTaskState(state),
                        if (active) '${(progress * 100).round()}%',
                        displayBytes(task['totalBytes'] as int? ?? -1),
                      ].join(' · '),
                      style: t.caption.copyWith(
                        color: state == 'failed' ? c.danger : c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (active && service.connected)
                ORIconButton(
                  size: 48,
                  iconSize: 24,
                  tooltip: s.cancel,
                  icon: AppIcons.close,
                  color: c.textSecondary,
                  onPressed: () => service.taskCommand('task_cancel', id),
                ),
              if (state == 'failed' && service.connected)
                ORIconButton(
                  size: 48,
                  iconSize: 24,
                  tooltip: s.fileRetry,
                  icon: AppIcons.refresh,
                  color: c.accent,
                  onPressed: () => service.taskCommand('task_resume', id),
                ),
            ],
          ),
          if (active) ...[
            const SizedBox(height: ORSpace.xs + 2),
            ORProgressBar(value: progress, paused: state == 'paused'),
          ],
          if (records.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 28, top: ORSpace.xs),
              child: Wrap(
                spacing: ORSpace.sm,
                children: [
                  ORButton(
                    label: s.fileOpen,
                    size: ORButtonSize.small,
                    variant: ORButtonVariant.secondary,
                    onPressed: () {
                      final root = Navigator.of(context, rootNavigator: true).context;
                      unawaited(
                        openDownloads(
                          root,
                          fallback: single ?? records.first,
                          downloads: downloads,
                        ),
                      );
                    },
                  ),
                  if (single != null)
                    ORButton(
                      label: s.fileShare,
                      size: ORButtonSize.small,
                      variant: ORButtonVariant.secondary,
                      onPressed: () => _run(context, () => downloads.share(single)),
                    ),
                  if (single != null && single.media)
                    ORButton(
                      label: s.fileSaveToAlbum,
                      size: ORButtonSize.small,
                      variant: ORButtonVariant.secondary,
                      onPressed: () => _run(
                        context,
                        () => downloads.saveToAlbum(single),
                        s.fileSavedToAlbum,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _run(BuildContext context, Future<void> Function() action, [String? done]) async {
    // The sheet that asked may close meanwhile: show it on the root navigator.
    final navigator = Navigator.of(context, rootNavigator: true).context;
    try {
      await action();
      if (done != null && navigator.mounted) showOUToast(navigator, done);
    } on PlatformException catch (error) {
      if (navigator.mounted) showOUToast(navigator, error.message ?? error.code);
    }
  }
}
