// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
