// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/device_update_ui.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  const server = 'https://openremote.example';
  const target = RemoteTarget(
    server: server,
    token: 'controller-token',
    source: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    target: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  );
  const policy = {
    'serverVersion': '0.2.1',
    'protocol': 1,
    'minimumHost': '0.2.0',
    'forceHostUpdate': true,
  };

  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'OpenRemote',
      packageName: 'org.openremote.app',
      version: '0.2.0',
      buildNumber: '31',
      buildSignature: '',
    );
  });

  http.StreamedResponse response(Object? body, int status) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
      );

  Widget app(OpenRemoteClient client, VoidCallback onConnect) => MaterialApp(
    theme: ORTheme.build(brightness: Brightness.light),
    home: Scaffold(
      body: SessionUpdateGate(
        client: client,
        target: target,
        onExit: () {},
        builder: (_, connection) => Column(
          children: [
            const Text('Session title bar'),
            if (connection.notice case final notice?) ...[
              Text(notice.label),
              if (notice.onAction case final action?)
                TextButton(onPressed: action, child: Text(notice.actionLabel!)),
            ],
            if (connection.enabled)
              _Viewer(onConnect, key: ValueKey(connection.generation)),
          ],
        ),
      ),
    ),
  );

  for (final (oldHost, automatic) in [
    (true, false),
    (true, true),
    (false, false),
  ]) {
    testWidgets(
      oldHost
          ? automatic
                ? 'a required automatic update connects only after completion'
                : 'an outdated host without automatic updates has no manual action'
          : 'keeps the viewer through restart notice and reconnects once',
      (tester) async {
        // The client uses real asynchronous I/O. Synchronize with the mock
        // status request instead of assuming the periodic timer fires on time.
        Completer<void>? nextPoll;
        Future<void> poll({Future<void> Function()? mount}) async {
          await tester.runAsync(() async {
            final pending = nextPoll = Completer<void>();
            if (mount != null) await mount();
            await pending.future.timeout(const Duration(seconds: 6));
            // Finish consuming the streamed response before pumping the UI.
            await Future<void>.delayed(Duration.zero);
          });
          await tester.pumpAndSettle();
        }

        var connections = 0;
        var requests = 0;
        var version = oldHost ? '0.1.0' : '0.2.0';
        Map<String, Object>? job;
        final client = OpenRemoteClient(
          httpClient: MockClient.streaming((request, _) async {
            if (request.url.path == '/api/compatibility') {
              return response(policy, 200);
            }
            expect(
              request.url.path,
              '/api/account/devices/${target.target}/update',
            );
            expect(request.headers['Authorization'], 'Bearer ${target.token}');
            if (request.method == 'POST') {
              requests++;
              job = {
                'id': 'cccccccccccccccccccccccccccccccc',
                'phase': 'requested',
              };
              return response(job, 202);
            }
            nextPoll?.complete();
            nextPoll = null;
            return response({
              'policy': policy,
              'version': version,
              'protocol': 1,
              'online': true,
              'canUpdate': true,
              'automatic': automatic,
              'job': job,
            }, 200);
          }),
          presence: false,
        )..setServer(server);
        addTearDown(client.close);

        await poll(
          mount: () => tester.pumpWidget(app(client, () => connections++)),
        );
        expect(connections, oldHost ? 0 : 1);
        expect(find.text('Session title bar'), findsOneWidget);
        expect(find.text('Update host'), findsNothing);
        expect(requests, automatic ? 1 : 0);
        if (oldHost && !automatic) {
          expect(
            find.textContaining('Host version 0.1.0 is too old'),
            findsOneWidget,
          );
          expect(find.byType(TextButton), findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
          return;
        }
        if (automatic) {
          expect(find.text('Starting the host update…'), findsOneWidget);
        }

        job = {
          'id': 'cccccccccccccccccccccccccccccccc',
          'phase': 'restarting',
          'restartAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 10,
        };
        await poll();
        expect(find.textContaining('restart to update'), findsOneWidget);
        expect(find.text('Session title bar'), findsOneWidget);
        expect(connections, oldHost ? 0 : 1);

        version = '0.2.1';
        job = {...job!, 'phase': 'complete'};
        await poll();
        expect(connections, oldHost ? 1 : 2);
        await poll();
        expect(connections, oldHost ? 1 : 2);
        expect(find.text('Viewer'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        expect(
          await tester.runAsync(
            () async => (await client.compatibility())?.version,
          ),
          '0.2.1',
        );
      },
    );
  }
}

class _Viewer extends StatefulWidget {
  const _Viewer(this.onConnect, {super.key});

  final VoidCallback onConnect;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  @override
  void initState() {
    super.initState();
    widget.onConnect();
  }

  @override
  Widget build(BuildContext context) => const Text('Viewer');
}
