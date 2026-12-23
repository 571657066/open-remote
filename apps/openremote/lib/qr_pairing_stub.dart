// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'qr_pairing_code.dart';

abstract interface class QrPairingListener {
  QrPairingCode get code;
  Future<void> close();
}

Future<QrPairingListener> openQrPairing(
  Future<String> Function(Uri) issueCode,
) => Future.error(UnsupportedError('LAN pairing requires a native app'));

Future<String> joinQrPairing(QrPairingCode pairing, Uri origin) =>
    Future.error(UnsupportedError('LAN pairing requires a native app'));
