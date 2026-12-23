// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/awdl_notice.dart';
import 'package:openremote_app/pages/macos_general_settings.dart';
import 'package:openremote_app/shell.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _title = 'Pause AirDrop during remote sessions';

Widget _app(Widget child) => MaterialApp(
  theme: ORTheme.build(brightness: Brightness.light),
  home: Scaffold(body: child),
);

class _LoginState extends AppState {
  _LoginState() : super(appearance: ORAppearance());

  bool signedIn = false;

  @override
  bool get loggedIn => signedIn;

  void signIn() {
    signedIn = true;
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'AWDL defaults on, explains authorization, and removes the helper',
    (tester) async {
      const channel = MethodChannel('openremote/macos_app');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var installed = false;
      var authorized = false;
      bool? enabled;
      var attempts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'setPauseAWDL':
            if ((call.arguments as Map)['enabled'] == false) {
              enabled = false;
            } else {
              attempts++;
              if (authorized) enabled = installed = true;
            }
          case 'removeAWDLHelper':
            enabled = installed = false;
        }
        return {
          'closeAction': 'hide',
          'wakeMode': 'system',
          'loginStatus': 'disabled',
          if (installed) 'awdlHelper': 'ready',
          'pauseAWDL': ?enabled,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(_app(const MacGeneralSettings()));
      await tester.pumpAndSettle();

      final row = find.widgetWithText(ORListRow, _title);
      final toggle = find.descendant(of: row, matching: find.byType(ORSwitch));
      bool checked() => tester.widget<ORSwitch>(toggle).value;
      expect(checked(), isTrue);
      expect(find.text('Helper setup required'), findsOneWidget);
      expect(attempts, 0);
      await tester.tap(find.text('Set up helper'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('administrator password once'),
        findsOneWidget,
      );
      expect(find.textContaining('iPhone Mirroring'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(attempts, 0);
      expect(checked(), isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(checked(), isFalse);
      expect(find.text('Set up helper'), findsNothing);

      Future<void> enable() async {
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Enable'));
        await tester.pumpAndSettle();
      }

      await enable(); // The OS authorization was cancelled.
      expect(attempts, 1);
      expect(checked(), isFalse);
      authorized = true;
      await enable();
      expect(checked(), isTrue);
      await tester.tap(find.text('Remove helper'));
      await tester.pumpAndSettle();
      expect(find.textContaining('disables pausing AirDrop'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(checked(), isFalse);
      expect(find.text('Remove helper'), findsNothing);
    },
  );

  group('AirDrop setup on the viewing Mac', () {
    const channel = MethodChannel('openremote/macos_app');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<bool> changes;
    late String helper;
    late bool cancel;
    late int reads;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      changes = [];
      helper = 'missing';
      cancel = false;
      reads = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'preferences') {
          reads++;
        } else {
          if (call.method != 'setPauseAWDL') throw MissingPluginException();
          final enabled = (call.arguments as Map)['enabled'] as bool;
          changes.add(enabled);
          if (enabled && !cancel) helper = 'ready';
        }
        return {
          'closeAction': 'hide',
          'wakeMode': 'system',
          'loginStatus': 'disabled',
          'awdlHelper': helper,
          if (changes.isNotEmpty) 'pauseAWDL': changes.last,
        };
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    const remote = MethodChannel('openremote_native/remote');
    setUp(
      () => messenger.setMockMethodCallHandler(
        remote,
        (call) async => call.method == 'hostPermissions'
            ? {
                'screen': true,
                'input': true,
                'fullDisk': true,
                'screenPending': false,
              }
            : null,
      ),
    );
    tearDown(() => messenger.setMockMethodCallHandler(remote, null));

    final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
    Future<void> open(WidgetTester tester, {bool session = false}) async {
      await tester.pumpWidget(_app(const SizedBox()));
      final context = tester.element(find.byType(Scaffold));
      if (session) {
        AWDLGuide.beforeSession(context);
      } else {
        AWDLGuide.onLogin(context);
      }
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String action) async {
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(find.byType(ORDialog), findsNothing);
    }

    testWidgets('first login opens setup only after reaching home', (
      tester,
    ) async {
      final state = _LoginState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        AppScope(state: state, child: _app(const AppShell())),
      );
      await tester.pumpAndSettle();
      expect(reads, 0);
      state.signIn();
      await tester.pumpAndSettle();
      // One dialog lists the helper; its own explanation opens on request.
      expect(find.text('Enable host permissions'), findsOneWidget);
      expect(find.textContaining('iPhone Mirroring'), findsNothing);
      await tester.ensureVisible(find.text('Set up helper'));
      await tester.tap(find.text('Set up helper'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('administrator password once'),
        findsOneWidget,
      );
      expect(find.textContaining('iPhone Mirroring'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      expect(find.text('Enable'), findsOneWidget);
      expect(changes, isEmpty);
      await tester.tap(find.text('Enable'));
      await tester.pumpAndSettle();
      expect(changes, [true]);
      await choose(tester, 'Done');
      await open(tester, session: true);
      expect(find.byType(ORDialog), findsNothing);
    }, variant: mac);

    testWidgets('restored login can enable at the first session', (
      tester,
    ) async {
      final state = _LoginState()..signedIn = true;
      addTearDown(state.dispose);
      await tester.pumpWidget(
        AppScope(state: state, child: _app(const AppShell())),
      );
      await tester.pumpAndSettle();
      expect(find.text('Enable host permissions'), findsOneWidget);
      await choose(tester, 'Later');
      await open(tester, session: true);
      await choose(tester, 'Enable');
      expect(changes, [true]);
      await open(tester, session: true);
      expect(find.byType(ORDialog), findsNothing);
    }, variant: mac);

    for (final action in ['Not now', 'Enable']) {
      testWidgets('defer via $action gives exactly one viewer reminder', (
        tester,
      ) async {
        cancel = action == 'Enable';
        await open(tester);
        expect(find.textContaining('once more'), findsOneWidget);
        await choose(tester, action);
        expect(changes, cancel ? [true, false] : [false]);
        await open(tester);
        expect(find.byType(ORDialog), findsNothing);
        await open(tester, session: true);
        expect(find.textContaining('asked again'), findsOneWidget);
        await choose(tester, action);
        await open(tester, session: true);
        expect(find.byType(ORDialog), findsNothing);
        await open(tester);
        expect(find.byType(ORDialog), findsNothing);
        expect(reads, 2);
        final notice = AWDLNotice(viewer: true);
        notice.receive({'kind': 'local-awdl-risk', 'awdlRisk': true});
        expect(notice.pending, isFalse);
      }, variant: mac);
    }

    testWidgets('ready helper skips both prompts', (tester) async {
      helper = 'ready';
      await open(tester);
      await open(tester, session: true);
      expect(reads, 1);
      expect(find.byType(ORDialog), findsNothing);
      expect(changes, isEmpty);
    }, variant: mac);

    testWidgets('manual setup clears the pending reminder', (tester) async {
      await open(tester);
      await choose(tester, 'Not now');
      helper = 'ready';
      await open(tester, session: true);
      expect(find.byType(ORDialog), findsNothing);
    }, variant: mac);

    testWidgets('non-Mac skips both prompts', (tester) async {
      await open(tester);
      await open(tester, session: true);
      expect(reads, 0);
      expect(find.byType(ORDialog), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  testWidgets('dismissed AWDL notice is not repeated in the same session', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (ctx) {
            context = ctx;
            return const SizedBox();
          },
        ),
      ),
    );
    final notice = AWDLNotice();
    expect(notice.receive({'kind': 'session-state'}), isFalse);
    expect(notice.receive({'kind': 'awdl-risk', 'awdlRisk': true}), isTrue);
    notice.show(context);
    await tester.pumpAndSettle();
    expect(find.textContaining('AirDrop on the other Mac'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.textContaining('AirDrop on the other Mac'), findsNothing);
    notice.receive({'kind': 'local-awdl-risk', 'awdlRisk': true});
    notice.show(context);
    await tester.pumpAndSettle();
    expect(find.textContaining('AirDrop on this Mac'), findsNothing);
  });
}
