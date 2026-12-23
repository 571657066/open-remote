// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../strings.dart';
import 'file_transfer_service.dart';

String displayBytes(int bytes) {
  if (bytes < 0) return '—';
  if (bytes < 1024) return '$bytes B';
  var value = bytes.toDouble();
  for (final unit in ['KB', 'MB', 'GB', 'TB']) {
    value /= 1024;
    if (value < 1024 || unit == 'TB') {
      return '${value.toStringAsFixed(value < 10 ? 1 : 0)} $unit';
    }
  }
  return '$bytes B';
}

/// "2026-11-30 14:05" from Unix seconds; "—" when unknown.
String displayTime(int seconds) {
  if (seconds <= 0) return '—';
  final t = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

/// Short date for list rows: time today, month-day this year, else the date.
String displayShortTime(BuildContext context, int seconds) {
  if (seconds <= 0) return '—';
  final t = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  if (t.year == now.year && t.month == now.month && t.day == now.day) {
    return '${two(t.hour)}:${two(t.minute)}';
  }
  if (t.year == now.year) {
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
  return '${t.year}-${two(t.month)}-${two(t.day)}';
}

String entryLabel(S s, FileEntry entry) => entry.special == null
    ? entry.name
    : s.fileShortcut(entry.special!, entry.name);

IconData entryIcon(FileEntry entry) => switch (entry.kind) {
  'drive' => AppIcons.storage,
  'special' when entry.special == 'computer' => AppIcons.computer,
  'dir' || 'special' => AppIcons.folder,
  _ => fileIcon(entry.extension),
};

IconData fileIcon(String extension) => switch (extension.toLowerCase()) {
  'jpg' ||
  'jpeg' ||
  'png' ||
  'gif' ||
  'heic' ||
  'webp' ||
  'bmp' ||
  'svg' => AppIcons.image,
  'mp4' || 'mov' || 'mkv' || 'avi' || 'webm' || 'm4v' => AppIcons.movie,
  'mp3' ||
  'wav' ||
  'flac' ||
  'aac' ||
  'm4a' ||
  'ogg' => AppIcons.musicNote,
  'zip' ||
  'rar' ||
  '7z' ||
  'gz' ||
  'tar' ||
  'dmg' ||
  'iso' => AppIcons.archive,
  'pdf' => AppIcons.pdf,
  _ => AppIcons.file,
};

bool _windowsPath(String path) =>
    path.contains(r'\') || RegExp(r'^[A-Za-z]:').hasMatch(path);

/// The breadcrumb trail for [path]: (label, path) from the root down.
List<(String, String)> pathCrumbs(S s, FilePaneState pane, String path) {
  if (path.isEmpty) return const [];
  final labels = <String, String>{
    for (final entry in pane.shortcuts)
      if (entry.special != null &&
          entry.special != 'home' &&
          entry.special != 'computer')
        entry.path: entryLabel(s, entry),
    for (final entry in pane.shortcuts)
      if (entry.kind == 'drive') entry.path: entry.name,
  };
  final hasComputer = pane.shortcuts.any((e) => e.path == computerPath);
  final crumbs = <(String, String)>[
    if (hasComputer || path == computerPath) (s.fileComputer, computerPath),
  ];
  if (path == computerPath) return crumbs;
  if (_windowsPath(path)) {
    final parts = path.split(r'\').where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty) return crumbs;
    var current = '${parts.first}\\';
    crumbs.add((labels[current] ?? parts.first, current));
    for (final part in parts.skip(1)) {
      current = current.endsWith(r'\') ? '$current$part' : '$current\\$part';
      crumbs.add((labels[current] ?? part, current));
    }
  } else {
    crumbs.add((labels['/'] ?? '/', '/'));
    var current = '';
    for (final part in path.split('/').where((part) => part.isNotEmpty)) {
      current = '$current/$part';
      crumbs.add((labels[current] ?? part, current));
    }
  }
  return crumbs;
}

/// The display name of the folder at [path].
String folderLabel(S s, FilePaneState pane, String path) {
  final crumbs = pathCrumbs(s, pane, path);
  return crumbs.isEmpty ? path : crumbs.last.$1;
}

Future<void> showFileMenu(
  BuildContext context,
  Offset position,
  List<ORMenuEntry> entries,
) async {
  final index = await showGeneralDialog<int>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (menuContext, _, _) => LayoutBuilder(
      builder: (context, limits) {
        const width = 224.0;
        final height = entries.length * 40.0 + 12;
        final left = position.dx.clamp(
          0.0,
          (limits.maxWidth - width).clamp(0.0, double.infinity),
        );
        final top = position.dy.clamp(
          0.0,
          (limits.maxHeight - height).clamp(0.0, double.infinity),
        );
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              // The dialog route has no Material; without one the menu text
              // falls back to the yellow-underlined debug style.
              child: Material(
                type: MaterialType.transparency,
                child: ORMenuPanel(
                  entries: [
                    for (final entry in entries)
                      if (entry is ORMenuItem)
                        ORMenuItem(
                          label: entry.label,
                          icon: entry.icon,
                          enabled: entry.enabled,
                          destructive: entry.destructive,
                        )
                      else
                        entry,
                  ],
                  width: width,
                  onItem: (index, _) => Navigator.pop(menuContext, index),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  if (context.mounted && index != null) {
    (entries[index] as ORMenuItem).onTap?.call();
  }
}

/// Opens the menu below the widget that owns [context].
void showFileMenuBelow(BuildContext context, List<ORMenuEntry> entries) {
  final box = context.findRenderObject();
  if (box is! RenderBox) return;
  final origin = box.localToGlobal(Offset(0, box.size.height + 4));
  unawaited(showFileMenu(context, origin, entries));
}

/// Asks for a name (new folder, rename).
Future<String?> askName(
  BuildContext context, {
  required String title,
  String initial = '',
}) => showOUDialog<String>(
  context,
  builder: (context) => _NameDialog(title: title, initial: initial),
);

/// Confirms deleting [count] items.
Future<bool> confirmDelete(BuildContext context, String message) async =>
    await showOUDialog<bool>(
      context,
      builder: (context) {
        final s = S.of(context);
        return ORDialog(
          title: s.fileRemove,
          actions: [
            ORButton(
              label: s.cancel,
              variant: ORButtonVariant.secondary,
              onPressed: () => Navigator.pop(context, false),
            ),
            ORButton(
              label: s.fileRemove,
              variant: ORButtonVariant.danger,
              onPressed: () => Navigator.pop(context, true),
            ),
          ],
          child: Text(message),
        );
      },
    ) ==
    true;

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial});
  final String title;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _input = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: _stem(widget.initial),
    );

  static int _stem(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? dot : name.length;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    void submit() {
      if (_input.text.trim().isNotEmpty) Navigator.pop(context, _input.text);
    }

    return ORDialog(
      title: widget.title,
      actions: [
        ORButton(
          label: s.cancel,
          variant: ORButtonVariant.secondary,
          onPressed: () => Navigator.pop(context),
        ),
        ORButton(label: s.ok, onPressed: submit),
      ],
      child: ORTextField(
        controller: _input,
        autofocus: true,
        onSubmitted: (_) => submit(),
      ),
    );
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }
}
