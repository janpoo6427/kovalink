// kova_kovaweb_1216 (janpoo 12/16 09:01): KovaLink reads the comma; owner
// registration and device changes are on kovaweb, which the app only opens
// in the browser (the comma's private Wi-Fi address, the kovaweb port, never a
// token). The connect screen shows that card instead of the owner pairing, the
// VPN card reads only, and the version screen of the app reads only.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/connect/kovaweb_card.dart';
import 'package:kovalink/src/features/connect/tailscale_vpn_card.dart';
import 'package:kovalink/src/network/app_link.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/network/owner_pairing.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';

import 'support/fake_wifi_gateway.dart';

void main() {
  test('kovaweb is the private Wi-Fi address with its own port only', () {
    expect(
      kovawebUri('https://192.168.0.5:8082').toString(),
      'https://192.168.0.5:8085/',
    );
    expect(kovawebUri('10.1.2.3:8082').toString(), 'https://10.1.2.3:8085/');
    expect(kovawebUri('172.20.0.9').toString(), 'https://172.20.0.9:8085/');
    for (final notThere in [
      null,
      '',
      'https://100.101.102.103:8083', // the VPN: kovaweb does not listen there
      'https://8.8.8.8:8082',
      'https://comma.local:8082',
      'https://[fe80::1]:8082',
      '172.32.0.1',
    ]) {
      expect(kovawebUri(notThere), isNull, reason: '$notThere');
    }
    final uri = kovawebUri('https://user:pw@192.168.0.5:8082/v1?token=ab#x')!;
    expect(uri.userInfo, isEmpty);
    expect(uri.hasQuery, isFalse);
    expect(uri.hasFragment, isFalse);
    expect(uri.path, '/');
  });

  testWidgets('the card opens only that address in the browser', (
    tester,
  ) async {
    final opened = <Uri>[];
    Future<bool> launcher(Uri uri) async {
      opened.add(uri);
      return true;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KovawebCard(
            gateway: 'https://192.168.43.20:8082',
            launcher: launcher,
          ),
        ),
      ),
    );
    expect(find.text('kovaweb 열기'), findsOneWidget);
    expect(find.text('콤마가 연결되어 있지 않습니다.'), findsNothing);
    expect(find.textContaining('열 수 있어요'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('kovaweb-open')));
    await tester.pump();
    expect(opened.map((u) => u.toString()), ['https://192.168.43.20:8085/']);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: KovawebCard(gateway: null, launcher: launcher)),
      ),
    );
    final button = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('kovaweb-open')),
    );
    expect(button.onPressed, isNull);
    expect(find.text('콤마가 연결되어 있지 않습니다.'), findsOneWidget);
  });

  group('VPN card reads only', () {
    late SettingsController settings;
    late CommaLink link;

    setUp(() {
      HttpOverrides.global = null;
      settings = SettingsController(store: MemorySettingsStore());
      link = CommaLink(
        settings: settings,
        tokens: MemoryCommaTokenStore(),
        timeout: const Duration(seconds: 3),
      );
    });

    tearDown(() {
      link.dispose();
      settings.dispose();
    });

    testWidgets('an owner sees the state, no change and no lab key', (
      tester,
    ) async {
      late FakeWifiGateway g;
      await tester.runAsync(() async {
        g = await FakeWifiGateway.start(
          address: '127.0.0.2',
          localNetwork: true,
        );
        await link.open(
          KovaDevice(
            host: g.address,
            port: g.port,
            bindScope: 'wifi',
            secure: true,
            localNetwork: true,
            pin: fixturePin(pinDeviceA),
          ),
        );
        // kova_kovaweb_1216_fix2 [인증 고침 A1]: the comma refuses the old
        // owner pairing (403 link_read_only, as the real gateway app answers
        // it) - the app gets its read-only token with the code made on kovaweb.
        g.kovawebLink = true;
        expect(await link.requestOwnerCode(), isA<OwnerCodeRefused>());
        expect(await link.confirmOwnerCode(g.pairCode), isA<OwnerCodeFailed>());
        expect(g.ownerToken, isNull);
        expect(
          await link.confirmAppLinkCode(g.appLinkCode),
          isA<AppLinkAccepted>(),
        );
      });
      g.vpnState = 'stopped';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TailscaleVpnCard(link: link, readOnly: true)),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('콤마의 VPN이 꺼져 있어요.'), findsOneWidget);
      expect(find.text('VPN 켜기'), findsNothing);
      expect(find.text('연결 해제'), findsNothing);
      expect(find.byKey(const ValueKey('lab-access-open')), findsNothing);
      expect(find.byKey(const ValueKey('vpn-on-kovaweb')), findsOneWidget);
      expect(find.text('VPN 상태 확인'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => g.close());
      // the HTTP client's idle connection timer on the fake clock
      await tester.pump(const Duration(seconds: 20));
    });
  });
}
