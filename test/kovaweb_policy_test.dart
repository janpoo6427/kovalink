// kovalink_webtab_1217 (janpoo 12/17 10:03 글 1582926276996366438) — 모의 시험
// (순수 함수): which comma's kovaweb the settings > kovapilot tab opens, when
// the web view's TLS error may be passed, and which navigations stay in it.
// The certificates are the gateway test certificates
// (test/fixtures/gateway_tls, pins computed with kovaPinCommand); a real web
// view, a real comma and iOS are not checked here.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/settings/kovaweb_policy.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/kovapilot_endpoints.dart';

import 'support/fake_kova_gateway.dart';
import 'support/fake_wifi_gateway.dart';

/// The DER of the first certificate in a fixture PEM file.
List<int> certificateDer(String name) {
  final pem = fixtureText('$name.pem');
  final body = RegExp(
    r'-----BEGIN CERTIFICATE-----([\s\S]*?)-----END CERTIFICATE-----',
  ).firstMatch(pem)!.group(1)!;
  return base64Decode(body.replaceAll(RegExp(r'\s'), ''));
}

void main() {
  final pinA = fixturePin(pinDeviceA);
  final pinB = fixturePin(pinDeviceB);
  final derA = certificateDer('device_a');
  final derB = certificateDer('device_b');
  final target = KovawebTarget(host: '192.168.0.5', pin: pinA);

  test('the fixture certificates have the pins the app computes', () {
    expect(GatewayPin.ofCertificateDer(derA), pinA);
    expect(GatewayPin.ofCertificateDer(derB), pinB);
  });

  test(
    'kovaweb is https on the comma\'s Wi-Fi IPv4 and 8085, nothing else',
    () {
      expect(target.origin, Uri.parse('https://192.168.0.5:8085/'));
      expect(target.origin.userInfo, isEmpty);
      expect(target.origin.hasQuery, isFalse);
      expect(target.origin.hasFragment, isFalse);
    },
  );

  group('TLS error callback', () {
    KovawebTlsVerdict judge({
      bool current = true,
      String? scheme = 'https',
      String? host = '192.168.0.5',
      int? port = 8085,
      List<int>? der,
    }) => judgeKovawebTls(
      target: target,
      current: current,
      scheme: scheme,
      host: host,
      port: port,
      certificateDer: der,
    );

    test('passes only the certificate with the comma\'s pin', () {
      expect(judge(der: derA), KovawebTlsVerdict.proceed);
      expect(judge(der: derB), KovawebTlsVerdict.otherCertificate);
      expect(
        judge(der: certificateDer('chain_leaf')),
        KovawebTlsVerdict.otherCertificate,
      );
    });

    test('no certificate, or one that cannot be read, is cancelled', () {
      expect(judge(der: null), KovawebTlsVerdict.noCertificate);
      expect(judge(der: const []), KovawebTlsVerdict.noCertificate);
      expect(
        judge(der: const [0x30, 0x03, 1, 2, 3]),
        KovawebTlsVerdict.unreadableCertificate,
      );
      expect(
        judge(der: derA.sublist(0, derA.length ~/ 2)),
        KovawebTlsVerdict.unreadableCertificate,
      );
      expect(
        judge(der: utf8.encode(fixtureText('device_a.pem'))),
        KovawebTlsVerdict.unreadableCertificate,
      );
    });

    test('an error for another address is cancelled, even with the right '
        'certificate', () {
      expect(
        judge(host: '192.168.0.6', der: derA),
        KovawebTlsVerdict.otherOrigin,
      );
      expect(judge(port: 8082, der: derA), KovawebTlsVerdict.otherOrigin);
      expect(judge(port: 443, der: derA), KovawebTlsVerdict.otherOrigin);
      expect(judge(port: null, der: derA), KovawebTlsVerdict.otherOrigin);
      expect(judge(scheme: 'http', der: derA), KovawebTlsVerdict.otherOrigin);
      expect(judge(scheme: null, der: derA), KovawebTlsVerdict.otherOrigin);
      expect(judge(host: null, der: derA), KovawebTlsVerdict.otherOrigin);
      expect(
        judge(host: '100.64.0.5', der: derA),
        KovawebTlsVerdict.otherOrigin,
      );
    });

    test('a view that is not the current one any more never passes', () {
      expect(judge(current: false, der: derA), KovawebTlsVerdict.stale);
      expect(judge(current: false, der: derB), KovawebTlsVerdict.stale);
    });

    test('only a wrong key says "not the registered comma"', () {
      expect(
        kovawebProblemOf(KovawebTlsVerdict.otherCertificate),
        KovawebProblem.otherCertificate,
      );
      for (final verdict in [
        KovawebTlsVerdict.noCertificate,
        KovawebTlsVerdict.unreadableCertificate,
        KovawebTlsVerdict.otherOrigin,
      ]) {
        expect(kovawebProblemOf(verdict), KovawebProblem.certificateUnchecked);
      }
      expect(
        KovawebText.problem(KovawebProblem.otherCertificate),
        startsWith('등록한 콤마와 인증서가 달라 연결을 막았어요'),
      );
    });
  });

  test('navigation stays on kovaweb\'s own origin', () {
    for (final url in [
      // kovaweb's 308 answer to plain http on the same port (listener.py)
      'https://192.168.0.5:8085/',
      'https://192.168.0.5:8085',
      'https://192.168.0.5:8085/api/session',
      'https://192.168.0.5:8085/static/kovaweb.js',
      'https://192.168.0.5:8085/?x=1',
    ]) {
      expect(kovawebKeeps(target, url), isTrue, reason: url);
    }
    for (final url in [
      'http://192.168.0.5:8085/',
      'https://192.168.0.5/',
      'https://192.168.0.5:443/',
      'https://192.168.0.5:8082/',
      'https://192.168.0.6:8085/',
      'https://100.64.0.5:8085/',
      'https://user@192.168.0.5:8085/',
      'https://user:pass@192.168.0.5:8085/',
      'https://example.com:8085/',
      'wss://192.168.0.5:8085/',
      'javascript:alert(1)',
      'about:blank',
      'data:text/html,hello',
      'file:///etc/hosts',
      'intent://scan/#Intent;scheme=zxing;end',
      '',
    ]) {
      expect(kovawebKeeps(target, url), isFalse, reason: url);
    }
  });

  group('which comma', () {
    GatewaySession session(
      String host, {
      GatewayPin? local,
      GatewayPin? credentials,
      int port = 8082,
      bool secure = true,
    }) => GatewaySession.withTransport(
      FakeKovaGateway(),
      endpoints: KovapilotEndpoints(host: host, port: port, secure: secure),
      localNetworkPin: local,
      credentials: credentials == null
          ? null
          : GatewayCredentials(pin: credentials, token: testToken),
    );

    RegisteredComma comma(GatewayPin pin, String host, {String? vpn}) =>
        RegisteredComma(pin: pin, host: host, vpnHost: vpn);

    test('a Wi-Fi session without a registration: its address and the pin '
        'it checks (no registration, health or owner needed)', () {
      expect(
        kovawebTargetFor(session: session('192.168.0.5', local: pinA)),
        KovawebTarget(host: '192.168.0.5', pin: pinA),
      );
    });

    test('a registered comma: the registered pin, the session\'s address', () {
      expect(
        kovawebTargetFor(
          session: session('192.168.0.9', local: pinA),
          registered: [comma(pinA, '192.168.0.5')],
        ),
        KovawebTarget(host: '192.168.0.9', pin: pinA),
      );
      expect(
        kovawebTargetFor(registered: [comma(pinA, '192.168.0.5')]),
        KovawebTarget(host: '192.168.0.5', pin: pinA),
      );
    });

    test('a pinned VPN session uses its connected IP before saved Wi-Fi', () {
      expect(
        kovawebTargetFor(
          session: session('100.64.0.5', credentials: pinA, port: 8083),
          registered: [comma(pinA, '192.168.0.5', vpn: '100.64.0.5')],
        ),
        KovawebTarget(host: '100.64.0.5', pin: pinA),
      );
      expect(
        kovawebTargetFor(
          session: session('100.64.0.5', credentials: pinA, port: 8083),
        ),
        KovawebTarget(host: '100.64.0.5', pin: pinA),
      );
    });

    test('the session\'s comma wins over another registration', () {
      expect(
        kovawebTargetFor(
          session: session('192.168.0.6', local: pinB),
          registered: [comma(pinA, '192.168.0.5')],
        ),
        KovawebTarget(host: '192.168.0.6', pin: pinB),
      );
    });

    test('a closed session falls back to the registration', () {
      final closed = session('192.168.0.6', local: pinB)..close();
      expect(
        kovawebTargetFor(
          session: closed,
          registered: [comma(pinA, '192.168.0.5')],
        ),
        KovawebTarget(host: '192.168.0.5', pin: pinA),
      );
      expect(kovawebTargetFor(session: closed), isNull);
    });

    test('nothing without an address or a pin (no trust on first use)', () {
      expect(kovawebTargetFor(), isNull);
      expect(
        kovawebTargetFor(
          session: session('127.0.0.1', port: 18082, secure: false),
        ),
        isNull,
      );
      expect(kovawebTargetFor(registered: [comma(pinA, '8.8.8.8')]), isNull);
      expect(
        kovawebTargetFor(registered: [comma(pinA, 'comma.local')]),
        isNull,
      );
      expect(kovawebTargetFor(registered: [comma(pinA, '100.64.0.5')]), isNull);
    });
  });
}
