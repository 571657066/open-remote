// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets('ORNativeBlurScope tracks elevated menus and popovers and clears on close', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final history = <List<ORBlurPanel>>[];
    final blur = ORNativeBlurController(onPanels: history.add);
    addTearDown(blur.dispose);

    var menuVisible = false;
    late StateSetter setHostState;
    late BuildContext anchorContext;

    await tester.pumpWidget(
      ORPlatformScope(
        profile: ORPlatformProfile.forHost(ORHost.macos26).withNativeBackdrop(true),
        child: MaterialApp(
          theme: ORTheme.build(brightness: Brightness.dark),
          builder: (context, child) =>
              ORNativeBlurScope(controller: blur, child: child!),
          home: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return Scaffold(
                body: Stack(
                  children: [
                    Positioned(
                      top: 12,
                      left: 200,
                      child: Builder(
                        builder: (ctx) {
                          anchorContext = ctx;
                          return const SizedBox(width: 40, height: 30);
                        },
                      ),
                    ),
                    Positioned(
                      top: 50,
                      right: 12,
                      child: OROpticalReveal(
                        visible: menuVisible,
                        child: const ORMenuPanel(
                          width: 240,
                          entries: [
                            ORMenuItem(label: 'Quality'),
                            ORMenuItem(label: 'Display'),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Activate native blur (simulating macOS AppKitView mounted).
    blur.active = true;
    await tester.pumpAndSettle();
    expect(history, isEmpty);

    // Opening the menu reveals native blur panels and skips Flutter BackdropFilter.
    setHostState(() => menuVisible = true);
    await tester.pumpAndSettle();
    expect(history, isNotEmpty);
    expect(history.last, hasLength(1));
    expect(history.last.single.rect.width, closeTo(240, 2));
    expect(history.last.single.opacity, closeTo(1.0, 0.01));
    expect(find.byType(BackdropFilter), findsNothing);

    // Closing the menu clears all native blur panels once the optical fade ends.
    setHostState(() => menuVisible = false);
    await tester.pumpAndSettle();
    expect(history.last, isEmpty);

    // Opening a popover card with arrow registers its body rect (inset by arrow height).
    showOUPopover<void>(
      anchorContext,
      alignRight: false,
      builder: (_) => const ORPopoverCard(
        width: 300,
        child: SizedBox(height: 120, child: Text('Network')),
      ),
    );
    await tester.pumpAndSettle();
    expect(history.last, hasLength(1));
    expect(history.last.single.rect.width, closeTo(300, 2));
    expect(history.last.single.radius, closeTo(ORRadius.lg, 0.5));
    expect(find.byType(BackdropFilter), findsNothing);

    // Deactivating native blur immediately clears panels and restores Flutter BackdropFilter.
    blur.active = false;
    await tester.pumpAndSettle();
    expect(history.last, isEmpty);
    expect(find.byType(BackdropFilter), findsOneWidget);

    Navigator.of(anchorContext).pop();
    await tester.pumpAndSettle();
  });
}
