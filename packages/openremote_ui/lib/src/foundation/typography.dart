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

import 'tokens.dart';

/// Type scale in the bundled HarmonyOS Sans SC; system CJK faces only as
/// fallback for characters it lacks.
@immutable
class ORTextStyles extends ThemeExtension<ORTextStyles> {
  const ORTextStyles({
    required this.display,
    required this.title,
    required this.headline,
    required this.body,
    required this.bodyStrong,
    required this.label,
    required this.caption,
    required this.mono,
  });

  factory ORTextStyles.from(ORColors c) {
    TextStyle s(double size, FontWeight w, Color color, {double h = 1.35}) =>
        TextStyle(
          fontSize: size,
          fontWeight: w,
          color: color,
          height: h,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          letterSpacing: 0,
        );
    return ORTextStyles(
      display: s(30, FontWeight.w700, c.textPrimary, h: 1.2),
      title: s(20, FontWeight.w600, c.textPrimary, h: 1.25),
      headline: s(16, FontWeight.w600, c.textPrimary),
      body: s(14, FontWeight.w400, c.textPrimary),
      bodyStrong: s(14, FontWeight.w600, c.textPrimary),
      label: s(13, FontWeight.w500, c.textSecondary),
      caption: s(12, FontWeight.w400, c.textTertiary),
      mono: s(11, FontWeight.w500, c.textPrimary, h: 1.3).copyWith(
        fontFamily: 'Menlo',
        fontFamilyFallback: const ['Consolas', 'Roboto Mono', 'monospace'],
      ),
    );
  }

  /// Bundled HarmonyOS Sans SC (400–700), the same on every
  /// platform. Package-qualified so apps using this package find it.
  static const fontFamily = 'packages/openremote_ui/HarmonyOS Sans SC';

  /// Characters the bundled font lacks (macOS shortcut symbols ⌘⌥⌃⇧, emoji,
  /// rare CJK) fall back to platform system and symbol faces.
  static const List<String> fontFallback = [
    'PingFang SC',
    '.AppleSystemUIFont',
    'Apple Symbols',
    'Segoe UI Symbol',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
    'Noto Sans SC',
  ];

  final TextStyle display;
  final TextStyle title;
  final TextStyle headline;
  final TextStyle body;
  final TextStyle bodyStrong;
  final TextStyle label;
  final TextStyle caption;
  final TextStyle mono;

  @override
  ORTextStyles copyWith() => this;

  @override
  ORTextStyles lerp(covariant ORTextStyles? other, double t) {
    if (other == null) return this;
    TextStyle l(TextStyle a, TextStyle b) => TextStyle.lerp(a, b, t)!;
    return ORTextStyles(
      display: l(display, other.display),
      title: l(title, other.title),
      headline: l(headline, other.headline),
      body: l(body, other.body),
      bodyStrong: l(bodyStrong, other.bodyStrong),
      label: l(label, other.label),
      caption: l(caption, other.caption),
      mono: l(mono, other.mono),
    );
  }
}
