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

import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../strings.dart';
import 'conflict_dialog.dart';
import 'file_common.dart';
import 'file_transfer_service.dart';

/// Asks how to handle names that already exist in [destination]; returns the
/// conflict policy for each item to send ("rename" or "overwrite"), leaving
/// out skipped items. Null when the user dismissed the question.
Future<Map<FileEntry, String>?> resolveConflicts(
  BuildContext context, {
  required List<FileEntry> entries,
  required List<FileEntry> existing,
  required String folder,
}) async {
  final taken = {for (final entry in existing) entry.name.toLowerCase(): entry};
  final plan = <FileEntry, String>{};
  final conflicts = <(FileEntry, FileEntry)>[];
  for (final entry in entries) {
    final other = taken[entry.name.toLowerCase()];
    if (other == null) {
      plan[entry] = 'rename';
    } else {
      conflicts.add((entry, other));
    }
  }
  ConflictChoice? remembered;
  for (final (index, (entry, other)) in conflicts.indexed) {
    var choice = remembered;
    if (choice == null) {
      if (!context.mounted) return null;
      final answer = await showOUDialog<ConflictAnswer>(
        context,
        builder: (_) => ConflictDialog(
          folder: folder,
          incoming: entry,
          existing: other,
          remaining: conflicts.length - index - 1,
        ),
      );
      if (answer == null) return null;
      choice = answer.choice;
      if (answer.applyToRest) remembered = choice;
    }
    // A file and a folder can't replace each other; keep both instead.
    final replaceable = entry.directory == other.directory;
    switch (choice) {
      case ConflictChoice.skip:
        break;
      case ConflictChoice.keepBoth:
        plan[entry] = 'rename';
      case ConflictChoice.replace:
        plan[entry] = replaceable ? 'overwrite' : 'rename';
    }
  }
  return plan;
}

/// Sends [entries] from one side to [destination] on the other, asking about
/// name conflicts first. Returns how many items were queued, or null when
/// nothing was sent (dismissed or failed; failures are passed to [report]).
Future<int?> startTransfer(
  BuildContext context,
  FileTransferService service, {
  required bool fromRemote,
  required List<FileEntry> entries,
  required String destination,
  required void Function(Object error) report,
}) async {
  final items = entries.where((entry) => entry.transferable).toList();
  if (items.isEmpty) return null;
  final target = fromRemote ? service.local : service.remote;
  List<FileEntry> existing;
  try {
    existing = await service.entriesOf(target, destination);
  } catch (_) {
    // Without a listing the backend still renames on conflict.
    existing = const [];
  }
  if (!context.mounted) return null;
  final s = S.of(context);
  final plan = await resolveConflicts(
    context,
    entries: items,
    existing: existing,
    folder: folderLabel(s, target, destination),
  );
  if (plan == null) return null;
  if (plan.isEmpty) {
    if (context.mounted) {
      showOUToast(context, s.fileNothingToSend);
    }
    return null;
  }
  try {
    for (final policy in const ['rename', 'overwrite']) {
      final group = [
        for (final MapEntry(:key, :value) in plan.entries)
          if (value == policy) key.toItem(),
      ];
      if (group.isEmpty) continue;
      await service.enqueue(
        fromRemote: fromRemote,
        items: group,
        destination: destination,
        conflict: policy,
      );
    }
  } catch (e) {
    report(e);
    return null;
  }
  return plan.length;
}
