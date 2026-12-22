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

import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../strings.dart';
import 'file_common.dart';
import 'file_transfer_service.dart';

const activeTaskStates = {'queued', 'running', 'paused'};
const finishedTaskStates = {'completed', 'cancelled', 'failed', 'interrupted'};

/// Totals over the tasks that are still moving.
class TransferSummary {
  TransferSummary(List<Map<String, dynamic>> tasks)
    : active = [
        for (final task in tasks)
          if (activeTaskStates.contains(task['state'])) task,
      ],
      completed = tasks.where((t) => t['state'] == 'completed').length,
      failed = tasks
          .where((t) => t['state'] == 'failed' || t['state'] == 'interrupted')
          .length,
      total = tasks.length;

  final List<Map<String, dynamic>> active;
  final int completed;
  final int failed;
  final int total;

  int get uploads => active.where((t) => t['direction'] == 'upload').length;
  int get downloads => active.length - uploads;
  bool get paused =>
      active.isNotEmpty && active.every((t) => t['state'] == 'paused');
  int get bytes => active.fold(0, (sum, t) => sum + (t['transferredBytes'] as int? ?? 0));
  int get size => active.fold(0, (sum, t) => sum + (t['totalBytes'] as int? ?? 0));
  int get speed => active
      .where((t) => t['state'] == 'running')
      .fold(0, (sum, t) => sum + (t['speedBps'] as int? ?? 0));
  double get progress => size <= 0 ? 0 : (bytes / size).clamp(0.0, 1.0);
  int? get secondsLeft =>
      speed <= 0 || size <= bytes ? null : ((size - bytes) / speed).ceil();
}

double taskProgress(Map<String, dynamic> task) {
  if (task['state'] == 'completed') return 1;
  final total = task['totalBytes'] as int? ?? 0;
  final bytes = task['transferredBytes'] as int? ?? 0;
  return total <= 0 ? 0 : (bytes / total).clamp(0.0, 1.0);
}

/// One line at the bottom of the transfer window — what is moving, how far,
/// how fast — that expands into the transfer records. Hidden when there are
/// no tasks.
class TransferStatusBar extends StatefulWidget {
  const TransferStatusBar({
    super.key,
    required this.service,
    this.onShowRemoteFolder,
  });

  final FileTransferService service;

  /// Opens a remote folder in the remote pane (for finished uploads).
  final void Function(String folder)? onShowRemoteFolder;

  @override
  State<TransferStatusBar> createState() => _TransferStatusBarState();
}

class _TransferStatusBarState extends State<TransferStatusBar> {
  bool _expanded = false;

  FileTransferService get _service => widget.service;

  @override
  Widget build(BuildContext context) {
    final tasks = _service.tasks;
    final c = context.or.colors;
    return AnimatedSize(
      duration: ORMotion.normal,
      curve: ORMotion.standard,
      alignment: Alignment.bottomCenter,
      child: tasks.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(
                ORSpace.md,
                ORSpace.sm,
                ORSpace.md,
                ORSpace.md,
              ),
              child: Container(
                key: const ValueKey('transfer-status-bar'),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border.all(color: c.border),
                  borderRadius: BorderRadius.circular(ORRadius.lg),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_expanded) _records(context, tasks),
                    _summary(context, TransferSummary(tasks)),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _summary(BuildContext context, TransferSummary sum) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final moving = sum.active.isNotEmpty;
    final title = moving
        ? sum.paused
              ? s.fileTransfersPaused(sum.active.length)
              : sum.uploads > 0 && sum.downloads > 0
              ? s.fileTransferring(sum.active.length)
              : sum.uploads > 0
              ? s.fileSending(sum.uploads)
              : s.fileReceiving(sum.downloads)
        : sum.failed > 0
        ? s.fileTransfersFailed(sum.failed)
        : s.fileTransfersDone(sum.completed);
    final icon = !moving
        ? (sum.failed > 0 ? AppIcons.error : AppIcons.checkCircle)
        : sum.uploads > 0 && sum.downloads > 0
        ? AppIcons.swapVert
        : sum.uploads > 0
        ? AppIcons.arrowUp
        : AppIcons.arrowDown;
    final secondsLeft = sum.secondsLeft;
    return ORActionSurface(
      onTap: () => setState(() => _expanded = !_expanded),
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: ORSpace.md),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: !moving && sum.failed > 0
                    ? c.danger
                    : !moving
                    ? c.online
                    : c.accent,
              ),
              const SizedBox(width: ORSpace.sm),
              Text(title, style: t.label.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(width: ORSpace.md),
              if (moving) ...[
                Expanded(
                  child: ORProgressBar(
                    key: const ValueKey('transfer-total-progress'),
                    value: sum.progress,
                    height: 5,
                    paused: sum.paused,
                  ),
                ),
                const SizedBox(width: ORSpace.md),
                _meta(context, '${displayBytes(sum.bytes)} / ${displayBytes(sum.size)}'),
                if (sum.speed > 0) _meta(context, '${displayBytes(sum.speed)}/s'),
                if (secondsLeft != null) _meta(context, s.fileRemaining(secondsLeft)),
                if (_service.connected)
                  ORButton(
                    label: sum.paused ? s.fileResumeAll : s.filePauseAll,
                    size: ORButtonSize.small,
                    variant: ORButtonVariant.ghost,
                    onPressed: () => _service.taskCommand(
                      sum.paused ? 'tasks_start_all' : 'tasks_pause_all',
                    ),
                  ),
              ] else
                const Spacer(),
              ORIconButton(
                icon: _expanded
                    ? AppIcons.chevronDown
                    : AppIcons.chevronUp,
                tooltip: _expanded ? s.fileHideTransfers : s.fileShowTransfers,
                size: 30,
                onPressed: () => setState(() => _expanded = !_expanded),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _meta(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(right: ORSpace.md),
    child: Text(
      text,
      style: context.or.text.caption.copyWith(
        color: context.or.colors.textSecondary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );

  Widget _records(BuildContext context, List<Map<String, dynamic>> tasks) {
    final s = S.of(context);
    final c = context.or.colors;
    final finished = tasks.any((t) => finishedTaskStates.contains(t['state']));
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.divider)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(ORSpace.md, ORSpace.sm, ORSpace.sm, 0),
            child: Row(
              children: [
                Text(
                  s.fileTransferRecords,
                  style: context.or.text.caption.copyWith(color: c.textSecondary),
                ),
                const Spacer(),
                ORButton(
                  label: s.fileClearDone,
                  size: ORButtonSize.small,
                  variant: ORButtonVariant.ghost,
                  onPressed: finished && _service.connected
                      ? () => _service.taskCommand('tasks_clear_finished')
                      : null,
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: ORSpace.xs),
              itemCount: tasks.length,
              itemExtent: 40,
              itemBuilder: (context, index) =>
                  _record(context, tasks[tasks.length - 1 - index]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _record(BuildContext context, Map<String, dynamic> task) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final id = task['id'] as String;
    final state = task['state'] as String;
    final upload = task['direction'] == 'upload';
    final error = task['error'] as String?;
    final speed = task['speedBps'] as int? ?? 0;
    final progress = taskProgress(task);
    final saved = task['savedPath'] as String?;
    final active = activeTaskStates.contains(state);
    final status = [
      s.fileTaskState(state),
      if (state == 'running' || state == 'paused') '${(progress * 100).round()}%',
      if (state == 'running' && speed > 0) '${displayBytes(speed)}/s',
      if (task['isDir'] == true && active) '${task['completedFiles']}/${task['totalFiles']}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ORSpace.md),
      child: Row(
        children: [
          Icon(
            upload ? AppIcons.arrowUp : AppIcons.arrowDown,
            size: 16,
            color: state == 'failed' ? c.danger : c.accent,
          ),
          const SizedBox(width: ORSpace.sm),
          Icon(
            task['isDir'] == true
                ? AppIcons.folder
                : fileIcon(_extension(task['name'] as String)),
            size: 16,
            color: c.textSecondary,
          ),
          const SizedBox(width: ORSpace.xs + 2),
          Expanded(
            flex: 5,
            child: Text(
              task['name'] as String,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.label,
            ),
          ),
          const SizedBox(width: ORSpace.md),
          Expanded(
            flex: 4,
            child: ORTooltip(
              message: error ?? status,
              child: active
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.caption.copyWith(color: c.textSecondary),
                        ),
                        const SizedBox(height: 3),
                        ORProgressBar(
                          value: progress,
                          height: 3,
                          paused: state == 'paused',
                        ),
                      ],
                    )
                  : Text(
                      state == 'failed' && error != null ? error : status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.caption.copyWith(
                        color: state == 'failed' ? c.danger : c.textSecondary,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: ORSpace.sm),
          SizedBox(
            width: 64,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_service.connected && state == 'paused')
                  ORIconButton(
                    icon: AppIcons.play,
                    tooltip: s.fileResume,
                    size: 28,
                    onPressed: () => _service.taskCommand('task_resume', id),
                  ),
                if (_service.connected && active)
                  ORIconButton(
                    icon: AppIcons.close,
                    tooltip: s.cancel,
                    size: 28,
                    onPressed: () => _service.taskCommand('task_cancel', id),
                  ),
                if (state == 'completed' && (upload || saved != null))
                  ORIconButton(
                    icon: AppIcons.folderOpen,
                    tooltip: s.fileOpenFolder,
                    size: 28,
                    onPressed: () {
                      if (upload) {
                        widget.onShowRemoteFolder?.call(task['destDir'] as String);
                      } else {
                        unawaited(OpenRemoteNative.revealInFileManager(saved!));
                      }
                    },
                  ),
                if (_service.connected && state == 'failed')
                  ORIconButton(
                    icon: AppIcons.refresh,
                    tooltip: s.fileRetry,
                    size: 28,
                    onPressed: () => _service.taskCommand('task_resume', id),
                  ),
                if (_service.connected &&
                    (state == 'cancelled' || state == 'failed'))
                  ORIconButton(
                    icon: AppIcons.removeCircle,
                    tooltip: s.fileRemove,
                    size: 28,
                    onPressed: () => _service.taskCommand('task_remove', id),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _extension(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1);
}
