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

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../strings.dart';
import 'file_common.dart';
import 'transfer_locations.dart';
import 'file_transfer_service.dart';

export 'file_common.dart' show displayBytes, showFileMenu;

typedef FileDrag = ({bool remote, List<FileEntry> entries});
typedef FileDestination = ({String path, String label, bool folder});

/// One side of the transfer window: header, location chips, breadcrumbs and
/// the file list. Sending goes through [send] (the page resolves conflicts).
class FilePane extends StatefulWidget {
  const FilePane({
    super.key,
    required this.service,
    required this.remote,
    required this.deviceName,
    required this.send,
    required this.report,
    this.externalTarget,
  });

  final FileTransferService service;
  final bool remote;
  final String deviceName;
  final void Function(FileDrag drag, String destination) send;
  final void Function(Object error) report;

  /// Where a file dragged in from the OS would land, while one hovers here.
  final FileDestination? externalTarget;

  @override
  State<FilePane> createState() => FilePaneView();
}

class FilePaneView extends State<FilePane> {
  static const rowHeight = 32.0;
  static const _doubleClick = Duration(milliseconds: 450);
  final _paneKey = GlobalKey();
  final _rowsKey = GlobalKey();
  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'file pane');
  final _query = TextEditingController();
  final _path = TextEditingController();
  final _pathFocus = FocusNode(debugLabel: 'path');
  var _column = 0;
  var _ascending = true;
  var _searching = false;
  var _editingPath = false;
  var _rowHit = false;
  var _dragging = false;
  String? _collapseTo;
  String? _lastTap;
  DateTime _lastTapTime = DateTime(0);
  FileEntry? _dropRow;

  FileTransferService get _service => widget.service;
  FilePaneState get _pane => widget.remote ? _service.remote : _service.local;
  FilePaneState get _other => widget.remote ? _service.local : _service.remote;
  bool get _available => !widget.remote || _service.connected;

  @override
  void initState() {
    super.initState();
    _pathFocus.addListener(() {
      if (!_pathFocus.hasFocus && _editingPath) {
        setState(() => _editingPath = false);
      }
    });
  }

  bool contains(Offset point) => _bounds(_paneKey)?.contains(point) ?? false;

  /// The folder a drop at [point] (global) would land in.
  FileDestination? destinationAt(Offset point) {
    if (!contains(point) || !_available || _pane.busy) return null;
    final rows = _bounds(_rowsKey);
    if (rows != null && rows.contains(point) && _scroll.hasClients) {
      final index = ((point.dy - rows.top + _scroll.offset) / rowHeight)
          .floor();
      final entries = _visible;
      if (index >= 0 && index < entries.length) {
        final folder = entries[index];
        if (folder.writable) {
          return (path: folder.path, label: folder.name, folder: true);
        }
      }
    }
    return _pane.writable
        ? (path: _pane.path, label: _folderName, folder: false)
        : null;
  }

  Rect? _bounds(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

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
      final value = switch (_column) {
        1 => a.modified.compareTo(b.modified),
        2 => a.size.compareTo(b.size),
        _ => 0,
      };
      final order = value != 0
          ? value
          : entryLabel(s, a).toLowerCase().compareTo(entryLabel(s, b).toLowerCase());
      return _ascending ? order : -order;
    });
  }

  bool _canSend(List<FileEntry> entries) =>
      _service.connected &&
      !_pane.busy &&
      !_other.busy &&
      _other.writable &&
      entries.isNotEmpty &&
      entries.every((entry) => entry.transferable);

  void _browse(String path, {bool back = false}) {
    if (_scroll.hasClients && path != _pane.path) _scroll.jumpTo(0);
    if (_searching) {
      _query.clear();
      _searching = false;
    }
    unawaited(_service.browse(_pane, path, back: back));
  }

  // ------------------------------------------------------------ selection

  bool get _toggleKey => defaultTargetPlatform == TargetPlatform.macOS
      ? HardwareKeyboard.instance.isMetaPressed
      : HardwareKeyboard.instance.isControlPressed;

  void _pointerDown(PointerDownEvent event, FileEntry entry) {
    _rowHit = true;
    if (event.buttons != kPrimaryButton) return;
    // The hover checkbox toggles on its own.
    if (event.localPosition.dx < _FileRow.inset + _FileRow.leading) return;
    _focus.requestFocus();
    final keys = HardwareKeyboard.instance;
    final selected = _pane.selected.contains(entry.path);
    final now = DateTime.now();
    final repeat =
        _lastTap == entry.path && now.difference(_lastTapTime) < _doubleClick;
    _lastTap = entry.path;
    _lastTapTime = now;
    if (keys.isShiftPressed && _pane.anchor != null) {
      final visible = _visible;
      final from = visible.indexWhere((e) => e.path == _pane.anchor);
      final to = visible.indexWhere((e) => e.path == entry.path);
      if (from >= 0 && to >= 0) {
        final range = visible
            .sublist(from < to ? from : to, (from < to ? to : from) + 1)
            .map((e) => e.path);
        _service.select(_pane, {if (_toggleKey) ..._pane.selected, ...range});
        return;
      }
    }
    if (_toggleKey) {
      _toggle(entry);
      return;
    }
    if (repeat) {
      _lastTap = null;
      _open(entry);
      return;
    }
    if (selected) {
      // Keep a multi-selection for dragging; collapse on release instead.
      _collapseTo = entry.path;
    } else {
      _service.select(_pane, [entry.path], anchor: entry.path);
    }
  }

  void _pointerUp(FileEntry entry) {
    if (_collapseTo == entry.path && !_dragging) {
      _service.select(_pane, [entry.path], anchor: entry.path);
    }
    _collapseTo = null;
  }

  void _toggle(FileEntry entry) {
    final selected = {..._pane.selected};
    if (!selected.remove(entry.path)) selected.add(entry.path);
    _service.select(_pane, selected, anchor: entry.path);
  }

  void _selectAll() =>
      _service.select(_pane, _visible.map((entry) => entry.path));

  void _open(FileEntry entry) {
    if (entry.directory) {
      _browse(entry.path);
    } else if (!widget.remote) {
      unawaited(OpenRemoteNative.revealInFileManager(entry.path));
    }
  }

  // ------------------------------------------------------------ actions

  Future<void> _newFolder() async {
    final s = S.of(context);
    final parent = _pane.path;
    final name = await askName(context, title: s.fileNewFolder);
    if (!mounted || name == null || name.trim().isEmpty || !_available) return;
    try {
      await _service.request('${_pane.side}_mkdir', {
        'parentPath': parent,
        'name': name.trim(),
      });
      if (mounted && _pane.path == parent) _browse(parent);
    } catch (e) {
      if (mounted) widget.report(e);
    }
  }

  Future<void> _chooseReceiveFolder() async {
    final s = S.of(context);
    final folder = await OpenRemoteNative.pickDirectory(title: s.savePathPick);
    if (!mounted || folder == null || folder.isEmpty) return;
    await _service.browse(_pane, folder);
    if (!mounted || _pane.error != null) return;
    if (!_pane.writable || _pane.path != folder) {
      widget.report(s.receiveFolderUnavailable);
      return;
    }
    await TransferLocations.setReceiveFolder(folder);
  }

  Future<void> _rename(FileEntry entry) async {
    final s = S.of(context);
    final parent = _pane.path;
    final name = await askName(context, title: s.rename, initial: entry.name);
    if (!mounted || name == null || name.trim().isEmpty || !_available) return;
    if (name == entry.name) return;
    try {
      await _service.request('${_pane.side}_rename', {
        'path': entry.path,
        'newName': name.trim(),
      });
      if (mounted && _pane.path == parent) _browse(parent);
    } catch (e) {
      if (mounted) widget.report(e);
    }
  }

  Future<void> _delete(List<FileEntry> entries) async {
    final s = S.of(context);
    final parent = _pane.path;
    final confirmed = await confirmDelete(
      context,
      s.fileDeleteWarning(entries.length, widget.remote),
    );
    if (!mounted || !confirmed || !_available) return;
    try {
      final response = await _service.request('${_pane.side}_delete', {
        'paths': entries.map((entry) => entry.path).toList(),
      });
      if (!mounted) return;
      if (_pane.path == parent) _browse(parent);
      final failed = response['failed'] as Map?;
      if (failed != null && failed.isNotEmpty) {
        widget.report(
          FileOperationFailure(
            failed.entries
                .map((failure) => '${failure.key}\n${failure.value}')
                .join('\n'),
          ),
        );
      }
    } catch (e) {
      if (mounted) widget.report(e);
    }
  }

  void _sendSelection(List<FileEntry> entries) =>
      widget.send((remote: widget.remote, entries: entries), _other.path);

  void _menu(Offset position, [FileEntry? entry]) {
    if (!_available) return;
    if (entry != null && !_pane.selected.contains(entry.path)) {
      _service.select(_pane, [entry.path], anchor: entry.path);
    }
    final entries = _pane.selection;
    final single = entries.length == 1 ? entries.single : null;
    final mutable =
        !_pane.busy &&
        _pane.writable &&
        entries.isNotEmpty &&
        entries.every((entry) => entry.mutable);
    final s = S.of(context);
    unawaited(
      showFileMenu(context, position, [
        if (entry != null) ...[
          ORMenuItem(
            label: widget.remote ? s.fileRetrieve : s.fileSend,
            icon: widget.remote ? AppIcons.back : AppIcons.forward,
            enabled: _canSend(entries),
            onTap: () => _sendSelection(entries),
          ),
          if (single != null && single.directory)
            ORMenuItem(
              label: s.fileOpen,
              icon: AppIcons.folderOpen,
              onTap: () => _browse(single.path),
            ),
          if (!widget.remote)
            ORMenuItem(
              label: s.fileReveal,
              icon: AppIcons.openInNew,
              enabled: single != null && single.path != computerPath,
              onTap: () {
                if (single != null) {
                  unawaited(OpenRemoteNative.revealInFileManager(single.path));
                }
              },
            ),
          const ORMenuDivider(),
          ORMenuItem(
            label: s.rename,
            icon: AppIcons.edit,
            enabled: mutable && single != null,
            onTap: () {
              if (single != null) unawaited(_rename(single));
            },
          ),
          ORMenuItem(
            label: s.fileRemove,
            icon: AppIcons.delete,
            enabled: mutable,
            destructive: true,
            onTap: () => unawaited(_delete(entries)),
          ),
          const ORMenuDivider(),
        ],
        ..._folderActions(s, forEntry: entry != null),
      ]),
    );
  }

  /// Actions on the open folder. Under an item's own actions, path editing
  /// and revealing the folder are left out (the item has its own reveal).
  List<ORMenuEntry> _folderActions(S s, {bool forEntry = false}) => [
    ORMenuItem(
      label: s.fileRefresh,
      icon: AppIcons.refresh,
      enabled: !_pane.busy,
      onTap: () => _browse(_pane.path),
    ),
    ORMenuItem(
      label: s.fileNewFolder,
      icon: AppIcons.createNewFolder,
      enabled: _pane.writable && !_pane.busy,
      onTap: () => unawaited(_newFolder()),
    ),
    ORMenuItem(
      label: s.fileSelectAll,
      icon: AppIcons.selectAll,
      enabled: _pane.entries.isNotEmpty,
      onTap: _selectAll,
    ),
    if (!forEntry)
      ORMenuItem(
        label: s.fileGoToPath,
        icon: AppIcons.rename,
        enabled: !_pane.busy,
        onTap: _editPath,
      ),
    if (!widget.remote && !forEntry)
      ORMenuItem(
        label: s.fileReveal,
        icon: AppIcons.openInNew,
        enabled: _pane.path.isNotEmpty && _pane.path != computerPath,
        onTap: () => unawaited(OpenRemoteNative.revealInFileManager(_pane.path)),
      ),
  ];

  void _editPath() {
    if (_pane.busy) return;
    setState(() {
      _editingPath = true;
      _path.text = _pane.path == computerPath ? '' : _pane.path;
      _path.selection = TextSelection(baseOffset: 0, extentOffset: _path.text.length);
    });
    _pathFocus.requestFocus();
  }

  bool _canDrop(FileDrag drag, bool writable) =>
      _service.connected &&
      _available &&
      !_pane.busy &&
      writable &&
      drag.remote != widget.remote &&
      drag.entries.isNotEmpty &&
      drag.entries.every((entry) => entry.transferable);

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final external = widget.externalTarget;
    return DragTarget<FileDrag>(
      onWillAcceptWithDetails: (details) =>
          _canDrop(details.data, _pane.writable),
      onAcceptWithDetails: (details) => widget.send(details.data, _pane.path),
      builder: (context, candidates, _) {
        final hovering =
            candidates.isNotEmpty || external != null || _dropRow != null;
        final rowTarget = _dropRow?.name ??
            (external != null && external.folder ? external.label : null);
        return CallbackShortcuts(
          bindings: {
            SingleActivator(
              LogicalKeyboardKey.keyA,
              meta: defaultTargetPlatform == TargetPlatform.macOS,
              control: defaultTargetPlatform != TargetPlatform.macOS,
            ): _selectAll,
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                _service.select(_pane, const []),
          },
          child: Focus(
            focusNode: _focus,
            child: Container(
              key: _paneKey,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: c.surface,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(ORRadius.lg),
              ),
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(s),
                      if (_available) ...[
                        _locations(s),
                        _breadcrumbs(s),
                        SizedBox(
                          height: 2,
                          child: _pane.busy
                              ? const ORProgressBar()
                              : null,
                        ),
                        _columns(s),
                        if (_pane.error != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              ORSpace.md,
                              ORSpace.xs,
                              ORSpace.md,
                              ORSpace.xs,
                            ),
                            child: Text(
                              s.fileError(_pane.error!),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.or.text.caption.copyWith(
                                color: c.danger,
                              ),
                            ),
                          ),
                        if (!widget.remote && _pane.error != null && desktopReceivePicker)
                          ORButton(
                            label: s.savePathPick,
                            variant: ORButtonVariant.secondary,
                            size: ORButtonSize.small,
                            onPressed: _chooseReceiveFolder,
                          ),
                        Expanded(child: _listing(s)),
                      ] else
                        Expanded(child: _unavailable(s)),
                    ],
                  ),
                  if (hovering)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _DashedBorder(
                            color: c.accent,
                            radius: ORRadius.lg,
                            fill: rowTarget == null
                                ? c.accent.withValues(alpha: 0.05)
                                : Colors.transparent,
                          ),
                          child: Align(
                            alignment: const Alignment(0, 0.86),
                            child: ORAccentPill(
                              label: s.fileDropInto(
                                rowTarget ?? external?.label ?? _folderName,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _header(S s) {
    final c = context.or.colors;
    final t = context.or.text;
    final name = widget.remote
        ? widget.deviceName
        : (_pane.hostname.isEmpty ? s.fileLocal : _pane.hostname);
    return SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(ORSpace.md, 0, ORSpace.xs + 2, 0),
        child: _searching
            ? Row(
                children: [
                  Expanded(
                    child: ORTextField(
                      controller: _query,
                      placeholder: s.fileSearchHint,
                      prefixIcon: AppIcons.search,
                      autofocus: true,
                      toolbarSearch: true,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: ORSpace.xs),
                  ORIconButton(
                    icon: AppIcons.close,
                    tooltip: s.cancel,
                    size: 30,
                    onPressed: () => setState(() {
                      _searching = false;
                      _query.clear();
                    }),
                  ),
                ],
              )
            : Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(ORRadius.sm),
                    ),
                    child: Icon(
                      widget.remote
                          ? AppIcons.desktop
                          : AppIcons.laptop,
                      size: 16,
                      color: c.accent,
                    ),
                  ),
                  const SizedBox(width: ORSpace.sm),
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyStrong,
                    ),
                  ),
                  const SizedBox(width: ORSpace.xs + 2),
                  ORTag(label: widget.remote ? s.fileRemote : s.fileLocal),
                  const Spacer(),
                  ORIconButton(
                    icon: AppIcons.search,
                    tooltip: s.fileSearch,
                    size: 30,
                    onPressed: _available
                        ? () => setState(() => _searching = true)
                        : null,
                  ),
                  Builder(
                    builder: (button) => ORIconButton(
                      icon: AppIcons.moreHoriz,
                      tooltip: s.fileMore,
                      size: 30,
                      onPressed: _available
                          ? () => showFileMenuBelow(button, _folderActions(s))
                          : null,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _locations(S s) {
    FileEntry? find(String type) {
      for (final entry in _pane.shortcuts) {
        if (entry.special == type) return entry;
      }
      return null;
    }

    final places = [
      for (final type in const ['desktop', 'downloads', 'documents'])
        ?find(type),
    ];
    final disks = [
      for (final entry in _pane.shortcuts)
        if (entry.kind == 'drive' || entry.special == 'computer') entry,
    ];
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: ORSpace.md),
        children: [
          for (final place in places)
            _chip(
              label: entryLabel(s, place),
              selected: _pane.path == place.path,
              onTap: () => _browse(place.path),
            ),
          if (disks.isNotEmpty)
            Builder(
              builder: (chip) => _chip(
                label: s.fileDisks,
                trailing: AppIcons.chevronDown,
                selected: disks.any((disk) => disk.path == _pane.path),
                onTap: () => showFileMenuBelow(chip, [
                  for (final disk in disks)
                    ORMenuItem(
                      label: entryLabel(s, disk),
                      icon: entryIcon(disk),
                      onTap: () => _browse(disk.path),
                    ),
                ]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: ORSpace.xs + 2, top: 3, bottom: 3),
      child: ORChip(
        label: label,
        dense: true,
        selected: selected,
        trailing: trailing,
        onTap: _pane.busy ? null : onTap,
      ),
    );
  }

  Widget _breadcrumbs(S s) {
    final c = context.or.colors;
    final t = context.or.text;
    final crumbs = pathCrumbs(s, _pane, _pane.path);
    return SizedBox(
      height: 36,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(ORSpace.xs + 2, 2, ORSpace.sm, 2),
        child: Row(
          children: [
            ORIconButton(
              icon: AppIcons.back,
              tooltip: s.back,
              size: 28,
              onPressed: _pane.history.isEmpty || _pane.busy
                  ? null
                  : () => _browse(_pane.history.last, back: true),
            ),
            ORIconButton(
              icon: AppIcons.arrowUp,
              tooltip: s.fileUp,
              size: 28,
              onPressed: _pane.parent.isEmpty || _pane.busy
                  ? null
                  : () => _browse(_pane.parent),
            ),
            const SizedBox(width: ORSpace.xs),
            Expanded(
              child: _editingPath
                  ? CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.escape): () =>
                            _pathFocus.unfocus(),
                      },
                      child: ORTextField(
                        controller: _path,
                        focusNode: _pathFocus,
                        placeholder: s.fileEditPath,
                        dense: true,
                        onSubmitted: (value) {
                          setState(() => _editingPath = false);
                          if (value.trim().isNotEmpty) _browse(value.trim());
                        },
                      ),
                    )
                  : ORActionSurface(
                      key: const ValueKey('breadcrumbs'),
                      radius: ORRadius.sm,
                      onTap: _editPath,
                      child: Container(
                        alignment: Alignment.centerLeft,
                        height: 28,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          reverse: true,
                          child: Row(
                            children: [
                              for (final (index, (label, path)) in crumbs.indexed) ...[
                                if (index > 0)
                                  Icon(
                                    AppIcons.chevronRight,
                                    size: 15,
                                    color: c.textTertiary,
                                  ),
                                ORActionSurface(
                                  onTap: path == _pane.path || _pane.busy
                                      ? null
                                      : () => _browse(path),
                                  radius: ORRadius.sm,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 3,
                                    ),
                                    child: Text(
                                      label,
                                      style: t.caption.copyWith(
                                        color: index == crumbs.length - 1
                                            ? c.textPrimary
                                            : c.textSecondary,
                                        fontWeight: index == crumbs.length - 1
                                            ? FontWeight.w600
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 40),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _columns(S s) {
    final c = context.or.colors;
    Widget heading(int index, String label, {bool end = false}) => ORActionSurface(
      onTap: () => setState(() {
        _ascending = _column != index || !_ascending;
        _column = index;
      }),
      child: Row(
        mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          Flexible(child: cell(context, label, secondary: true)),
          if (_column == index)
            Icon(
              _ascending ? AppIcons.arrowDropUp : AppIcons.arrowDropDown,
              size: 14,
              color: c.textSecondary,
            ),
        ],
      ),
    );
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: ORSpace.md),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: c.divider),
          bottom: BorderSide(color: c.divider),
        ),
      ),
      child: Row(
        children: [
          const SizedBox(width: _FileRow.leading),
          Expanded(child: heading(0, s.fileName)),
          SizedBox(width: 108, child: heading(1, s.fileModified)),
          SizedBox(width: 72, child: heading(2, s.fileSize, end: true)),
        ],
      ),
    );
  }

  Widget _listing(S s) {
    final entries = _visible;
    final c = context.or.colors;
    return Listener(
      onPointerDown: (event) {
        if (!_rowHit && event.buttons == kPrimaryButton) {
          _focus.requestFocus();
          if (_pane.selected.isNotEmpty) _service.select(_pane, const []);
        }
        _rowHit = false;
      },
      child: GestureDetector(
        key: _rowsKey,
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (event) => _menu(event.globalPosition),
        child: Stack(
          children: [
            if (entries.isEmpty && !_pane.busy && _pane.error == null)
              Center(
                child: Text(
                  _searching && _query.text.isNotEmpty ? s.fileNoMatches : s.fileEmpty,
                  style: context.or.text.caption.copyWith(color: c.textTertiary),
                ),
              ),
            ListView.builder(
              controller: _scroll,
              itemExtent: rowHeight,
              padding: const EdgeInsets.only(bottom: ORSpace.xxl),
              itemCount: entries.length,
              itemBuilder: (context, index) => _row(s, entries[index]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(S s, FileEntry entry) {
    final selected = _pane.selected.contains(entry.path);
    final dragged = selected ? _pane.selection : [entry];
    final row = DragTarget<FileDrag>(
      onWillAcceptWithDetails: (details) {
        final accept = _canDrop(details.data, entry.writable);
        if (accept) setState(() => _dropRow = entry);
        return accept;
      },
      onLeave: (_) {
        if (_dropRow == entry) setState(() => _dropRow = null);
      },
      onAcceptWithDetails: (details) {
        setState(() => _dropRow = null);
        widget.send(details.data, entry.path);
      },
      builder: (context, candidates, _) => Listener(
        onPointerDown: (event) => _pointerDown(event, entry),
        onPointerUp: (_) => _pointerUp(entry),
        child: GestureDetector(
          onSecondaryTapUp: (event) => _menu(event.globalPosition, entry),
          child: _FileRow(
            entry: entry,
            label: entryLabel(s, entry),
            date: displayShortTime(context, entry.modified),
            selected: selected,
            target:
                candidates.isNotEmpty ||
                widget.externalTarget?.path == entry.path,
            onCheck: () => _toggle(entry),
          ),
        ),
      ),
    );
    if (!_service.connected ||
        _pane.busy ||
        !dragged.every((entry) => entry.transferable)) {
      return row;
    }
    return _FileDraggable<FileDrag>(
      data: (remote: widget.remote, entries: dragged),
      onDragStarted: () => _dragging = true,
      onDragEnd: (_) => _dragging = false,
      feedback: ORAccentPill(
        icon: entryIcon(dragged.first),
        label: dragged.length == 1
            ? entryLabel(s, dragged.first)
            : s.fileDragCount(dragged.length),
      ),
      child: row,
    );
  }

  Widget _unavailable(S s) {
    final c = context.or.colors;
    final failed = const {'ended', 'failed'}.contains(_service.state);
    if (!failed && _service.error == null) {
      return ORLoadingState(message: s.fileConnectionLoading(_service.state));
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ORSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!failed)
              ORLoadingState(
                padding: EdgeInsets.zero,
                message: s.fileConnectionLoading(_service.state),
              )
            else ...[
              Icon(
                AppIcons.linkOff,
                size: 28,
                opticalSize: AppIcons.opticalSizeFor(28),
                color: c.textTertiary,
              ),
              const SizedBox(height: ORSpace.md),
              Text(
                s.fileConnection(_service.state),
                textAlign: TextAlign.center,
                style: context.or.text.label,
              ),
            ],
            if (_service.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  s.fileError(_service.error!),
                  textAlign: TextAlign.center,
                  style: context.or.text.caption.copyWith(color: c.textSecondary),
                ),
              ),
            if (failed)
              Padding(
                padding: const EdgeInsets.only(top: ORSpace.md),
                child: ORButton(
                  label: s.fileReconnect,
                  size: ORButtonSize.small,
                  onPressed: _service.connect,
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    _query.dispose();
    _path.dispose();
    _pathFocus.dispose();
    super.dispose();
  }
}

/// A list row; the checkbox shows only while the pointer is over it.
class _FileRow extends StatefulWidget {
  const _FileRow({
    required this.entry,
    required this.label,
    required this.date,
    required this.selected,
    required this.target,
    required this.onCheck,
  });

  static const leading = 26.0;
  static const inset = (ORSpace.xs + 2) * 2;

  final FileEntry entry;
  final String label;
  final String date;
  final bool selected;
  final bool target;
  final VoidCallback onCheck;

  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final entry = widget.entry;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: ORSpace.xs + 2, vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: ORSpace.xs + 2),
        decoration: BoxDecoration(
          color: widget.selected || widget.target
              ? c.accentSoft
              : _hovered
              ? c.hover
              : null,
          borderRadius: BorderRadius.circular(ORRadius.sm),
          border: widget.target ? Border.all(color: c.accent) : null,
        ),
        child: Row(
          children: [
            SizedBox(
              width: _FileRow.leading,
              child: _hovered
                  ? ORCheckbox(
                      key: ValueKey('check:${entry.path}'),
                      value: widget.selected,
                      onChanged: (_) => widget.onCheck(),
                    )
                  : null,
            ),
            Icon(
              entryIcon(entry),
              size: 18,
              color: entry.directory ? c.accent : c.textSecondary,
            ),
            const SizedBox(width: ORSpace.sm),
            Expanded(child: cell(context, widget.label)),
            SizedBox(
              width: 108,
              child: cell(context, widget.date, secondary: true),
            ),
            SizedBox(
              width: 72 - ORSpace.xs - 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: cell(
                  context,
                  entry.directory ? '' : displayBytes(entry.size),
                  secondary: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder({
    required this.color,
    required this.radius,
    required this.fill,
  });

  final Color color;
  final double radius;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(1.5),
      Radius.circular(radius),
    );
    canvas.drawRRect(rect, Paint()..color = fill);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final path = Path()..addRRect(rect);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(metric.extractPath(distance, distance + 7), paint);
        distance += 12;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) =>
      old.color != color || old.radius != radius || old.fill != fill;
}

Widget cell(BuildContext context, String text, {bool secondary = false}) =>
    Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.or.text.caption.copyWith(
          color: secondary
              ? context.or.colors.textSecondary
              : context.or.colors.textPrimary,
          fontSize: secondary ? null : 13,
        ),
      ),
    );

/// A file row only starts dragging after the pointer has clearly moved.
///
/// [Draggable] starts a mouse drag after about one pixel of movement, so a
/// plain click with a slight hand tremor showed the drag pill. Require a few
/// logical pixels for every pointer kind (touch keeps its larger default).
class _FileDraggable<T extends Object> extends Draggable<T> {
  const _FileDraggable({
    required super.child,
    required super.feedback,
    super.data,
    super.onDragStarted,
    super.onDragEnd,
  });

  static const double dragSlop = 6;

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      _SlopMultiDragRecognizer(allowedButtonsFilter: allowedButtonsFilter)..onStart = onStart;
}

class _SlopMultiDragRecognizer extends MultiDragGestureRecognizer {
  _SlopMultiDragRecognizer({super.allowedButtonsFilter}) : super(debugOwner: null);

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _SlopPointerState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'file drag';
}

class _SlopPointerState extends MultiDragPointerState {
  _SlopPointerState(super.initialPosition, super.kind, super.gestureSettings);

  // The arena can hand this pointer the win before it has moved at all (when
  // no other recognizer competes), so starting in [accepted] would still show
  // the drag on a plain click. Hold the start until the pointer passes slop.
  GestureMultiDragStartCallback? _starter;
  bool _moved = false;

  @override
  void checkForResolutionAfterMove() {
    if (_moved) return;
    final slop = computeHitSlop(kind, gestureSettings);
    if (pendingDelta!.distance <= (slop > _FileDraggable.dragSlop ? slop : _FileDraggable.dragSlop)) {
      return;
    }
    _moved = true;
    final starter = _starter;
    if (starter != null) {
      _starter = null;
      starter(initialPosition);
    } else {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    if (_moved) {
      starter(initialPosition);
    } else {
      _starter = starter;
    }
  }
}
