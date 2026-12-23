// kovalink_webtab_1217 C1 (janpoo 12/17 10:03 글 1582926276996366438 '기존의
// 콤마 연결 관리 부분은 로드뷰의 데이터를 받기 위한 목적이 되고 vpn이나 소유자
// 등록은 따로 필요하지 않아'): the connection screen is the road view data
// connection plus read-only VPN setup (1218 request). On the comma's Wi-Fi (where the VPN view link, the
// Tailscale card and the kovaweb card used to be) and with a registered comma
// (where the Tailscale card used to be) the screen shows none of them; the
// Finder, the registered comma, the drive data and the camera stay.
// The fake comma is a real TLS server on a loopback address
// (support/fake_wifi_gateway.dart); a real comma is not checked here.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/connect/connect_screen.dart';
import 'package:kovalink/src/features/connect/kovaweb_card.dart';
import 'package:kovalink/src/features/connect/owner_pairing_card.dart';
import 'package:kovalink/src/features/connect/tailscale_vpn_card.dart';
import 'package:kovalink/src/features/connect/vpn_view_link_card.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';

import 'support/fake_wifi_gateway.dart';

void main() {
  late SettingsController settings;
  late CommaLink link;
  late GatewayController gateway;

  setUp(() {
    HttpOverrides.global = null;
    settings = SettingsController(store: MemorySettingsStore());
    link = CommaLink(
      settings: settings,
      tokens: MemoryCommaTokenStore(),
      timeout: const Duration(seconds: 3),
    );
    gateway = GatewayController();
  });

  tearDown(() {
    gateway.dispose();
    link.dispose();
    settings.dispose();
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectScreen(
            controller: gateway,
            settings: settings,
            link: link,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  void expectRoadViewOnly(WidgetTester tester) {
    expect(find.byType(VpnViewLinkCard), findsNothing);
    expect(find.byType(TailscaleVpnCard), findsNothing);
    expect(find.byType(KovawebCard), findsNothing);
    expect(find.byType(OwnerPairingCard), findsNothing);
    expect(find.text('VPN으로 보기 연결'), findsNothing);
    expect(find.textContaining('소유자'), findsNothing);
    expect(find.byKey(const ValueKey('telemetry-card')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('camera-card')),
      const bool.fromEnvironment("KOVALINK_CAMERA_PREVIEW") &&
              const bool.fromEnvironment("KOVALINK_CAMERA_DIAGNOSTICS")
          ? findsOneWidget
          : findsNothing,
    );
    expect(find.byKey(const ValueKey('connect-demo')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('camera-on')),
      const bool.fromEnvironment("KOVALINK_CAMERA_PREVIEW") &&
              const bool.fromEnvironment("KOVALINK_CAMERA_DIAGNOSTICS")
          ? findsOneWidget
          : findsNothing,
    );
    expect(find.byKey(const ValueKey('connect-roadview-only')), findsOneWidget);
  }

  testWidgets(
    'on the comma\'s Wi-Fi: read-only VPN link, no Tailscale or kovaweb '
    'card, only the road view connection',
    (tester) async {
      late FakeWifiGateway g;
      await tester.runAsync(() async {
        g = await FakeWifiGateway.start(
          address: '127.0.0.2',
          localNetwork: true,
        );
        expect(
          await link.open(
            KovaDevice(
              host: g.address,
              port: g.port,
              bindScope: 'wifi',
              secure: true,
              localNetwork: true,
              pin: fixturePin(pinDeviceA),
            ),
          ),
          isNull,
        );
      });
      addTearDown(() => tester.runAsync(g.close));
      // the state the three cards were shown in (kova_kovaweb_1216 · fix2 A1)
      expect(link.session?.localNetworkPin, fixturePin(pinDeviceA));
      expect(link.session?.isClosed, isFalse);
      await pumpScreen(tester);
      expectRoadViewOnly(tester);
      expect(find.byKey(const ValueKey('registered-comma-card')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('with a registered comma: the registered comma stays, no '
      'Tailscale card', (tester) async {
    // settings was made outside the test's fake clock (setUp)
    await tester.runAsync(
      () => settings.update(
        (s) => s.copyWith(
          registeredComma: RegisteredComma(
            pin: fixturePin(pinDeviceA),
            host: '192.168.0.5',
            vpnHost: '100.64.0.5',
          ),
        ),
      ),
    );
    await pumpScreen(tester);
    expectRoadViewOnly(tester);
    expect(find.byKey(const ValueKey('registered-comma-card')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('registered-comma-register')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('registered-comma-forget')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('without a comma: only the road view connection', (tester) async {
    await pumpScreen(tester);
    expectRoadViewOnly(tester);
    expect(find.byKey(const ValueKey('registered-comma-card')), findsNothing);
  });
}
