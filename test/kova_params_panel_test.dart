import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';

import 'support/fake_kova_gateway.dart';
import 'support/settings_nav.dart';

KovaParamsController _controller(FakeKovaGateway gateway) =>
    KovaParamsController(
      clientFactory: (endpoint, onError) => KovaParamsClient.tryCreate(
        endpoint,
        transport: gateway,
        onError: onError,
      ),
      pollInterval: null,
    );

Future<void> _pumpPanel(WidgetTester tester, KovaParamsController kova) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            KovaParamsPanel(
              controller: kova,
              address: 'http://127.0.0.1:18082',
            ),
          ],
        ),
      ),
    ),
  );
  if (kova.document != null) await _openGroups(tester);
}

Future<void> _openGroups(WidgetTester tester) async {
  for (final id in ["steering", "e2e"]) {
    await tester.tap(find.byKey(PageStorageKey("kova-group-panel-$id")));
    await tester.pumpAndSettle();
  }
}

Future<void> _openDetail(WidgetTester tester, String key) async {
  final open = find.byKey(ValueKey('kova-more-$key'));
  await tester.ensureVisible(open);
  await tester.tap(open);
  await tester.pumpAndSettle();
}

void main() {
  late FakeKovaGateway gateway;
  late KovaParamsController kova;

  setUp(() {
    gateway = FakeKovaGateway();
    kova = _controller(gateway);
  });

  tearDown(() => kova.dispose());

  testWidgets('group borders are absent and dividers only separate rows', (
    tester,
  ) async {
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    for (final id in ['steering', 'e2e']) {
      final finder = find.byKey(PageStorageKey('kova-group-panel-$id'));
      final tile = tester.widget<ExpansionTile>(finder);
      expect(tile.shape, const Border());
      expect(tile.collapsedShape, const Border());
      final children = tile.children;
      expect(children.first, isNot(isA<Divider>()));
      expect(children.last, isNot(isA<Divider>()));
      final rows = children
          .where((w) => w is KovaSettingTile || w is KovaSettingBundleTile)
          .length;
      expect(children.whereType<Divider>().length, rows > 0 ? rows - 1 : 0);
    }
  });

  testWidgets('shows steering and cruise runtime status separately', (
    tester,
  ) async {
    final item = (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .first;
    item['runtimeStates'] = [
      {
        'title': {'ko': '조향'},
        'state': 'paused',
      },
      {
        'title': {'ko': '크루즈'},
        'state': 'manualRequired',
      },
    ];
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    expect(find.text('조향 · 일시중지'), findsOneWidget);
    expect(find.text('크루즈 · 수동 재개 필요'), findsOneWidget);
  });

  testWidgets('shows the automatic cruise preparing while comma starts up', (
    tester,
  ) async {
    final item = (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .first;
    item['runtimeStates'] = [
      {
        'title': {'ko': '크루즈'},
        'state': 'preparing',
      },
    ];
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    expect(find.text('크루즈 · 준비 중'), findsOneWidget);
  });

  testWidgets('shows gateway dependency state alongside the saved setting', (
    tester,
  ) async {
    final setting = (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .first;
    setting['dependencies'] = [
      {
        'title': {'ko': 'openpilot 종방향 제어'},
        'state': 'pendingRestart',
      },
      {
        'title': {'ko': '충족된 조건'},
        'state': 'met',
      },
    ];
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    expect(find.text('openpilot 종방향 제어 · 다음 시동부터 적용'), findsOneWidget);
    expect(find.textContaining('충족된 조건'), findsNothing);
    expect(
      find.byKey(const ValueKey('kova-more-steering.always_on')),
      findsOneWidget,
    );
  });

  testWidgets('draws groups and settings only from the document', (
    tester,
  ) async {
    await _pumpPanel(tester, kova);
    expect(find.byKey(const ValueKey('kova-connection-card')), findsNothing);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('kova-refresh')))
          .onPressed,
      isNull,
    );
    expect(find.byKey(const ValueKey('kova-empty')), findsOneWidget);
    expect(find.text('항시 조향'), findsNothing);

    // Connection is managed by the device page, not this settings panel.
    await kova.connect('http://127.0.0.1:18082');
    await tester.pump();
    expect(find.byKey(const ValueKey('kova-settings-header')), findsOneWidget);
    expect(find.text("항시 조향"), findsNothing);
    await _openGroups(tester);
    expect(find.text("조향"), findsOneWidget);
    expect(find.text('통신 시험용'), findsOneWidget);
    expect(find.text('항시 조향'), findsOneWidget);
    expect(find.text('숨긴 시험 항목'), findsNothing);
    expect(
      find.byKey(const ValueKey('kova-more-steering.always_on')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('kova-more-e2e.level')), findsOneWidget);
    expect(find.byKey(const ValueKey('kova-more-e2e.mode')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('kova-lock-e2e.build_label')),
      findsOneWidget,
    );
    expect(find.text('시동을 끈 뒤 변경'), findsNothing);
    expect(find.text('다음 시동부터 적용'), findsNothing);
    expect(find.text('아직 차에서 동작 안 함'), findsOneWidget);
    expect(find.text('준비 중'), findsNothing);
    expect(find.textContaining('개발용 연결'), findsOneWidget);

    // A renamed catalog title shows up without any app change.
    final steering = (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .first;
    (steering['title'] as Map)['ko'] = '새 이름';
    await tester.tap(find.byKey(const ValueKey('kova-refresh')));
    await tester.pump();
    expect(find.text('새 이름'), findsOneWidget);
  });

  testWidgets('description is short until 자세히 is tapped', (tester) async {
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    expect(
      find.byKey(const ValueKey('kova-details-steering.always_on')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('kova-more-steering.always_on')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('kova-details-steering.always_on')),
      findsOneWidget,
    );
    expect(find.textContaining('필요 기능: alwaysSteering'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets('control risk asks first; cancel sends nothing', (tester) async {
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    await _openDetail(tester, 'steering.always_on');
    await tester.tap(
      find.byKey(const ValueKey('kova-toggle-steering.always_on')),
    );
    await tester.pumpAndSettle();
    expect(find.text('주행에 영향을 주는 설정'), findsOneWidget);
    expect(find.textContaining('실제 동작은 아직 바뀌지 않아요'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(gateway.posts, isEmpty);
  });

  testWidgets('confirmed change shows 보내는 중 until the gateway answers', (
    tester,
  ) async {
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    await _openDetail(tester, 'steering.always_on');
    gateway.hold = Completer<void>();
    await tester.tap(
      find.byKey(const ValueKey('kova-toggle-steering.always_on')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kova-confirm-change')));
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('kova-pending-steering.always_on')),
      findsOneWidget,
    );
    expect(kova.document!.setting('steering.always_on')!.value, isFalse);
    final toggle = tester.widget<Switch>(
      find.byKey(const ValueKey('kova-toggle-steering.always_on')),
    );
    expect(toggle.onChanged, isNull);

    gateway.hold!.complete();
    gateway.hold = null;
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('kova-pending-steering.always_on')),
      findsNothing,
    );
    expect(find.textContaining('저장했어요'), findsOneWidget);
    expect(kova.document!.setting('steering.always_on')!.value, isTrue);
  });

  testWidgets('enum sheet sends the picked option', (tester) async {
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    await _openDetail(tester, 'e2e.mode');
    await tester.tap(find.byKey(const ValueKey('kova-choice-e2e.mode')));
    await tester.pumpAndSettle();
    expect(find.text('차분하게'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kova-option-e2e.mode-lively')));
    await tester.pumpAndSettle();
    expect(gateway.posts.single['value'], 'lively');
    expect(find.text('저장값 활발하게'), findsOneWidget);
  });

  testWidgets('numeric switch sends integer values in both directions', (
    tester,
  ) async {
    final setting = (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((setting) => setting['key'] == 'steering.always_on');
    setting
      ..['type'] = 'enum'
      ..['control'] = 'switch'
      ..['options'] = [0, 1]
      ..['defaultValue'] = 0
      ..['optionTitles'] = {
        '0': {'ko': '끔', 'en': 'Off'},
        '1': {'ko': '켬', 'en': 'On'},
      };
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    await _openDetail(tester, 'steering.always_on');
    final toggle = find.byKey(const ValueKey('kova-toggle-steering.always_on'));
    expect(tester.widget<Switch>(toggle).value, isFalse);
    for (final value in [1, 0]) {
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kova-confirm-change')));
      await tester.pumpAndSettle();
      expect(gateway.posts.last['value'], isA<int>());
      expect(gateway.posts.last['value'], value);
      expect(tester.widget<Switch>(toggle).value, value == 1);
    }
  });

  testWidgets('number input rejects out-of-range text locally', (tester) async {
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    await _openDetail(tester, 'e2e.level');
    await tester.enterText(
      find.byKey(const ValueKey('kova-input-e2e.level')),
      '12',
    );
    await tester.tap(find.byKey(const ValueKey('kova-apply-e2e.level')));
    await tester.pump();
    expect(find.text('0–10 사이로 골라 주세요.'), findsOneWidget);
    expect(gateway.posts, isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('kova-input-e2e.level')),
      '8',
    );
    await tester.tap(find.byKey(const ValueKey('kova-apply-e2e.level')));
    await tester.pump();
    await tester.pump();
    expect(gateway.posts.single['value'], 8);
    expect(kova.document!.setting('e2e.level')!.value, 8);
  });

  testWidgets('native longitudinal saves the reviewed value only in Park', (
    tester,
  ) async {
    final setting = (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((item) => item['key'] == 'steering.always_on');
    setting
      ..['key'] = 'cruise.openpilot_longitudinal'
      ..['type'] = 'enum'
      ..['control'] = 'switch'
      ..['options'] = [0, 1]
      ..['defaultValue'] = 0
      ..['applyPolicy'] = 'restart'
      ..['savePolicy'] = 'parked';
    gateway.offroad = false;
    gateway.parked = false;
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    await _openDetail(tester, 'cruise.openpilot_longitudinal');
    final toggle = find.byKey(
      const ValueKey('kova-toggle-cruise.openpilot_longitudinal'),
    );
    expect(tester.widget<Switch>(toggle).onChanged, isNull);
    gateway.parked = true;
    await kova.refresh();
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kova-confirm-change')));
    await tester.pumpAndSettle();
    expect(gateway.posts.single['expectedValue'], 0);
    expect(gateway.posts.single['value'], 1);
  });

  testWidgets('LAN connection is read-only with every control disabled', (
    tester,
  ) async {
    await kova.connect('http://192.168.0.10:8082');
    await _pumpPanel(tester, kova);
    expect(find.textContaining('이 연결에는 설정을 바꿀 권한이 없어요'), findsOneWidget);
    await _openDetail(tester, 'steering.always_on');
    final toggle = tester.widget<Switch>(
      find.byKey(const ValueKey('kova-toggle-steering.always_on')),
    );
    expect(toggle.onChanged, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openDetail(tester, 'e2e.level');
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('kova-slider-e2e.level')),
    );
    expect(slider.onChanged, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openDetail(tester, 'e2e.mode');
    final choice = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('kova-choice-e2e.mode')),
    );
    expect(choice.onPressed, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openDetail(tester, 'steering.always_on');
    await tester.tap(
      find.byKey(const ValueKey('kova-toggle-steering.always_on')),
    );
    await tester.pump();
    expect(gateway.posts, isEmpty);
  });

  testWidgets('onroad banner and offroad item lock', (tester) async {
    gateway.offroad = false;
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    expect(find.byKey(const ValueKey('kova-onroad-banner')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('kova-lock-steering.always_on')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('kova-lock-e2e.level')), findsNothing);
  });

  testWidgets(
    'onroad a saved restart setting stays editable and shows pending',
    (tester) async {
      gateway.offroad = false;
      final setting = (gateway.catalog['settings'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((setting) => setting['key'] == 'e2e.level');
      setting
        ..['applyPolicy'] = 'restart'
        ..['savePolicy'] = 'anytime'
        ..['applyState'] = 'pendingRestart'
        ..['appliedValue'] = 4;
      await kova.connect('http://127.0.0.1:18082');
      await _pumpPanel(tester, kova);
      await _openDetail(tester, 'e2e.level');
      expect(
        tester
            .widget<Slider>(find.byKey(const ValueKey('kova-slider-e2e.level')))
            .onChanged,
        isNotNull,
      );
      expect(find.text('저장됨 · 다음 시동부터 적용'), findsOneWidget);
      expect(find.text('저장값 3 단계 · 현재 적용값 4 단계'), findsOneWidget);
      setting['applyState'] = 'applied';
      await kova.refresh();
      await tester.pump();
      expect(find.text('적용됨'), findsOneWidget);
    },
  );

  testWidgets('P unlocks parked settings and offroad settings', (tester) async {
    gateway.offroad = false;
    final setting = (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((setting) => setting['key'] == 'e2e.level');
    setting['applyPolicy'] = 'parked';
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    expect(find.text('P에 두고 완전히 정차한 뒤 바꿀 수 있어요.'), findsOneWidget);
    gateway.parked = true;
    await kova.refresh();
    await tester.pump();
    expect(find.byKey(const ValueKey('kova-lock-e2e.level')), findsNothing);
    // janpoo6427 2026-11-27: offroad and restart settings are changed in P too.
    expect(find.text('시동을 끈 뒤 바꿀 수 있어요.'), findsNothing);
    expect(
      kova.lockReasonFor(kova.document!.setting('steering.always_on')!),
      isNull,
    );
    await kova.setValue('e2e.level', 8);
    expect(gateway.posts.single['value'], 8);
  });

  testWidgets('saved Park setting distinguishes pending from applied', (
    tester,
  ) async {
    gateway.offroad = false;
    final setting = (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((setting) => setting['key'] == 'e2e.level');
    setting
      ..['applyPolicy'] = 'parked'
      ..['savePolicy'] = 'anytime'
      ..['applyState'] = 'pendingParked'
      ..['appliedValue'] = 4;
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    await _openDetail(tester, 'e2e.level');
    final slider = find.byKey(const ValueKey('kova-slider-e2e.level'));
    expect(tester.widget<Slider>(slider).onChanged, isNotNull);
    expect(find.text('저장됨 · P 정차 시 적용'), findsOneWidget);
    expect(find.text('저장값 3 단계 · 현재 적용값 4 단계'), findsOneWidget);
    setting['applyState'] = 'applied';
    gateway.parked = true;
    await kova.refresh();
    await tester.pump();
    expect(find.text('적용됨'), findsOneWidget);
    expect(find.textContaining('현재 적용값'), findsNothing);
  });

  testWidgets(
    'curve slowdown waits for longitudinal control independently of Park',
    (tester) async {
      const key = 'cruise.curve_slowdown';
      final setting = (gateway.catalog['settings'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((setting) => setting['key'] == 'steering.always_on');
      setting
        ..['key'] = key
        ..['availability'] = 'available'
        ..['applyPolicy'] = 'parked'
        ..['savePolicy'] = 'anytime'
        ..['applyState'] = 'awaitingLongitudinal';
      gateway.offroad = false;
      await kova.connect('http://127.0.0.1:18082');
      await _pumpPanel(tester, kova);
      await _openDetail(tester, 'cruise.curve_slowdown');

      expect(find.text('종방향 제어 적용 대기'), findsOneWidget);
      expect(find.text('저장됨 · P 정차 시 적용'), findsNothing);
      expect(
        tester
            .widget<Switch>(find.byKey(const ValueKey('kova-toggle-$key')))
            .onChanged,
        isNotNull,
      );
      expect(find.textContaining('현재 적용값'), findsNothing);

      setting
        ..['availability'] = 'unsupported'
        ..['guide'] = {'ko': '게이트웨이의 사용 불가 안내'}
        ..['access'] = 'readOnly'
        ..remove('applyState');
      await kova.refresh();
      await tester.pump();
      expect(find.text('게이트웨이의 사용 불가 안내'), findsWidgets);
      expect(find.byKey(const ValueKey('kova-toggle-$key')), findsNothing);
    },
  );

  testWidgets('conflict and rejection notices are drawn', (tester) async {
    await kova.connect('http://127.0.0.1:18082');
    await _pumpPanel(tester, kova);
    gateway.externalWrite('e2e.mode', 'calm');
    await kova.setValue('e2e.mode', 'lively');
    await tester.pump();
    expect(find.textContaining('다른 곳에서 먼저 바뀌었어요'), findsOneWidget);
    gateway.offroad = false;
    gateway.reportOffroad = false;
    await kova.refresh();
    await kova.setValue('steering.always_on', true);
    await tester.pump();
    expect(find.textContaining('시동을 꺼야 저장할 수 있어요'), findsOneWidget);
  });

  group('settings screen', () {
    Future<void> pumpScreen(
      WidgetTester tester,
      SettingsController settings,
    ) async {
      tester.view.physicalSize = const Size(900, 3600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final gatewayController = GatewayController();
      addTearDown(gatewayController.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              controller: gatewayController,
              settings: settings,
              kovaParams: kova,
            ),
          ),
        ),
      );
    }

    // kovalink_mockup_1217 (승인 시안 01): no tab bar. The summary opens 콤마
    // 설정 웹, 설치 안내 and 더 많은 앱 설정, and the bottom bar is 연결 · 로드뷰 ·
    // 설정; still no 연결 상태 tab or session card anywhere.
    testWidgets('the summary opens only kovapilot, install and more settings', (
      tester,
    ) async {
      final settings = SettingsController(store: MemorySettingsStore());
      await pumpScreen(tester, settings);
      expect(find.byKey(const ValueKey('settings-tabs')), findsNothing);
      expect(find.byKey(const ValueKey('kova-connection-card')), findsNothing);
      for (final key in [
        'settings-open-kovaweb',
        'settings-open-install',
        'settings-open-more',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      final nav = find.byKey(const ValueKey('settings-nav'));
      expect(
        find.descendant(of: nav, matching: find.byType(TextButton)),
        findsNWidgets(3),
      );
      for (final label in ['연결', '로드뷰', '설정']) {
        expect(
          find.descendant(of: nav, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(find.text('연결 상태'), findsNothing);
      expect(find.byKey(const ValueKey('session-card')), findsNothing);
      expect(
        find.byKey(const ValueKey('settings-connect-entry')),
        findsNothing,
      );

      await openMoreSettings(tester);
      expect(find.text('로드뷰 화면'), findsOneWidget);
      expect(find.text('연결 상태'), findsNothing);
      expect(find.byKey(const ValueKey('session-card')), findsNothing);

      await openSettingsTab(tester, SettingsTab.kovapilot);
      expect(
        find.byKey(const ValueKey('kova-settings-header')),
        findsOneWidget,
      );
      // No comma found yet: no address (there is no comma.local default).
      // kovalink_webtab_1217: the kovapilot tab is kovaweb, so with no comma
      // it offers 접속 시도 instead of the old empty settings list.
      expect(find.byKey(const ValueKey('kovaweb-try')), findsOneWidget);
      expect(find.byType(KovaParamsPanel), findsNothing);
      expect(find.byKey(const ValueKey('kova-connection-card')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('kova-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kova-open-connect')), findsOneWidget);
      expect(find.byKey(const ValueKey('session-card')), findsNothing);
      expect(find.text('로드뷰 화면'), findsNothing);

      await openSettingsTab(tester, SettingsTab.install);
      expect(find.byKey(const ValueKey('install-address')), findsOneWidget);
      expect(find.byKey(const ValueKey('kova-settings-header')), findsNothing);
      expect(find.text('로드뷰 화면'), findsNothing);
      expect(find.byKey(const ValueKey('session-card')), findsNothing);
    });
  });

  group('applied state (janpoo 11/27)', () {
    Map<String, dynamic> level() => (gateway.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((setting) => setting['key'] == 'e2e.level');

    testWidgets('never shows the old ambiguous save/restart badges', (
      tester,
    ) async {
      gateway.offroad = false;
      for (final setting
          in (gateway.catalog['settings'] as List)
              .cast<Map<String, dynamic>>()) {
        setting['savePolicy'] = 'parked';
        setting['applyState'] = 'awaitingStart';
      }
      await kova.connect('http://127.0.0.1:18082');
      await _pumpPanel(tester, kova);
      expect(find.text('P 정차 중 저장'), findsNothing);
      expect(find.text('다음 시작 때 확인'), findsNothing);
      expect(find.text('재시작 후 적용'), findsNothing);
      expect(find.text('저장됨 · 다음 시동부터 적용'), findsNothing);
    });

    testWidgets(
      'restart notice requires a saved change and disappears after revert or application',
      (tester) async {
        final item = level()
          ..['applyPolicy'] = 'restart'
          ..['applyState'] = 'awaitingStart';
        await kova.connect('http://127.0.0.1:18082');
        await _pumpPanel(tester, kova);
        expect(find.text('저장됨 · 다음 시동부터 적용'), findsNothing);
        item['appliedValue'] = 4;
        await kova.refresh();
        await tester.pump();
        expect(find.text('저장됨 · 다음 시동부터 적용'), findsOneWidget);
        item['applyState'] = 'pendingRestart';
        item['appliedValue'] = 3;
        await kova.refresh();
        await tester.pump();
        expect(find.text('저장됨 · 다음 시동부터 적용'), findsNothing);
        item['appliedValue'] = 4;
        await kova.refresh();
        await tester.pump();
        expect(find.text('저장됨 · 다음 시동부터 적용'), findsOneWidget);
        item['applyState'] = 'applied';
        item['appliedValue'] = 3;
        await kova.refresh();
        await tester.pump();
        expect(find.text('저장됨 · 다음 시동부터 적용'), findsNothing);
      },
    );

    testWidgets('live value says applied now, then applying while it lands', (
      tester,
    ) async {
      gateway.offroad = false;
      level()
        ..['applyPolicy'] = 'immediate'
        ..['savePolicy'] = 'anytime'
        ..['applyState'] = 'applied';
      await kova.connect('http://127.0.0.1:18082');
      await _pumpPanel(tester, kova);
      expect(
        find.byKey(const ValueKey('kova-badge-policy-e2e.level')),
        findsOneWidget,
      );
      expect(find.text('바로 적용됨'), findsWidgets);
      level()
        ..['applyState'] = 'applying'
        ..['appliedValue'] = 4;
      await kova.refresh();
      await tester.pump();
      expect(find.text('저장됨 · 적용 중'), findsOneWidget);
      expect(find.text('저장값 3 단계 · 현재 적용값 4 단계'), findsOneWidget);
    });

    testWidgets(
      'gateway applyState is displayed without locally inferring dependency conditions',
      (tester) async {
        level()
          ..['applyPolicy'] = 'immediate'
          ..['savePolicy'] = 'anytime'
          ..['applyState'] = 'applied'
          ..['dependencies'] = [
            {
              'title': {'ko': 'openpilot 종방향 제어 적용'},
              'state': 'unsupported',
            },
          ];
        gateway.values['e2e.level'] = 7;
        await kova.connect('http://127.0.0.1:18082');
        await _pumpPanel(tester, kova);
        expect(find.text('저장됨 · 아래 조건이 맞아야 동작'), findsNothing);
        expect(find.text('openpilot 종방향 제어 적용 · 이 차량에서 미지원'), findsOneWidget);
      },
    );

    testWidgets('a refused save starts with 저장 안 됨', (tester) async {
      gateway.offroad = false;
      level()['applyPolicy'] = 'parked';
      gateway.parked = true;
      await kova.connect('http://127.0.0.1:18082');
      await _pumpPanel(tester, kova);
      gateway.parked = false;
      await kova.setValue('e2e.level', 8);
      await tester.pump();
      expect(find.textContaining('저장 안 됨 · '), findsOneWidget);
      expect(gateway.posts, isEmpty);
    });
  });
}
