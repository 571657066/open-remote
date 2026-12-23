// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
