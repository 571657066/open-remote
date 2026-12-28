import 'package:openremote_client/src/gateway_cookie_pure.dart';
import 'package:test/test.dart';

void main() {
  group('matchGatewayCookie', () {
    final entry = <String, Object?>{
      'origin': 'https://nas.example.com',
      'server': 'https://nas.example.com/app/openremote',
      'cookie': 'fnwg_token=abc; ost=def',
    };

    test('attaches clean cookie only under the /app/openremote prefix', () {
      expect(matchGatewayCookie(entry, Uri.parse('https://nas.example.com/app/openremote/healthz')),
          'fnwg_token=abc; ost=def');
      expect(matchGatewayCookie(entry, Uri.parse('https://nas.example.com/app/openremote/api/turn-ws')),
          'fnwg_token=abc; ost=def');
    });

    test('never leaks cookie to other apps or other hosts on the same NAS', () {
      expect(matchGatewayCookie(entry, Uri.parse('https://nas.example.com/')), '');
      expect(matchGatewayCookie(entry, Uri.parse('https://nas.example.com/cgi/ThirdParty/x')), '');
      expect(matchGatewayCookie(entry, Uri.parse('https://nas.example.com/app/openremote-other')), '');
      expect(matchGatewayCookie(entry, Uri.parse('https://other.example.com/app/openremote/api')), '');
    });

    test('strips legacy fnos-token whenever fnwg_token exists', () {
      final e = {...entry, 'cookie': 'fnos-token=bad; fnwg_token=abc; ost=def'};
      expect(matchGatewayCookie(e, Uri.parse('https://nas.example.com/app/openremote/api')),
          'fnwg_token=abc; ost=def');
    });
  });
}
