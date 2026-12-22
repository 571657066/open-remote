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

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/qr_pairing.dart';

void main() {
  final firstServer = Uri.parse('https://remote.example.com');
  final otherServer = Uri.parse('https://other.example.com');
  final accountCode = 'ab' * 24;

  test(
    'a pairing QR accepts LAN addresses and authenticates both messages',
    () {
      final issued = QrPairingCode(
        ['192.168.1.42', '10.15.0.4'],
        47111,
        'ba' * 32,
      );
      final scanned = QrPairingCode.parse(issued.link.toString())!;
      expect(scanned.addresses, issued.addresses);
      expect(scanned.port, issued.port);

      final request = scanned.request(firstServer);
      expect(request, isNot(contains('key')));
      expect(
        issued.verifyRequest(firstServer.toString(), request['proof']),
        isTrue,
      );
      expect(
        issued.verifyRequest(otherServer.toString(), request['proof']),
        isFalse,
      );

      final response = issued.response(firstServer, accountCode);
      expect(scanned.verifyResponse(firstServer, response), accountCode);
      expect(scanned.verifyResponse(otherServer, response), isNull);
      expect(
        scanned.verifyResponse(firstServer, {...response, 'code': 'c' * 48}),
        isNull,
      );

      for (final address in [
        '8.8.8.8',
        '127.0.0.1',
        'localhost',
        '0xc0.168.1.42',
      ]) {
        final bad = QrPairingCode([address], issued.port, issued.key);
        expect(
          QrPairingCode.parse(bad.link.toString()),
          isNull,
          reason: address,
        );
      }
    },
  );

  test('the phone supplies a desktop with its server before login', () async {
    final networks = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    if (!networks.any(
      (network) => network.addresses.any(
        (address) => isQrPairingAddress(address.address),
      ),
    )) {
      markTestSkipped('Requires a local IPv4 interface');
      return;
    }
    final servers = <Uri>[];
    final desktop = await openQrPairing((server) async {
      servers.add(server);
      return accountCode;
    });
    addTearDown(desktop.close);
    final scanned = QrPairingCode.parse(desktop.code.link.toString())!;
    expect(await joinQrPairing(scanned, firstServer), accountCode);
    expect(await joinQrPairing(scanned, firstServer), accountCode);
    expect(servers, [firstServer]);
    await expectLater(joinQrPairing(scanned, otherServer), throwsStateError);
    expect(servers, [firstServer]);
  });
}
