// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/file_transfer/conflict_dialog.dart';
import 'package:openremote_app/file_transfer/file_transfer_page.dart';
import 'package:openremote_app/file_transfer/file_transfer_service.dart';
import 'package:openremote_app/file_transfer/mobile_files_page.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_ui/openremote_ui.dart';

FileEntry _file(String folder, String name, {int size = 1024, int modTime = 1764000000}) =>
    FileEntry({
      'path': '$folder/$name',
      'name': name,
      'kind': 'file',
      'ext': name.split('.').last,
      'size': size,
      'modTime': modTime,
      'mutable': true,
    });

class _Files extends FileTransferService {
  _Files({List<FileEntry>? localEntries, List<Map<String, Object?>>? remoteEntries})
    : _remoteEntries = remoteEntries,
      super(
        const RemoteTarget(
          server: 'https://example.invalid',
          token: 'test',
          source: 'local',
          target: 'remote',
        ),
      ) {
    state = 'connected';
    local
      ..path = '/sandbox/local'
      ..writable = true
      ..entries =
          localEntries ??
          [
            FileEntry({
              'path': '/sandbox/local/report.pdf',
              'name': 'report.pdf',
              'kind': 'file',
              'mutable': true,
            }),
          ];
    if (remoteEntries == null) {
      remote
        ..path = computerPath
        ..entries = [
          FileEntry({
            'path': r'C:\',
            'name': 'System (C:)',
            'kind': 'drive',
            'mutable': false,
          }),
        ];
    } else {
      remote
        ..path = '/Work'
        ..writable = true
        ..entries = remoteEntries.map(FileEntry.new).toList();
    }
  }

  final List<Map<String, Object?>>? _remoteEntries;
  final commands = <(String, Map<String, Object?>)>[];

  @override
  Future<Map<String, dynamic>> request(
    String kind, [
    Map<String, Object?> params = const {},
  ]) async {
    commands.add((kind, params));
    if (kind == 'remote_list') {
      return {
        'list': {
          'path': _remoteEntries == null ? r'C:\' : params['path'],
          'parentPath': computerPath,
          'writable': true,
          'entries':
              _remoteEntries ??
              [
                {
                  'path': r'C:\Work',
                  'name': 'Work',
                  'kind': 'dir',
                  'mutable': true,
                  'writable': true,
                },
              ],
        },
      };
    }
    return {};
  }

  final taskCommands = <String>[];

  @override
  void taskCommand(String kind, [String? id]) => taskCommands.add(kind);

  List<Map<String, Object?>> get enqueued => [
    for (final (kind, params) in commands)
      if (kind == 'enqueue') params,
  ];

  void setTasks(List<Map<String, dynamic>> value) {
    tasks = value;
    notifyListeners();
  }
}

Future<void> _pumpPage(WidgetTester tester, FileTransferService service, {Brightness brightness = Brightness.light}) async {
  tester.view.physicalSize = const Size(1100, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ORTheme.build(brightness: brightness),
      home: FileTransferPage(service: service, deviceName: 'Remote PC'),
    ),
  );
}

String _railLabel(WidgetTester tester, String key) {
  final rail = find.byKey(ValueKey(key));
  return tester.widget<Text>(find.descendant(of: rail, matching: find.byType(Text))).data!;
}

Map<String, dynamic> _task(String id, String state, {String direction = 'upload', int total = 1000, int done = 0}) => {
  'id': id,
  'name': '$id.bin',
  'state': state,
  'direction': direction,
  'totalBytes': total,
  'transferredBytes': done,
  'speedBps': state == 'running' ? 100 : 0,
  'sourcePath': '/sandbox/local/$id.bin',
  'destDir': '/Work',
  'isDir': false,
};

void main() {
  testWidgets('each focused pane search aligns with its close action', (tester) async {
    await _pumpPage(tester, _Files());
    for (final index in [0, 1]) {
      await tester.tap(find.byIcon(AppIcons.search).at(index));
      await tester.pumpAndSettle();
      final field = find.byType(ORTextField);
      final close = find.widgetWithIcon(ORIconButton, AppIcons.close);
      expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
      expect(tester.getRect(field).top, tester.getRect(close).top);
      expect(tester.getRect(field).bottom, tester.getRect(close).bottom);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
    }
  });

  testWidgets(
    'virtual drives protect actions and both drop paths target the folder',
    (tester) async {
      final service = _Files();
      addTearDown(service.dispose);
      await _pumpPage(tester, service);

      expect(_railLabel(tester, 'rail-send'), 'Send');
      await tester.tap(
        find.text('System (C:)'),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final menu = tester.widget<ORMenuPanel>(find.byType(ORMenuPanel));
      final entries = menu.entries.whereType<ORMenuItem>().toList();
      expect(entries.first.label, 'Get');
      expect(
        find.ancestor(of: find.text('Rename'), matching: find.byType(Material)),
        findsWidgets,
        reason: 'menu text needs a Material for its text style',
      );
      expect(entries.where((item) => item.label == 'Go to path'), isEmpty);
      expect(
        entries.singleWhere((item) => item.label == 'Rename').enabled,
        isFalse,
      );
      expect(
        entries.singleWhere((item) => item.label == 'Delete').enabled,
        isFalse,
      );
      expect(
        entries.singleWhere((item) => item.label == 'Select all').enabled,
        isTrue,
      );
      await tester.tapAt(const Offset(18, 18));
      await tester.pumpAndSettle();

      await tester.tap(find.text('System (C:)'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('System (C:)'));
      await tester.pumpAndSettle();
      final rowCenter = tester.getCenter(find.text('Work'));
      final source = tester.getCenter(find.text('report.pdf'));
      // A click with a small tremor must not start a drag (no feedback pill).
      final pill = find.byType(ORAccentPill);
      final base = pill.evaluate().length;
      final jitter = await tester.startGesture(source, kind: PointerDeviceKind.mouse);
      await jitter.moveBy(const Offset(3, 2));
      await tester.pump();
      expect(pill.evaluate().length, base, reason: 'a click with a small tremor must not start a drag');
      await jitter.moveBy(const Offset(10, 0));
      await tester.pump();
      expect(pill.evaluate().length, base + 1, reason: 'a deliberate move still drags');
      await jitter.moveTo(source);
      await tester.pump();
      await jitter.up();
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(
        source,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();
      await drag.moveTo(rowCenter);
      await tester.pump();
      expect(find.text('Send to “Work”'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();

      final dropped = File('${Directory.systemTemp.createTempSync('openremote-drop').path}/another.pdf')
        ..writeAsStringSync('pdf');
      addTearDown(() => dropped.parent.deleteSync(recursive: true));
      const codec = StandardMethodCodec();
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'openremote_native',
        codec.encodeMethodCall(
          MethodCall('externalFileDrop', {
            'phase': 'dropped',
            'x': rowCenter.dx,
            'y': rowCenter.dy,
            'paths': [dropped.path],
          }),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      final uploads = service.enqueued;
      expect(uploads, hasLength(2));
      for (final command in uploads) {
        expect(command['direction'], 'upload');
        expect(command['destDir'], r'C:\Work');
        expect(command['conflict'], 'rename');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('click, modifier and range selection drive the rail counts', (tester) async {
    final service = _Files(
      localEntries: [for (final name in ['a.txt', 'b.txt', 'c.txt', 'd.txt']) _file('/sandbox/local', name)],
      remoteEntries: const [],
    );
    addTearDown(service.dispose);
    await _pumpPage(tester, service);

    expect(_railLabel(tester, 'rail-send'), 'Send');
    expect(_railLabel(tester, 'rail-retrieve'), 'Get');

    await tester.tap(find.byKey(const ValueKey('rail-send')));
    await tester.pump();
    expect(find.text('Select files on the left to send them'), findsOneWidget);

    await tester.tap(find.text('a.txt'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(service.local.selected, {'/sandbox/local/a.txt'});
    expect(_railLabel(tester, 'rail-send'), 'Send 1');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('c.txt'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 600));
    expect(service.local.selected, {'/sandbox/local/a.txt', '/sandbox/local/c.txt'});

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.text('d.txt'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump(const Duration(milliseconds: 600));
    expect(service.local.selected, {'/sandbox/local/c.txt', '/sandbox/local/d.txt'});
    expect(_railLabel(tester, 'rail-send'), 'Send 2');

    await tester.tap(find.text('b.txt'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(service.local.selected, {'/sandbox/local/b.txt'});

    await tester.tap(find.byKey(const ValueKey('rail-send')));
    await tester.pumpAndSettle();
    expect(service.enqueued.single['items'], [
      {'path': '/sandbox/local/b.txt', 'name': 'b.txt', 'isDir': false, 'size': 1024, 'modTime': 1764000000},
    ]);
    expect(service.enqueued.single['destDir'], '/Work');
    expect(service.local.selected, isEmpty, reason: 'sent items are deselected');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('name conflicts ask once and can apply to the rest', (tester) async {
    final service = _Files(
      localEntries: [
        _file('/sandbox/local', 'report.pdf', size: 2048),
        _file('/sandbox/local', 'notes.txt'),
        _file('/sandbox/local', 'new.txt'),
      ],
      remoteEntries: [
        {'path': '/Work/report.pdf', 'name': 'report.pdf', 'kind': 'file', 'size': 1024, 'modTime': 1763000000},
        {'path': '/Work/notes.txt', 'name': 'notes.txt', 'kind': 'file', 'size': 10, 'modTime': 1763000000},
      ],
    );
    addTearDown(service.dispose);
    await _pumpPage(tester, service);

    service.select(service.local, service.local.entries.map((e) => e.path));
    await tester.pump();
    expect(_railLabel(tester, 'rail-send'), 'Send 3');
    await tester.tap(find.byKey(const ValueKey('rail-send')));
    await tester.pumpAndSettle();

    expect(find.byType(ConflictDialog), findsOneWidget);
    expect(find.text('“Work” already contains report.pdf'), findsOneWidget);
    expect(find.text('Do the same for the other 1 conflicts'), findsOneWidget);
    await tester.tap(find.text('Do the same for the other 1 conflicts'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ORButton, 'Replace'));
    await tester.pumpAndSettle();
    expect(find.byType(ConflictDialog), findsNothing, reason: 'the rest reuse the answer');

    final byPolicy = {
      for (final command in service.enqueued)
        command['conflict']: [for (final item in command['items']! as List) (item as Map)['name']],
    };
    expect(byPolicy['rename'], ['new.txt']);
    expect(byPolicy['overwrite'], unorderedEquals(['report.pdf', 'notes.txt']));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('skipping every conflict sends nothing; keep both renames', (tester) async {
    final service = _Files(
      localEntries: [_file('/sandbox/local', 'a.txt'), _file('/sandbox/local', 'b.txt')],
      remoteEntries: [
        {'path': '/Work/a.txt', 'name': 'a.txt', 'kind': 'file', 'size': 1, 'modTime': 1},
        {'path': '/Work/b.txt', 'name': 'b.txt', 'kind': 'file', 'size': 1, 'modTime': 1},
      ],
    );
    addTearDown(service.dispose);
    await _pumpPage(tester, service, brightness: Brightness.dark);

    service.select(service.local, service.local.entries.map((e) => e.path));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('rail-send')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ORButton, 'Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ORButton, 'Skip'));
    await tester.pumpAndSettle();
    expect(service.enqueued, isEmpty);
    expect(find.text('Everything was skipped'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rail-send')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Do the same for the other 1 conflicts'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ORButton, 'Keep both'));
    await tester.pumpAndSettle();
    expect(service.enqueued.single['conflict'], 'rename');
    expect(service.enqueued.single['items'], hasLength(2));
    await tester.pump(const Duration(seconds: 6)); // let the toast time out
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('status bar hides without tasks and expands into records', (tester) async {
    final service = _Files(remoteEntries: const []);
    addTearDown(service.dispose);
    await _pumpPage(tester, service);
    expect(find.byKey(const ValueKey('transfer-status-bar')), findsNothing);

    service.setTasks([
      _task('one', 'running', done: 250),
      _task('two', 'queued'),
      _task('old', 'completed', done: 1000),
    ]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('transfer-status-bar')), findsOneWidget);
    expect(find.text('Sending 2 items'), findsOneWidget);
    expect(find.text('250 B / 2.0 KB'), findsOneWidget);
    final progress = tester.widget<ORProgressBar>(
      find.byKey(const ValueKey('transfer-total-progress')),
    );
    expect(progress.value, closeTo(0.125, 0.001));
    expect(find.text('old.bin'), findsNothing);

    await tester.tap(find.byTooltip('Show transfers'));
    await tester.pumpAndSettle();
    expect(find.text('old.bin'), findsOneWidget);
    expect(find.text('Clear finished'), findsOneWidget);

    await tester.tap(find.text('Pause all'));
    await tester.pump();
    expect(service.taskCommands, ['tasks_pause_all']);

    service.setTasks(const []);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('transfer-status-bar')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('glass file actions keep equal insets when selecting', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    final service = _Files(remoteEntries: [
      {'path': '/Work/plan.pdf', 'name': 'plan.pdf', 'kind': 'file', 'mutable': true},
    ]);
    addTearDown(service.dispose);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ORGlassBarScope(
      child: MaterialApp(
        navigatorKey: nav,
        theme: ORTheme.build(brightness: Brightness.light),
        home: const Scaffold(),
      ),
    ));
    nav.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => MobileFilesPage(service: service, deviceName: 'Remote PC'),
    ));
    await tester.pumpAndSettle();
    void checkInsets() {
      final views = find.descendant(of: find.byType(AppBar), matching: find.byType(UiKitView));
      expect(views, findsNWidgets(2));
      expect(tester.getRect(views.first).left, ORSpace.lg);
      expect(tester.getRect(views.last).right, 390 - ORSpace.lg);
    }
    checkInsets();
    await tester.longPress(find.text('plan.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    checkInsets();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone page downloads with one tap and multi-selects on long press', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = _Files(
      localEntries: const [],
      remoteEntries: [
        {'path': '/Work/Photos', 'name': 'Photos', 'kind': 'dir', 'mutable': true, 'writable': true},
        {'path': '/Work/plan.pdf', 'name': 'plan.pdf', 'kind': 'file', 'size': 2048, 'mutable': true},
        {'path': '/Work/song.mp3', 'name': 'song.mp3', 'kind': 'file', 'size': 4096, 'mutable': true},
      ],
    );
    service.local.path = '/phone/Transfers';
    addTearDown(service.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.light),
        home: MobileFilesPage(service: service, deviceName: 'Remote PC'),
      ),
    );
    expect(find.text('Upload to “Work”'), findsOneWidget);
    expect(find.text('Phone files'), findsNothing, reason: 'no local browsing');

    await tester.tap(find.byKey(const ValueKey('download:/Work/plan.pdf')));
    await tester.pumpAndSettle();
    final download = service.enqueued.single;
    expect(download['direction'], 'download');
    expect(download['destDir'], '/phone/Transfers');

    await tester.longPress(find.text('plan.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Upload to “Work”'), findsNothing);
    await tester.tap(find.text('song.mp3'));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.text('Download to phone'));
    await tester.pumpAndSettle();
    expect(service.enqueued.last['items'], hasLength(2));
    expect(find.text('Upload to “Work”'), findsOneWidget, reason: 'downloading leaves selection mode');

    service.setTasks([_task('plan', 'running', direction: 'download', done: 640)]);
    await tester.pumpAndSettle();
    expect(find.text('Downloading 1 · 64%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('transfer-pill')));
    await tester.pumpAndSettle();
    expect(find.text('In progress'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6)); // let the toast time out
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
