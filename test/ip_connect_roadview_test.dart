// Production ConnectScreen -> IP sheet -> selection. Health bytes use the
// real classifier; I/O is replaced, not a physical VPN/TLS/deployment test.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/connect/comma_register_page.dart';
import 'package:kovalink/src/features/connect/connect_screen.dart';
import 'package:kovalink/src/network/comma_link_text.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'network_read_access_test.dart' show NetworkLink;
import 'support/fake_auto_connect.dart';
import 'support/fake_wifi_gateway.dart';

class _OpeningTarget extends FakeTarget {
  _OpeningTarget(this.link);
  final CommaLink link;
  @override
  Future<void> attach(KovaDevice device, {bool openTelemetry = true}) async {
    final problem = await link.open(device);
    if (problem != null) throw problem;
    await super.attach(device, openTelemetry: openTelemetry);
  }
}

ProbeResult _health(
  String host,
  int port, {
  bool legacy = false,
  String scope = 'tailnet',
  String pin = pinDeviceA,
}) => judgeGatewayChallenge(
  host,
  port,
  legacy ? 401 : 200,
  legacy ? ['Bearer'] : [],
  jsonEncode(
    legacy
        ? {
            'error': {'code': 'authentication_required'},
          }
        : {
            'status': 'ok',
            'schemaVersion': 1,
            'bindScope': scope,
            'authentication': 'localNetwork',
          },
  ),
  fixturePin(pin),
);

void main() {
  late SettingsController settings;
  late MemoryCommaTokenStore tokens;
  late CommaLink link;
  late FakeProbe probe;
  late _OpeningTarget target;
  late AutoConnectController auto;
  late GatewayController gateway;

  setUp(() {
    settings = SettingsController(store: MemorySettingsStore());
    tokens = MemoryCommaTokenStore();
    link = NetworkLink(settings: settings, tokens: tokens);
    probe = FakeProbe();
    target = _OpeningTarget(link);
    auto = AutoConnectController(
      target: target,
      probe: probe,
      listNetworks: () async => [LocalNetwork.named('wlan0', '192.168.43.5')],
      canAttach: link.canAttach,
      canSelect: link.canSelect,
    );
    gateway = GatewayController();
  });
  tearDown(() {
    auto.dispose();
    gateway.dispose();
    link.dispose();
    settings.dispose();
  });
  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectScreen(
            controller: gateway,
            settings: settings,
            autoConnect: auto,
            link: link,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> enterIp(WidgetTester tester, String address) async {
    await tester.tap(find.byKey(const ValueKey('connect-by-ip')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ip-input')), address);
    await tester.tap(find.byKey(const ValueKey('ip-connect')));
    await tester.pumpAndSettle();
  }

  void expectNoTokenRoute() {
    expect(find.byType(CommaRegisterPage), findsNothing);
    expect(find.byKey(const ValueKey('register-token')), findsNothing);
    expect(find.byKey(const ValueKey('ip-register-other')), findsNothing);
  }

  Future<void> saveComma(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tokens.write(fixturePin(pinDeviceA), testToken);
      await settings.update(
        (s) => s.copyWith(
          registeredComma: RegisteredComma(
            pin: fixturePin(pinDeviceA),
            host: '192.168.43.20',
          ),
        ),
      );
    });
  }

  for (final saved in [false, true]) {
    testWidgets(
      'verified VPN IP opens pinned tokenless session (saved=$saved)',
      (tester) async {
        if (saved) await saveComma(tester);
        probe.answers['100.90.80.70:8083'] = _health('100.90.80.70', 8083);
        await pumpScreen(tester);
        await enterIp(tester, '100.90.80.70:8083');
        expectNoTokenRoute();
        expect(find.byKey(const ValueKey('ip-connect-sheet')), findsNothing);
        expect(auto.phase, AutoConnectPhase.connected);
        expect(target.attached.single.localNetwork, isTrue);
        expect(target.attached.single.bindScope, 'tailnet');
        final session = link.session!;
        expect(session.endpoints.origin, 'https://100.90.80.70:8083');
        expect(session.localNetworkPin, fixturePin(pinDeviceA));
        expect(session.authorization, isEmpty);
        expect(session.sendsToken, isFalse);
        expect(tokens.tokens, saved ? {pinDeviceA: testToken} : isEmpty);
        expect(probe.violations, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final host in ['100.90.80.70', '192.168.43.20']) {
    testWidgets(
      'old health401 at $host never opens registration, including retry',
      (tester) async {
        final port = host.startsWith('100.') ? 8083 : 8082;
        probe.answers['$host:$port'] = _health(host, port, legacy: true);
        await pumpScreen(tester);
        await enterIp(tester, host);
        expectNoTokenRoute();
        expect(find.byKey(const ValueKey('ip-connect-sheet')), findsOneWidget);
        expect(
          find.text(
            KovaLinkText.message(KovaLinkProblem.networkReadUpdateRequired),
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('link-problem-more')));
        await tester.pumpAndSettle();
        expect(find.textContaining('앱이 아닌 콤마의 kovapilot 업데이트'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('ip-connect')));
        await tester.pumpAndSettle();
        expectNoTokenRoute();
        expect(target.attached, isEmpty);
        expect(link.session, isNull);
        expect(tokens.tokens, isEmpty);
        expect(settings.value.registeredComma, isNull);
      },
    );
  }
  testWidgets(
    'old server with another pin blocks without replacing saved identity',
    (tester) async {
      await saveComma(tester);
      probe.answers['192.168.43.20:8082'] = _health(
        '192.168.43.20',
        8082,
        legacy: true,
        pin: pinDeviceB,
      );
      await pumpScreen(tester);
      await enterIp(tester, '192.168.43.20');
      expectNoTokenRoute();
      expect(
        find.text(KovaLinkText.message(KovaLinkProblem.identityMismatch)),
        findsOneWidget,
      );
      expect(target.attached, isEmpty);
      expect(link.session, isNull);
      expect(settings.value.registeredComma?.pin, fixturePin(pinDeviceA));
      expect(tokens.tokens, {pinDeviceA: testToken});
    },
  );
  testWidgets('wrong network scope is not accepted by the IP route', (
    tester,
  ) async {
    probe.answers['100.90.80.70:8083'] = _health(
      '100.90.80.70',
      8083,
      scope: 'wifi',
    );
    await pumpScreen(tester);
    await enterIp(tester, '100.90.80.70:8083');
    expectNoTokenRoute();
    expect(
      find.text(KovaLinkText.message(KovaLinkProblem.notKova)),
      findsOneWidget,
    );
    expect(target.attached, isEmpty);
    expect(link.session, isNull);
  });
  testWidgets(
    'discovered legacy server offers update guidance, not token registration',
    (tester) async {
      probe.answers['192.168.43.20:8082'] = _health(
        '192.168.43.20',
        8082,
        legacy: true,
      );
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('comma-picker-browse')));
      await tester.pumpAndSettle();
      expect(auto.phase, AutoConnectPhase.choosing);
      expectNoTokenRoute();
      expect(
        find.byKey(const ValueKey('auto-connect-register-192.168.43.20:8082')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('registered-comma-card')), findsNothing);
      expect(find.textContaining('등록하면 연결할 수 있어요'), findsNothing);
      expect(
        find.text(
          KovaLinkText.message(KovaLinkProblem.networkReadUpdateRequired),
        ),
        findsWidgets,
      );
      await enterIp(tester, '192.168.43.20');
      expectNoTokenRoute();
      expect(target.attached, isEmpty);
    },
  );
}
