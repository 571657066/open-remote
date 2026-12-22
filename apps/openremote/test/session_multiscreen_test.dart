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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/pages/session/session_displays.dart';
import 'package:openremote_app/pages/session/session_multiscreen.dart';
import 'package:openremote_app/strings.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

class _FakeViewer implements ORRemoteViewer {
  final commands = <Map<String, Object?>>[];
  int releases = 0;

  @override
  bool get unifiedDetachedWindows => false;

  @override
  void releaseAll() => releases++;

  @override
  void displayCommand(Map<String, Object?> command) => commands.add(command);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

const wire = {
  'epoch': 7,
  'tiles': [
    {'id': 'a', 'slot': 0, 'x': 0, 'y': 0, 'width': 1920, 'height': 1080},
    {
      'id': 'b',
      'slot': 1,
      'x': -1080,
      'y': -360,
      'width': 1080,
      'height': 1920,
    },
  ],
};

void main() {
  test(
    'combined coordinates keep negative origins, gaps and portrait bounds',
    () {
      final layout = MultiScreenLayout.fromEvent(wire, {'1': 47})!;
      expect(layout.bounds, const Rect.fromLTWH(-1080, -360, 3000, 1920));
      const picture = Rect.fromLTWH(60, 40, 600, 384);
      expect(
        layout.rectFor(layout.tiles[0], picture),
        const Rect.fromLTWH(276, 112, 384, 216),
      );
      expect(
        layout.rectFor(layout.tiles[1], picture),
        const Rect.fromLTWH(60, 40, 216, 384),
      );
      expect(layout.pointer(const Offset(168, 232), picture), {
        'targetDisplay': 'b',
        'multiScreenEpoch': 7,
        'x': .5,
        'y': .5,
      });
      expect(
        layout.pointer(const Offset(468, 220), picture)?['targetDisplay'],
        'a',
      );
      expect(layout.pointer(const Offset(620, 70), picture), isNull);
      final release = layout.pointer(
        const Offset(620, 70),
        picture,
        release: true,
      );
      expect(release?['targetDisplay'], 'a');
      expect(release?['y'], 0);
      expect(MultiScreenLayout.fromEvent(wire, {}), isNull);
    },
  );

  testWidgets('mosaic uses separate playable texture surfaces', (tester) async {
    final layout = MultiScreenLayout.fromEvent(wire, {'1': 47})!;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 600,
            height: 384,
            child: MultiScreenPicture(layout: layout, mainTexture: 31),
          ),
        ),
      ),
    );
    Finder texture(int id) => find.byWidgetPredicate(
      (widget) => widget is Texture && widget.textureId == id,
    );
    expect(tester.getRect(texture(31)), const Rect.fromLTWH(216, 72, 384, 216));
    expect(tester.getRect(texture(47)), const Rect.fromLTWH(0, 0, 216, 384));
  });

  test('desktop controller transitions between split, merged, and single', () {
    final viewer = _FakeViewer();
    final multi = SessionMultiScreen(desktop: true)..bind(viewer);
    addTearDown(multi.dispose);

    multi.receive({'kind': 'multiscreen-state', 'multiscreen': {'available': true}});
    expect(multi.available, isTrue);
    expect(multi.mode, MultiScreenMode.single);

    multi.choose(MultiScreenMode.split);
    expect(multi.pending, isTrue);
    expect(viewer.commands.last, {'kind': 'multiscreen-set', 'enabled': true});

    multi.receive({
      'kind': 'multiscreen-state',
      'multiscreen': {'available': true, ...wire},
      'textures': {'1': 47},
    });
    expect(multi.pending, isFalse);
    expect(multi.split, isTrue);
    expect(multi.epoch, 7);
    expect(multi.tiles.length, 2);
    expect(viewer.commands.last['slots'], [1]);

    multi.choose(MultiScreenMode.merged);
    expect(multi.split, isFalse);
    expect(multi.merged?.epoch, 7);
    expect(viewer.commands.last, {'kind': 'multiscreen-presentation', 'enabled': false});

    multi.choose(MultiScreenMode.split);
    expect(multi.split, isTrue);
    expect(viewer.commands.last['slots'], [1]);

    multi.receive({'kind': 'multiscreen-window-closed'});
    expect(multi.mode, MultiScreenMode.single);
    expect(multi.split, isFalse);
    expect(viewer.commands.last, {'kind': 'multiscreen-set', 'enabled': false});
  });

  test('closing one detached screen keeps its sibling and rejects stale close events', () {
    final viewer = _FakeViewer();
    final multi = SessionMultiScreen(desktop: true)..bind(viewer);
    addTearDown(multi.dispose);
    multi.updateDisplays({'a':'主屏','b':'虚拟屏 2','c':'副屏'},'a');
    multi.receive({'kind':'multiscreen-state','multiscreen':{'available':true}});
    multi.detach('a');
    multi.receive({'kind':'multiscreen-state','multiscreen':{'available':true,'epoch':7,'tiles':[
      ...wire['tiles'] as List,
      {'id':'c','slot':2,'x':1920,'y':0,'width':1280,'height':720}
    ]},'textures':{'1':47,'2':48}});
    expect(multi.mainTile?.texture,47);
    multi.detach('c');
    expect(viewer.commands.last['slots'],[0,2]);
    multi.receive({'kind':'multiscreen-window-closed','slot':0,'epoch':6});
    expect(multi.layout.outside,{'a','c'});
    multi.receive({'kind':'multiscreen-window-closed','slot':0,'epoch':7});
    expect(multi.layout.outside,{'c'});
    expect(viewer.commands.last['slots'],[2]);
    multi.selectTab('a');
    expect(multi.mainTile?.id,'a');
    multi.receive({'kind':'multiscreen-window-closed','slot':2,'epoch':7});
    expect(multi.mode,MultiScreenMode.single);
    expect(viewer.commands.where((c)=>c['kind']=='multiscreen-set').length,2);
  });

  testWidgets('restore waits for committed topology and retries one early rejection', (tester) async {
    final viewer = _FakeViewer();
    final multi = SessionMultiScreen(desktop:true)..bind(viewer)..restoreLayout='all';
    addTearDown(multi.dispose);
    const names={'a':'Primary','b':'Second'};
    multi.updateDisplays(names,'a',busy:true);
    multi.receive({'kind':'multiscreen-state','multiscreen':{'available':true}});
    await tester.pump(const Duration(seconds:2));
    expect(viewer.commands,isEmpty);
    multi.updateDisplays(names,'b');
    await tester.pump(const Duration(seconds:1));
    expect(multi.pending,isTrue);
    multi.receive({'kind':'multiscreen-state','multiscreen':{'available':true,'error':'busy'}});
    await tester.pump(const Duration(seconds:2));
    expect(viewer.commands.where((c)=>c['kind']=='multiscreen-set').length,2);
    multi.receive({'kind':'multiscreen-state','multiscreen':{'available':true,...wire},'textures':{'1':47}});
    expect(multi.layout.outside,{'a'});
    expect(multi.mainTile?.id,'b');
  });

  test('mobile controller does not allow split windows', () {
    final viewer = _FakeViewer();
    final multi = SessionMultiScreen(desktop: false)..bind(viewer);
    addTearDown(multi.dispose);
    multi.receive({'kind': 'multiscreen-state', 'multiscreen': {'available': true}});
    multi.choose(MultiScreenMode.split);
    expect(multi.mode, MultiScreenMode.single);
    expect(viewer.commands, isEmpty);
  });

  testWidgets('session display menu exposes split and merged modes on desktop', (tester) async {
    final viewer = _FakeViewer();
    final multi = SessionMultiScreen(desktop: true)..bind(viewer);
    final displays = SessionDisplays()
      ..handle({
        'kind': 'display-list',
        'current': 'a',
        'displays': [
          {'id': 'a', 'name': 'Screen 1', 'width': 1920, 'height': 1080, 'primary': true},
          {'id': 'b', 'name': 'Screen 2', 'width': 1920, 'height': 1080, 'primary': false},
        ],
      });
    addTearDown(multi.dispose);
    addTearDown(displays.dispose);
    multi.receive({'kind': 'multiscreen-state', 'multiscreen': {'available': true}});

    MultiScreenMode? chosen;
    late List<ORMenuEntry> entries;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ORTheme.build(brightness: Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              final s = S.of(context);
              entries = displays.menu(
                s,
                stats: const RemoteStats(),
                nextShortcut: '⌥⌘N',
                control: true,
                multiScreen: multi,
                onMultiScreen: (mode) => chosen = mode,
                onResolution: (_) {},
                onPhysicalMode: (_) {},
                onCustomResolution: (_) {},
              );
              final layout = entries.whereType<ORMenuItem>().singleWhere((item) => item.label == s.multiScreen);
              return ORMenuPanel(entries: layout.children!, width: 260);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('标签切换'), findsOneWidget);
    expect(find.text('每屏一个窗口'), findsOneWidget);
    expect(find.text('拼成一张'), findsOneWidget);

    await tester.tap(find.text('每屏一个窗口'));
    await tester.pump();
    expect(chosen, MultiScreenMode.split);
  });
}
