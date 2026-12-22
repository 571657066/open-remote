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

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../foundation/icons.dart';
import '../foundation/theme.dart';
import '../foundation/tokens.dart';
import 'pressable.dart';

/// Sign-in and account building blocks. Text always comes from the caller.

/// Shared Open Remote brand mark with an optional wordmark.
class ORBrandMark extends StatelessWidget {
  const ORBrandMark({super.key, this.size = 48, this.wordmark});
  final double size;
  final String? wordmark;

  @override
  Widget build(BuildContext context) {
    final mark = Image.asset(
      'assets/brand/mark.png',
      package: 'openremote_ui',
      width: size,
      height: size,
      excludeFromSemantics: true,
    );
    if (wordmark == null) return mark;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          mark,
          SizedBox(width: size * 0.22),
          Text(
            wordmark!,
            style: context.or.text.display.copyWith(
              fontSize: size * 0.62,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Underlined text field (account, password, email).
/// Password fields get an eye toggle.
class ORUnderlineField extends StatefulWidget {
  const ORUnderlineField({
    super.key,
    required this.placeholder,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.obscure = false,
    this.keyboardType,
    this.inputFormatters,
    this.autofocus = false,
    this.textInputAction,
    this.onSubmitted,
    this.trailing,
  });

  final String placeholder;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final bool obscure;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;

  @override
  State<ORUnderlineField> createState() => _OUUnderlineFieldState();
}

class _OUUnderlineFieldState extends State<ORUnderlineField> {
  late bool _hidden = widget.obscure;
  FocusNode? _ownedFocus;
  bool _focused = false;

  FocusNode get _focusNode => widget.focusNode ?? (_ownedFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focused = _focusNode.hasFocus;
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(ORUnderlineField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocus)?.removeListener(_onFocusChange);
      if (widget.focusNode != null) {
        _ownedFocus?.dispose();
        _ownedFocus = null;
      }
      _focused = _focusNode.hasFocus;
      _focusNode.addListener(_onFocusChange);
    }
  }

  void _onFocusChange() {
    final next = _focusNode.hasFocus;
    if (next != _focused && mounted) setState(() => _focused = next);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _ownedFocus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    final style = t.body.copyWith(fontWeight: FontWeight.w400, fontSize: 15);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focusNode,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                autofocus: widget.autofocus,
                obscureText: _hidden,
                keyboardType: widget.keyboardType,
                inputFormatters: widget.inputFormatters,
                textInputAction: widget.textInputAction,
                autocorrect: false,
                style: style,
                cursorColor: c.accent,
                cursorWidth: 1.5,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: widget.placeholder,
                  hintStyle: style.copyWith(color: c.textTertiary),
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: ORSpace.sm + 3,
                  ),
                ),
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: ORSpace.sm),
              widget.trailing!,
            ],
            if (widget.obscure)
              ORPressable(
                onTap: () => setState(() => _hidden = !_hidden),
                builder: (context, _) => Padding(
                  padding: const EdgeInsets.all(ORSpace.xs + 2),
                  child: Icon(
                    _hidden
                        ? AppIcons.visibilityOff
                        : AppIcons.visibility,
                    size: 18,
                    color: c.textTertiary,
                  ),
                ),
              ),
          ],
        ),
        SizedBox(
          height: 2,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 1,
                child: ColoredBox(
                  color: Color.lerp(
                    const Color(0x240F172A),
                    Colors.white.withValues(alpha: 0.16),
                    c.darkFactor,
                  )!,
                ),
              ),
              TweenAnimationBuilder<double>(
                tween: Tween(end: _focused ? 1.0 : 0.0),
                duration: ORMotion.normal,
                curve: ORMotion.standard,
                builder: (context, k, _) => FractionallySizedBox(
                  widthFactor: k,
                  child: ColoredBox(color: c.accent),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Large account header: avatar, title, "my account >" link and a trailing
/// action (scan).
class ORProfileHeader extends StatelessWidget {
  const ORProfileHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.trailing,
    this.avatarSize = 68,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final double avatarSize;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    return Row(
      children: [
        Expanded(
          child: ORPressable(
            onTap: onTap,
            semanticLabel: title,
            builder: (context, _) => Row(
              children: [
                ORPersonAvatar(size: avatarSize),
                SizedBox(width: context.or.metrics.isPhone ? ORSpace.md : ORSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.display.copyWith(
                          fontSize: context.or.metrics.isPhone ? 22 : 24,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.body.copyWith(fontSize: context.or.metrics.isPhone ? 13 : t.body.fontSize, color: c.textTertiary),
                            ),
                          ),
                          Icon(
                            AppIcons.chevronRight,
                            size: 18,
                            color: c.textTertiary,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// Accent circle with a white head-and-shoulders silhouette.
class ORPersonAvatar extends StatelessWidget {
  const ORPersonAvatar({super.key, this.size = 56});
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return ClipOval(
      child: Container(
        width: size,
        height: size,
        color: c.accent,
        child: Stack(
          children: [
            Positioned(
              left: size * 0.32,
              top: size * 0.2,
              width: size * 0.36,
              height: size * 0.4,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(size * 0.14),
                ),
              ),
            ),
            Positioned(
              left: size * 0.1,
              top: size * 0.68,
              width: size * 0.8,
              height: size * 0.6,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(size),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
