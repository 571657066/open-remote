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

/// The compatibility check can delay the viewer while the session UI is open.
class SessionConnection {
  const SessionConnection({
    this.enabled = true,
    this.generation = 0,
    this.notice,
  });

  final bool enabled;
  final int generation;
  final SessionNotice? notice;
}

class SessionNotice {
  const SessionNotice(
    this.label, {
    required this.coversPicture,
    required this.busy,
    this.progress,
    this.actionLabel,
    this.onAction,
    this.onClose,
  });

  final String label;
  final bool coversPicture;
  final bool busy;
  final int? progress;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onClose;
}

class SessionNoticeActions extends StatelessWidget {
  const SessionNoticeActions({
    super.key,
    required this.notice,
    required this.closeLabel,
  });

  final SessionNotice notice;
  final String closeLabel;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: ORSpace.sm,
    runSpacing: ORSpace.sm,
    children: [
      if (notice.onAction case final action?)
        ORButton(
          label: notice.actionLabel!,
          size: ORButtonSize.small,
          onPressed: action,
        ),
      if (notice.onClose case final close?)
        ORButton(
          label: closeLabel,
          size: ORButtonSize.small,
          variant: ORButtonVariant.secondary,
          onPressed: close,
        ),
    ],
  );
}

class SessionNoticeBanner extends StatelessWidget {
  const SessionNoticeBanner({super.key, required this.notice});

  final SessionNotice notice;

  @override
  Widget build(BuildContext context) => ORGlass.popover(
    padding: const EdgeInsets.symmetric(
      horizontal: ORSpace.md,
      vertical: ORSpace.sm,
    ),
    child: Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: ORSpace.sm,
      runSpacing: ORSpace.sm,
      children: [
        Text(
          notice.label,
          textAlign: TextAlign.center,
          style: context.or.text.body.copyWith(color: context.or.colors.textPrimary),
        ),
        if (notice.onAction case final action?)
          ORButton(
            label: notice.actionLabel!,
            size: ORButtonSize.small,
            onPressed: action,
          ),
      ],
    ),
  );
}
