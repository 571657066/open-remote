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

import 'dart:convert';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/phone_session.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/virtual_keys.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _names = (
  standard: 'Standard',
  wasd: 'WASD game',
  arrows: 'Arrow keys',
  empty: 'Empty',
);

void main() {
  group('layout model', () {
    test('round-trips through JSON and always keeps one toolbar handle', () {
      final layout = VKLayout(
        id: 'u1',
        name: 'Office',
        controls: const [
          VKControl(
            id: 'c0',
            type: VKType.combo,
            cx: .3,
            cy: .4,
            scale: 1.4,
            inputs: ['ControlLeft', 'KeyC'],
            trigger: VKTrigger.tap,
            label: 'Copy',
          ),
          VKControl(
            id: 'c1',
            type: VKType.dpad,
            dpad: VKDpad.arrows,
            cx: .1,
            cy: .7,
          ),
        ],
      );
      expect(
        layout.controls.where((c) => c.type == VKType.handle),
        hasLength(1),
      );
      final copy = VKLayout.fromJson(jsonDecode(jsonEncode(layout.toJson())))!;
      expect(copy.name, 'Office');
      expect(copy.controls, hasLength(3));
      final combo = copy.controls.first;
      expect(combo.inputs, ['ControlLeft', 'KeyC']);
      expect(combo.trigger, VKTrigger.tap);
      expect(combo.scale, 1.4);
      expect(combo.label, 'Copy');
      expect(copy.controls[1].dpad, VKDpad.arrows);
    });

    test('rejects controls whose inputs do not fit their type', () {
      Map<String, Object?> control(String type, List<String> inputs) => {
        'id': 'c',
        'type': type,
        'cx': .5,
        'cy': .5,
        'inputs': inputs,
      };
      expect(VKControl.fromJson(control('key', ['KeyQ'])), isNotNull);
      expect(VKControl.fromJson(control('key', ['MouseLeft'])), isNull);
      expect(VKControl.fromJson(control('mouse', ['KeyQ'])), isNull);
      expect(VKControl.fromJson(control('combo', ['KeyQ'])), isNull);
      expect(VKControl.fromJson(control('combo', ['KeyQ', 'KeyQ'])), isNull);
      expect(
        VKControl.fromJson(control('combo', ['ShiftLeft', 'MouseLeft'])),
        isNotNull,
      );
      expect(VKControl.fromJson(control('wheel', ['KeyQ'])), isNull);
      expect(
        VKControl.fromJson({
          ...control('key', ['KeyQ']),
          'cx': 2,
        }),
        isNull,
      );
    });

    test('library keeps the newest layout first and survives bad data', () {
      final library = VKLibrary();
      final builtIns = vkBuiltInLayouts(_names);
      library.put(builtIns[1].copyWith(id: 'a', builtIn: false));
      library.put(builtIns[2].copyWith(id: 'b', builtIn: false));
      library.put(library.byId('a')!.copyWith(name: 'Renamed'));
      final decoded = VKLibrary.decode(library.encode());
      expect(decoded.layouts.map((l) => l.id), ['a', 'b']);
      expect(decoded.layouts.first.name, 'Renamed');
      expect(VKLibrary.decode('not json').layouts, isEmpty);
      expect(VKLibrary.decode('[{"v":1}]').layouts, isEmpty);

      final shared = vkEncodeShared(decoded.layouts.last);
      expect(vkDecodeShared(shared)?.name, decoded.layouts.last.name);
      expect(vkDecodeShared('{"other":1}'), isNull);
    });
  });

  test('portrait and landscape keep their own places', () {
    const control = VKControl(
      id: 'k',
      type: VKType.key,
      cx: .8,
      cy: .5,
      inputs: ['KeyF'],
    );
    // Portrait falls back to the landscape place until moved there.
    expect(control.at(portrait: true).cx, .8);
    final moved = control.store(
      control.at(portrait: true).copyWith(cx: .3, cy: .9, scale: 1.4),
      portrait: true,
    );
    expect(moved.cx, .8);
    expect(moved.scale, 1);
    expect(moved.at(portrait: true).cx, .3);
    expect(moved.at(portrait: true).scale, 1.4);
    // A rebinding in either orientation is shared.
    final rebound = moved.store(
      moved.at(portrait: false).copyWith(inputs: ['KeyG']),
      portrait: false,
    );
    expect(rebound.at(portrait: true).inputs, ['KeyG']);
    expect(rebound.at(portrait: true).cx, .3);
    final restored = VKControl.fromJson(
      jsonDecode(jsonEncode(rebound.toJson())),
    )!;
    expect(restored.at(portrait: true).cy, .9);
    expect(restored.at(portrait: false).cy, .5);
  });

  testWidgets('default layout, layout switching, and in-place editing', (
    tester,
  ) async {
    const host = RemoteTarget(
      server: 'https://remote.example.com',
      token: 'test',
      source: 'source',
      target: 'keys-target',
      platform: 'windows',
    );
    const remote = MethodChannel('openremote_native/remote');
    final messenger = tester.binding.defaultBinaryMessenger;
    final inputs = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(remote, (call) async {
      if (call.method == 'viewerStart') {
        return {'id': 'mobile-keys', 'textureId': 1};
      }
      if (call.method == 'viewerInput') {
        final input = (call.arguments as Map)['input'] as Map<Object?, Object?>;
        if (const {'key', 'click'}.contains(input['kind'])) inputs.add(input);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(remote, null));
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(820, 410);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<void> start() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ORTheme.build(brightness: Brightness.dark),
          home: const PhoneSessionPage(
            deviceName: 'Keys PC',
            landscape: true,
            remote: host,
          ),
        ),
      );
      await tester.pump();
      for (final event in [
        {'kind': 'accepted', 'mode': 'control'},
        {'kind': 'video-size', 'width': 1920, 'height': 1080},
      ]) {
        await messenger.handlePlatformMessage(
          remote.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('viewerEvent', {'id': 'mobile-keys', 'event': event}),
          ),
          (_) {},
        );
        await tester.pump();
        if (event['kind'] == 'accepted') {
          // Still connecting: no keys or toolbar over the status screen.
          expect(find.byKey(const ValueKey('vk-pill')), findsNothing);
          expect(find.byType(ORPadMouseGlyph), findsNothing);
          expect(find.byType(ORSessionDock).hitTestable(), findsNothing);
        }
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('vk-pill')), findsOneWidget);
      expect(find.byType(ORSessionDock).hitTestable(), findsOneWidget);
    }

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    List<(Object?, Object?, Object?)> events() => [
      for (final input in inputs)
        (input['kind'], input['key'] ?? input['button'], input['down']),
    ];

    await start();
    // The standard layout: pointer ball, scroll strip, left and right buttons.
    expect(find.byType(ORPadCursor), findsOneWidget);
    expect(find.byType(ORPadWheel), findsOneWidget);
    expect(find.byType(ORPadMouseGlyph), findsNWidgets(3));
    final rightButton = find.ancestor(
      of: find.byWidgetPredicate(
        (w) => w is ORPadMouseGlyph && w.part == ORPadMousePart.right,
      ),
      matching: find.byType(ORPadButton),
    );
    final right = await tester.startGesture(tester.getCenter(rightButton));
    await tester.pump();
    expect(events(), [('click', 2, true)]);
    await right.up();
    await tester.pump();
    expect(events().last, ('click', 2, false));

    // Switch layouts from the pill's quick menu.
    final pill = find.byKey(const ValueKey('vk-pill'));
    final tabState = tester.state(
      find.ancestor(
        of: pill,
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
    );
    // The menu grows in from the tab instead of popping up, and the tab
    // itself stays put (no replayed entrance).
    await tester.tap(pill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('vk-quick-menu')),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(
      tester.state(
        find.ancestor(
          of: pill,
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
      ),
      same(tabState),
    );
    expect(find.byKey(const ValueKey('vk-quick-menu')), findsOneWidget);
    await tap(find.text('WASD game'));
    expect(find.byKey(const ValueKey('vk-quick-menu')), findsNothing);
    expect(find.byType(ORPadStick), findsOneWidget);
    expect(find.byType(ORPadCursor), findsNothing);

    // Holding the pill opens the editor; keys stop reaching the remote.
    await tester.longPress(pill);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vk-save')), findsOneWidget);
    inputs.clear();
    await tap(find.byKey(const ValueKey('vk-add')));
    await tap(find.byKey(const ValueKey('vk-palette-key')));
    await tap(find.byKey(const ValueKey('vk-key-KeyF')));
    expect(find.byTooltip('Unsaved'), findsOneWidget);
    expect(inputs, isEmpty);

    // Undo and redo the added key.
    final added = find.byKey(const ValueKey('vk-edit-c9'));
    expect(added, findsOneWidget);
    await tap(find.byKey(const ValueKey('vk-undo')));
    expect(added, findsNothing);
    await tap(find.byKey(const ValueKey('vk-redo')));
    expect(added, findsOneWidget);

    // Drag it somewhere else, then make it bigger.
    final before = tester.getCenter(added);
    await tester.drag(added, const Offset(-120, -60));
    await tester.pumpAndSettle();
    expect(tester.getCenter(added), isNot(before));
    final small = tester.getSize(added);
    await tester.drag(
      find.byKey(const ValueKey('vk-resize')),
      const Offset(30, 30),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(added).width, greaterThan(small.width));

    // Saving a built-in layout keeps a copy of your own.
    await tap(find.byKey(const ValueKey('vk-save')));
    expect(find.byKey(const ValueKey('vk-save')), findsNothing);
    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel('Virtual keys · WASD game copy'),
      findsOneWidget,
    );
    semantics.dispose();
    final store = await SharedPreferences.getInstance();
    final saved = VKLibrary.decode(store.getString(VKLibrary.storageKey));
    expect(saved.layouts.single.name, 'WASD game copy');
    expect(
      saved.layouts.single.controls.where((c) => c.inputs.contains('KeyF')),
      hasLength(1),
    );

    final key = find.widgetWithText(ORPadButton, 'F');
    final hold = await tester.startGesture(tester.getCenter(key));
    await tester.pump();
    expect(events(), [('key', 'KeyF', true)]);
    await hold.up();
    await tester.pump();
    expect(events().last, ('key', 'KeyF', false));

    // Cancelling an edited draft asks first and then restores the layout.
    await tester.longPress(pill);
    await tester.pumpAndSettle();
    await tap(find.byKey(const ValueKey('vk-edit-c9')));
    await tap(find.byKey(const ValueKey('vk-delete')));
    await tap(find.byKey(const ValueKey('vk-cancel')));
    await tap(find.byKey(const ValueKey('vk-discard')));
    expect(find.byKey(const ValueKey('vk-save')), findsNothing);
    expect(find.widgetWithText(ORPadButton, 'F'), findsOneWidget);

    // The choice of layout belongs to this device and survives a restart.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await start();
    final restarted = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel('Virtual keys · WASD game copy'),
      findsOneWidget,
    );
    restarted.dispose();
    expect(find.widgetWithText(ORPadButton, 'F'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the toolbar hides from its own button and comes back', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(820, 410);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.dark),
        home: const PhoneSessionPage(deviceName: 'Preview', landscape: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ORPadHandle), findsNothing);
    final dock = find.byType(ORSessionDock);
    final viewport = find.byKey(const ValueKey('phone-session-viewport'));
    final shown = tester.getTopLeft(dock);
    final picture = tester.getRect(viewport);

    await tester.tap(find.descendant(of: dock, matching: find.text('Hide')));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(dock).dx, greaterThan(shown.dx));
    // The picture stays where it was.
    expect(tester.getRect(viewport), picture);
    final handle = find.byType(ORPadHandle);
    expect(handle, findsOneWidget);

    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(dock), shown);
    expect(tester.getRect(viewport), picture);
    expect(handle, findsNothing);
    // It stays until hidden again.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(dock), shown);
    expect(tester.takeException(), isNull);
  });
}
