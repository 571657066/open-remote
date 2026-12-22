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
import 'session_security.dart';
import 'session_unlock.dart';

class SessionSecurityPopover extends StatelessWidget {
  const SessionSecurityPopover({super.key, required this.state, this.unlock, this.onUnlock});
  final SessionSecurity state;
  final SessionUnlock? unlock;
  final VoidCallback? onUnlock;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    return ListenableBuilder(
      listenable: Listenable.merge([state, unlock]),
      builder: (context, _) {
        Widget row(IconData icon, String title, String status, Widget control) => Padding(
              padding: const EdgeInsets.symmetric(vertical: ORSpace.md),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 18, color: c.textPrimary)),
                const SizedBox(width: ORSpace.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: t.bodyStrong),
                    const SizedBox(height: 2),
                    Text(status, style: t.caption.copyWith(color: c.textSecondary)),
                  ]),
                ),
                const SizedBox(width: ORSpace.md),
                control,
              ]),
            );
        final privacyLabel = switch (state.privacy) {
          'black' => s.blackScreen,
          'blur' => s.blurScreen,
          _ => s.off,
        };
        return ORPopoverCard(
          width: 320,
          padding: const EdgeInsets.fromLTRB(ORSpace.lg, ORSpace.md, ORSpace.lg, ORSpace.sm),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(s.securityState, style: t.headline)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: ORSpace.sm, vertical: 3),
                decoration: BoxDecoration(
                  color: (state.needsAttention ? c.warning : c.online).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(ORRadius.pill),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(state.needsAttention ? AppIcons.securityWarning : AppIcons.verifiedUser,
                      size: 14, color: state.needsAttention ? c.warning : c.online),
                  const SizedBox(width: 4),
                  Text(state.needsAttention ? s.needsAttention : s.protected,
                      style: t.caption.copyWith(
                          color: state.needsAttention ? c.warning : c.online, fontWeight: FontWeight.w600)),
                ]),
              ),
            ]),
            const SizedBox(height: ORSpace.xs),
            const ORDivider(),
            if (unlock?.applicable == true && onUnlock != null) ...[
              row(AppIcons.lockOpen, s.autoUnlock, unlock!.label(s),
                ORButton(label: s.settings, size: ORButtonSize.small,
                  variant: ORButtonVariant.ghost, onPressed: onUnlock)),
              const ORDivider(),
            ],
            row(
              AppIcons.visibilityOff,
              s.privacyMode,
              !state.can('privacy')
                  ? s.unsupportedOnRemote
                  : state.needsAttention
                      ? s.unprotected
                      : s.privacyBlocksInput,
              Builder(
                builder: (anchor) => ORSelectField(
                  value: privacyLabel,
                  onTap: () => showOUPopover<void>(anchor, builder: (context) => ORMenuPanel(
                        width: 160,
                        entries: [
                          for (final (v, l) in [('off', s.off), ('black', s.blackScreen), ('blur', s.blurScreen)])
                            ORMenuItem(
                              label: l,
                              checked: state.privacy == v,
                              enabled: state.can('privacy') && (v != 'blur' || state.can('blur')),
                              onTap: () {
                                state.update(() => state.privacy = v);
                                Navigator.pop(context);
                              },
                            ),
                        ],
                      )),
                ),
              ),
            ),
            const ORDivider(),
            row(
                AppIcons.volumeOff,
                s.muteRemote,
                !state.can('mute') ? s.unsupportedOnRemote : state.muted ? s.mutedState : s.notMuted,
                ORSwitch(
                    value: state.muted,
                    onChanged: state.can('mute') ? (v) => state.update(() => state.muted = v) : null)),
            if (state.can('volume') && state.volume != null) ...[
              const ORDivider(),
              _VolumeRow(state: state),
            ],
            const ORDivider(),
            row(
                AppIcons.lock,
                s.autoLock,
                !state.can('lock') ? s.unsupportedOnRemote : state.autoLock ? s.autoLockOn : s.autoLockOff,
                ORSwitch(
                    value: state.autoLock,
                    onChanged: state.can('lock') ? (v) => state.update(() => state.autoLock = v) : null)),
          ]),
        );
      },
    );
  }
}

/// The host's output volume; sent when the drag ends.
class _VolumeRow extends StatefulWidget {
  const _VolumeRow({required this.state});
  final SessionSecurity state;

  @override
  State<_VolumeRow> createState() => _VolumeRowState();
}

class _VolumeRowState extends State<_VolumeRow> {
  double? _dragging;
  int _lastNonZero = 80;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final value = _dragging ?? (widget.state.volume ?? 0).toDouble();
    final muted = value <= 0;
    if (!muted) _lastNonZero = value.round().clamp(1, 100);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ORSpace.sm),
      child: Row(children: [
        ORPressable(
          onTap: () => widget.state.update(() {}, setVolume: muted ? _lastNonZero : 0),
          semanticLabel: s.remoteVolume,
          builder: (context, st) => AnimatedContainer(
            duration: ORMotion.fast,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: st.pressed
                  ? c.pressed
                  : st.hovered
                      ? c.hover
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(ORRadius.sm),
            ),
            child: Icon(
              muted ? AppIcons.volumeOff : AppIcons.volumeUp,
              size: 18,
              color: muted ? c.textSecondary : c.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: ORSpace.sm + 2),
        Text(s.remoteVolume, style: t.bodyStrong),
        const SizedBox(width: ORSpace.md),
        Expanded(
          child: ORSlider(
            value: value.clamp(0, 100),
            max: 100,
            semanticLabel: s.remoteVolume,
            onChanged: (v) => setState(() => _dragging = v),
            onChangeEnd: (v) {
              setState(() => _dragging = null);
              widget.state.update(() {}, setVolume: v.round());
            },
          ),
        ),
        const SizedBox(width: ORSpace.xs),
        SizedBox(
          width: 34,
          child: Text('${value.round()}%', textAlign: TextAlign.end, style: t.caption.copyWith(color: c.textSecondary)),
        ),
      ]),
    );
  }
}
