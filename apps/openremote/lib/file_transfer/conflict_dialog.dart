// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../strings.dart';
import 'file_common.dart';
import 'file_transfer_service.dart';

/// What to do with an item whose name already exists at the destination.
enum ConflictChoice { skip, keepBoth, replace }

typedef ConflictAnswer = ({ConflictChoice choice, bool applyToRest});

/// "「folder」里已有 name": compares both items and asks to skip, keep
/// both or replace. [remaining] is how many other conflicts follow.
class ConflictDialog extends StatefulWidget {
  const ConflictDialog({
    super.key,
    required this.folder,
    required this.incoming,
    required this.existing,
    required this.remaining,
  });

  final String folder;
  final FileEntry incoming;
  final FileEntry existing;
  final int remaining;

  @override
  State<ConflictDialog> createState() => _ConflictDialogState();
}

class _ConflictDialogState extends State<ConflictDialog> {
  bool _applyToRest = false;

  void _answer(ConflictChoice choice) =>
      Navigator.pop<ConflictAnswer>(context, (
        choice: choice,
        applyToRest: _applyToRest,
      ));

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final folder = widget.incoming.directory && widget.existing.directory;
    return ORDialog(
      title: s.fileConflictTitle(widget.folder, widget.incoming.name),
      width: 460,
      closeTooltip: s.cancel,
      actions: [
        ORButton(
          label: s.fileSkip,
          variant: ORButtonVariant.secondary,
          onPressed: () => _answer(ConflictChoice.skip),
        ),
        ORButton(
          label: s.fileKeepBoth,
          variant: ORButtonVariant.secondary,
          onPressed: () => _answer(ConflictChoice.keepBoth),
        ),
        ORButton(
          label: s.fileReplace,
          onPressed: () => _answer(ConflictChoice.replace),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _side(context, s.fileConflictIncoming, widget.incoming, c.accent),
          const SizedBox(height: ORSpace.sm),
          _side(context, s.fileConflictExisting, widget.existing, c.textSecondary),
          if (folder) ...[
            const SizedBox(height: ORSpace.sm),
            Text(
              s.fileConflictFolderHint,
              style: t.caption.copyWith(color: c.textSecondary),
            ),
          ],
          if (widget.remaining > 0) ...[
            const SizedBox(height: ORSpace.md),
            ORPressable(
              onTap: () => setState(() => _applyToRest = !_applyToRest),
              semanticLabel: s.fileApplyToRest(widget.remaining),
              builder: (context, _) => Row(
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: ORCheckbox(
                      value: _applyToRest,
                      onChanged: (value) =>
                          setState(() => _applyToRest = value),
                    ),
                  ),
                  const SizedBox(width: ORSpace.sm),
                  Expanded(
                    child: Text(
                      s.fileApplyToRest(widget.remaining),
                      style: t.label,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _side(BuildContext context, String title, FileEntry entry, Color tint) {
    final c = context.or.colors;
    final t = context.or.text;
    return Container(
      padding: const EdgeInsets.all(ORSpace.md),
      decoration: BoxDecoration(
        color: c.surfaceMuted,
        borderRadius: BorderRadius.circular(ORRadius.md),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Icon(
            entryIcon(entry),
            size: 28,
            opticalSize: AppIcons.opticalSizeFor(28),
            color: tint,
          ),
          const SizedBox(width: ORSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.caption.copyWith(color: c.textSecondary)),
                const SizedBox(height: 2),
                Text(
                  [
                    if (!entry.directory) displayBytes(entry.size),
                    displayTime(entry.modified),
                  ].join(' · '),
                  style: t.label,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
