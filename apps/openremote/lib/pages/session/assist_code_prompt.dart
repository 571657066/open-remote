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

import '../../strings.dart';

String? assistCodeError(BuildContext context, Map<String, Object?> event) {
  final s = S.of(context);
  final error = event['error'];
  return switch (event['errorCode']) {
    'assist_favorite_code_invalid' => s.savedAssistCodeExpired,
    'assist_code_invalid' => s.assistCodeInvalid,
    'assist_code_required' => s.assistCodeRequired,
    _ when error == '收藏的设备验证码已失效，请重新输入' => s.savedAssistCodeExpired,
    _ => null,
  };
}

Future<(String, bool)?> showAssistCodePrompt(
  BuildContext context, {
  required String deviceName,
  required bool canSave,
  bool save = false,
  bool allowEmpty = false,
  String? problem,
}) {
  var code = '';
  return showOUDialog<(String, bool)>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final s = S.of(context);
        final t = context.or.text;
        return ORDialog(
          title: problem == null ? s.connectFavorite : s.enterPartnerCode,
          width: 420,
          closeTooltip: s.cancel,
          actions: [
            ORButton(
              label: s.cancel,
              variant: ORButtonVariant.secondary,
              onPressed: () => Navigator.pop(context),
            ),
            ORButton(
              label: s.connect,
              onPressed: allowEmpty || code.isNotEmpty
                  ? () =>
                        Navigator.pop(context, (code, save && code.isNotEmpty))
                  : null,
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(deviceName, style: t.bodyStrong),
              if (problem != null) ...[
                const SizedBox(height: ORSpace.sm),
                Text(problem, style: t.label),
              ],
              const SizedBox(height: ORSpace.md),
              if (allowEmpty) ...[
                Text(s.partnerCodeOptional, style: t.label),
                const SizedBox(height: ORSpace.xs),
              ],
              AssistVerificationField(
                onChanged: (value) => setState(() => code = value),
              ),
              if (canSave) ...[
                const SizedBox(height: ORSpace.md),
                Row(
                  children: [
                    Expanded(child: Text(s.updateSavedCode, style: t.label)),
                    ORSwitch(
                      value: save,
                      onChanged: (value) => setState(() => save = value),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    ),
  );
}

/// Shared by the initial phone connection form and session verification retry.
/// A temporary or fixed code can contain letters, not only digits.
class AssistVerificationField extends StatefulWidget {
  const AssistVerificationField({
    super.key,
    this.controller,
    this.focusNode,
    this.onChanged,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;

  @override
  State<AssistVerificationField> createState() =>
      _AssistVerificationFieldState();
}

class _AssistVerificationFieldState extends State<AssistVerificationField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ORTextField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      placeholder: s.enterPartnerCode,
      prefixIcon: AppIcons.vpnKey,
      obscure: _hidden,
      onChanged: (value) => widget.onChanged?.call(value.trim()),
      suffix: context.or.metrics.isMobileLayout
          ? ORIconButton(
              icon: _hidden
                  ? AppIcons.visibility
                  : AppIcons.visibilityOff,
              tooltip: _hidden ? s.showCode : s.hideCode,
              onPressed: () => setState(() => _hidden = !_hidden),
            )
          : null,
    );
  }
}
