// kovalink_review_fixes (비서실장님 12/17 01:44 검토 L1): KovaLink reads the
// comma's device settings only - they are changed on kovaweb. An older gateway
// still sends `readWrite` settings and takes writes from a connection it
// authenticated (a loopback development connection, or this phone's earlier
// owner authentication on Wi-Fi). The app's own read-only policy locks every
// control and sends no write to it. The fake gateway answers like that older
// gateway (test/fixtures/kova_params_catalog.json, `readWrite`); a real older
// comma is not checked here.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/settings/kova_info_screen.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';

import 'support/fake_kova_gateway.dart';

const _loopback = 'http://127.0.0.1:18082';
const _lan = 'http://192.168.0.10:8082';

/// The connections an older gateway lets write: loopback development, and a
/// Wi-Fi address with this phone's earlier owner authentication.
const _writable = [(_loopback, false), (_lan, true)];

/// One change for every editable kind in the fixture: a control-risk toggle,
/// an integer slider, a number and a choice.
const _changes = <String, Object>{
  'steering.always_on': true,
  'e2e.level': 8,
  'e2e.gain': 1.5,
  'e2e.mode': 'lively',
};

const _bannerText = '설정 변경은 콤마 설정 웹(kovaweb)에서 해 주세요.';
const _lineText = '보기만 할 수 있어요. kovaweb에서 바꿔요.';

KovaParamsController _controller(
  FakeKovaGateway gateway, {
  required bool readOnly,
  bool authenticated = false,
}) => KovaParamsController(
  clientFactory: (endpoint, onError) => KovaParamsClient.tryCreate(
    endpoint,
    transport: gateway,
    onError: onError,
  ),
  pollInterval: null,
  isAuthenticated: () => authenticated,
  readOnly: readOnly,
);

Future<void> _pumpPanel(
  WidgetTester tester,
  KovaParamsController kova,
  String address,
) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [KovaParamsPanel(controller: kova, address: address)],
        ),
      ),
    ),
  );
  for (final id in ['steering', 'e2e']) {
    await tester.tap(find.byKey(PageStorageKey('kova-group-panel-$id')));
    await tester.pumpAndSettle();
  }
}

Future<void> _openDetail(WidgetTester tester, String key) async {
  final open = find.byKey(ValueKey('kova-more-$key'));
  await tester.ensureVisible(open);
  await tester.tap(open);
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.pageBack();
  await tester.pumpAndSettle();
}

void main() {
  test('without the policy an older gateway takes a write on these '
      'connections (the gap the policy closes)', () async {
    for (final (address, authenticated) in _writable) {
      final gateway = FakeKovaGateway();
      final kova = _controller(
        gateway,
        readOnly: false,
        authenticated: authenticated,
      );
      addTearDown(kova.dispose);
      expect(await kova.connect(address), isNull, reason: address);
      expect(kova.writeLock, KovaWriteLock.none, reason: address);
      for (final key in _changes.keys) {
        final setting = kova.document!.setting(key)!;
        expect(setting.access, KovaParamAccess.readWrite, reason: key);
        expect(kova.lockReasonFor(setting), isNull, reason: '$address $key');
      }
      await kova.setValue('e2e.level', 8);
      expect(gateway.posts.single['value'], 8, reason: address);
    }
  });

  test('read-only: a direct change sends nothing to an older gateway, on '
      'loopback or with an earlier owner authentication', () async {
    for (final (address, authenticated) in _writable) {
      final gateway = FakeKovaGateway();
      final kova = _controller(
        gateway,
        readOnly: true,
        authenticated: authenticated,
      );
      addTearDown(kova.dispose);
      expect(await kova.connect(address), isNull, reason: address);
      expect(kova.readOnly, isTrue);
      expect(kova.writeLock, KovaWriteLock.appReadOnly, reason: address);
      expect(KovaParamsController.writeLockReason(kova.writeLock), _bannerText);
      final saved = {
        for (final key in _changes.keys)
          key: kova.document!.setting(key)!.value,
      };
      final revision = kova.document!.revision;
      final reads = gateway.gets;
      for (final MapEntry(:key, :value) in _changes.entries) {
        final setting = kova.document!.setting(key)!;
        expect(setting.access, KovaParamAccess.readWrite, reason: key);
        expect(kova.lockReasonFor(setting), _lineText, reason: key);
        expect(await kova.setValue(key, value), isNull, reason: key);
        expect(
          await kova.setValue(key, value, reviewedSetting: setting),
          isNull,
          reason: key,
        );
      }
      // No write, and not even the re-read that comes before one.
      expect(gateway.posts, isEmpty, reason: address);
      expect(gateway.gets, reads, reason: address);
      expect(gateway.values, isEmpty, reason: address);
      expect(gateway.revision, revision, reason: address);
      expect(kova.pending, isEmpty);
      expect(kova.notices, isEmpty);
      // Reading is as it was.
      expect(await kova.refresh(), isTrue, reason: address);
      expect(gateway.gets, reads + 1, reason: address);
      expect({
        for (final key in _changes.keys)
          key: kova.document!.setting(key)!.value,
      }, saved);
      expect(gateway.posts, isEmpty, reason: address);
    }
  });

  testWidgets('read-only: every control is off, the reason is shown, and '
      'touching them sends nothing', (tester) async {
    final gateway = FakeKovaGateway();
    final kova = _controller(gateway, readOnly: true, authenticated: true);
    addTearDown(kova.dispose);
    await kova.connect(_lan);
    await _pumpPanel(tester, kova, _lan);
    expect(find.text(_bannerText), findsOneWidget);
    expect(find.textContaining('설정을 바꿀 수 있어요'), findsNothing);

    await _openDetail(tester, 'steering.always_on');
    final toggle = find.byKey(const ValueKey('kova-toggle-steering.always_on'));
    expect(tester.widget<Switch>(toggle).onChanged, isNull);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('주행에 영향을 주는 설정'), findsNothing);
    expect(find.byKey(const ValueKey('kova-confirm-change')), findsNothing);
    await _back(tester);

    for (final key in ['e2e.level', 'e2e.gain']) {
      await _openDetail(tester, key);
      expect(
        tester
            .widget<Slider>(find.byKey(ValueKey('kova-slider-$key')))
            .onChanged,
        isNull,
        reason: key,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(ValueKey('kova-input-$key')))
            .enabled,
        isFalse,
        reason: key,
      );
      final apply = find.byKey(ValueKey('kova-apply-$key'));
      expect(tester.widget<IconButton>(apply).onPressed, isNull, reason: key);
      for (final direction in [-1, 1]) {
        final step = find.byKey(ValueKey('kova-step-$key-$direction'));
        expect(step, findsOneWidget, reason: '$key $direction');
        expect(tester.widget<IconButton>(step).onPressed, isNull);
        await tester.tap(step);
        await tester.pumpAndSettle();
      }
      await _back(tester);
    }

    await _openDetail(tester, 'e2e.mode');
    final choice = find.byKey(const ValueKey('kova-choice-e2e.mode'));
    expect(tester.widget<OutlinedButton>(choice).onPressed, isNull);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kova-options-e2e.mode')), findsNothing);
    await _back(tester);

    // Driving: no "stop to change" hint either - nothing changes from here.
    gateway.offroad = false;
    await kova.refresh();
    await tester.pump();
    expect(find.byKey(const ValueKey('kova-onroad-banner')), findsNothing);
    expect(find.text(_bannerText), findsOneWidget);
    expect(gateway.posts, isEmpty);
  });

  testWidgets('the settings screen on its own makes a read-only connection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = GatewayController();
    addTearDown(gateway.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(
            controller: gateway,
            settings: SettingsController(store: MemorySettingsStore()),
            initialTab: SettingsTab.kovapilot,
          ),
        ),
      ),
    );
    await tester.pump();
    // kovalink_webtab_1217: the kovapilot tab is kovaweb now - the settings
    // list is not in it. The screen's own connection is the one its
    // Git·차량 정보 page gets; it is read-only like before.
    expect(find.byType(KovaParamsPanel), findsNothing);
    await tester.tap(find.byKey(const ValueKey('kova-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kova-open-info')));
    await tester.pumpAndSettle();
    final info = tester.widget<KovaInfoScreen>(find.byType(KovaInfoScreen));
    expect(info.kova.readOnly, isTrue);
    expect(info.kova.writeLock, KovaWriteLock.appReadOnly);
  });

  testWidgets('the app makes its settings connection read-only', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await tester.pumpWidget(const KovaLinkApp());
    await tester.pump();
    final home = tester.widget<KovaLinkHome>(find.byType(KovaLinkHome));
    final readOnly = home.kovaParams?.readOnly;
    final lock = home.kovaParams?.writeLock;
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
    expect(readOnly, isTrue);
    expect(lock, KovaWriteLock.appReadOnly);
  });
}
