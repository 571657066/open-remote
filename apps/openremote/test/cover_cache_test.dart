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

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/cover_cache.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';

const session = StoredSession(
  server: 'https://test',
  user: 'one',
  token: 'abc',
  expires: 1,
);
RemoteDevice device(String? version, [String id = 'a']) => RemoteDevice(
  id: id,
  name: 'PC',
  platform: 'windows',
  online: true,
  busy: true,
  accepts: true,
  wallpaperVersion: version,
);
final jpeg = Uint8List.fromList([255, 216, 1, 255, 217]);

void main() {
  test('account upload needs online presence and explicit permission', () async {
    final calls = <String>[];
    final upload = AccountWallpaperUpload(
      () async {
        calls.add('stamp');
        return 'v1';
      },
      () async {
        calls.add('read');
        return jpeg;
      },
      (_) async => calls.add('send'),
    );
    Future<void> refresh(bool enabled) =>
        upload.refresh(enabled: enabled, current: () => true);
    await refresh(true);
    upload.online = true;
    await refresh(false);
    expect(calls, isEmpty);
    await refresh(true);
    await refresh(true);
    expect(calls, ['stamp', 'read', 'send', 'stamp']);
    calls.clear();
    await refresh(false);
    await refresh(true);
    expect(calls, ['stamp', 'read', 'send']);
  });

  test('revoking access while reading prevents sending a thumbnail', () async {
    for (final event in ['disabled', 'offline', 'signed out']) {
      var current = true;
      final reading = Completer<void>();
      final image = Completer<Uint8List>();
      final upload = AccountWallpaperUpload(
        () async => 'v1',
        () {
          reading.complete();
          return image.future;
        },
        (_) async => fail('uploaded after $event'),
      )..online = true;
      final pending = upload.refresh(enabled: true, current: () => current);
      await reading.future;
      if (event == 'disabled') {
        await upload.refresh(enabled: false, current: () => current);
      } else if (event == 'offline') {
        upload.online = false;
      } else {
        current = false;
      }
      image.complete(jpeg);
      await pending;
    }
  });

  late Directory root;
  late CoverCache cache;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('cover-test');
    cache = CoverCache(directory: root);
  });
  tearDown(() => root.delete(recursive: true));

  test('restart shows offline snapshot, exact version skips download, logout removes files', () async {
    final first = device('1');
    await cache.update(session, [first]);
    await cache.save(first, jpeg);
    final disk = CoverCache(directory: root);
    expect(
      await disk.read(
        const StoredSession(
          server: 'https://test',
          user: 'two',
          token: 'xyz',
          expires: 1,
        ),
      ),
      isNull,
    );
    final snapshot = (await disk.read(session))!;
    expect(snapshot.devices.single.available, isFalse);
    expect(snapshot.devices.single.name, 'PC');
    var calls = 0;
    final covers = DeviceCovers(disk, (d) async {
      calls++;
      return jpeg;
    }, () {});
    covers.restore(snapshot);
    expect(covers.images['a'], jpeg);
    covers.refresh(session, [first]);
    expect(calls, 0);
    covers.refresh(session, [device('2')]);
    expect(covers.images, isEmpty);
    expect(calls, 1);
    await Future<void>.delayed(Duration.zero);
    final changed = (await disk.read(session))!;
    expect(changed.devices.single.wallpaperVersion, '2');
    expect(changed.images['a'], jpeg);
    expect(
      root.listSync(recursive: true).where((e) => e.path.endsWith('.jpg')),
      hasLength(1),
    );
    covers.refresh(session, [device(null)]);
    expect(covers.expects('a'), isFalse);
    expect(covers.images, isEmpty);
    expect(calls, 1);
    expect((await disk.read(session))!.images, isEmpty);
    await disk.clear();
    expect(root.listSync(), isEmpty);
  });

  test('four workers deduplicate refreshes, publish individually and ignore late versions', () async {
    final jobs = <Completer<Uint8List?>>[];
    var notifications = 0;
    final covers = DeviceCovers(cache, (d) {
      final job = Completer<Uint8List?>();
      jobs.add(job);
      return job.future;
    }, () => notifications++);
    final devices = List.generate(6, (i) => device('1', '$i'));
    covers.refresh(session, devices);
    covers.refresh(session, devices);
    expect(jobs, hasLength(4));
    jobs[1].complete(jpeg);
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 1);
    expect(jobs, hasLength(5));
    covers.refresh(session, [device('2', '0')]);
    jobs.first.complete(jpeg);
    await Future<void>.delayed(Duration.zero);
    expect(covers.images, isEmpty);
    expect(jobs, hasLength(6));
    covers.reset();
    for (final job in jobs.skip(2)) {
      job.complete(jpeg);
    }
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 1);
    await cache.clear();
    expect(root.listSync(), isEmpty);
  });

  testWidgets('only absent wallpaper paints the pattern', (tester) async {
    await tester.pumpWidget(const ORWallpaper(expected: true));
    expect(find.byType(CustomPaint), findsNothing);
    await tester.pumpWidget(const ORWallpaper());
    expect(find.byType(CustomPaint), findsOneWidget);
    await tester.pumpWidget(
      ORWallpaper(expected: true, image: MemoryImage(jpeg)),
    );
    expect(find.byType(CustomPaint), findsNothing);
    expect(find.byType(AnimatedOpacity), findsOneWidget);
  });
}
