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

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Size class. Use isMobileLayout for navigation and touch behaviour.
enum ORFormFactor { phone, tablet, desktop }

/// Size metrics that differ between touch-first and pointer-first layouts.
@immutable
class ORMetrics {
  const ORMetrics._({
    required this.formFactor,
    this.isMobileLayout = false,
    required this.listRowHeight,
    required this.sidebarRowHeight,
    required this.pagePadding,
    required this.cardRadius,
    required this.pageTitleSize,
    required this.iconSize,
  });

  static const double phoneMaxWidth = 640;
  static const double tabletMaxWidth = 960;

  static const _phone = ORMetrics._(
    formFactor: ORFormFactor.phone,
    isMobileLayout: true,
    listRowHeight: 52,
    sidebarRowHeight: 44,
    pagePadding: ORSpace.lg,
    cardRadius: ORRadius.group,
    pageTitleSize: 22,
    iconSize: 22,
  );

  static const _tablet = ORMetrics._tabletSize(mobile: false);
  static const _mobileTablet = ORMetrics._tabletSize(mobile: true);

  const ORMetrics._tabletSize({required bool mobile})
    : this._(
        isMobileLayout: mobile,
        formFactor: ORFormFactor.tablet,
        listRowHeight: 52,
        sidebarRowHeight: 40,
        pagePadding: ORSpace.xl,
        cardRadius: ORRadius.lg,
        pageTitleSize: 24,
        iconSize: 20,
      );

  static const _desktop = ORMetrics._(
    formFactor: ORFormFactor.desktop,
    listRowHeight: 44,
    sidebarRowHeight: 38,
    pagePadding: ORSpace.xxl,
    cardRadius: ORRadius.lg,
    pageTitleSize: 20,
    iconSize: 18,
  );

  final ORFormFactor formFactor;
  final bool isMobileLayout;
  bool get isTablet => formFactor == ORFormFactor.tablet;
  final double listRowHeight;
  final double sidebarRowHeight;
  final double pagePadding;
  final double cardRadius;
  final double pageTitleSize;
  final double iconSize;

  bool get isPhone => formFactor == ORFormFactor.phone;
  bool get isDesktop => formFactor == ORFormFactor.desktop;

  static ORMetrics forWidth(double width) {
    if (width < phoneMaxWidth) return _phone;
    if (width < tabletMaxWidth) return _tablet;
    return _desktop;
  }

  static ORMetrics of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final mobileOS =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    if (mobileOS) {
      // Rotating a phone to landscape widens the screen past phoneMaxWidth,
      // but it is still a phone (shortestSide < 600). Tablets (iPad) stay tablet.
      return size.shortestSide < 600 ? _phone : _mobileTablet;
    }
    if (kIsWeb) return forWidth(size.width);
    return size.width < tabletMaxWidth ? _tablet : _desktop;
  }
}
