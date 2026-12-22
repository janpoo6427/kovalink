import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/settings/vehicle_features_card.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'support/fake_kova_gateway.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

void main() {
  testWidgets(
    'zero objects never means radar off; BSM and lane setting separate',
    (tester) async {
      final gateway = GatewayController()
        ..mode = GatewayMode.live
        ..lastTelemetryAt = DateTime.now()
        ..scene = RoadScene.fromJson({
          'schemaVersion': 2,
          'monotonicTimeNanos': 0,
          'speedMps': 0,
          'setSpeedMps': 0,
          'steeringAngleDegrees': 0,
          'engaged': false,
          'objects': [],
          'plannedPath': [],
          'leftLane': [],
          'rightLane': [],
          'autoLaneChange': {
            'setting': 'on',
            'laneChange': 'off',
            'auto': 'none',
            'blindSpotLeft': false,
            'blindSpotRight': true,
            'blindSpotFresh': true,
          },
        });
      final settings = KovaParamsController(pollInterval: null);
      addTearDown(gateway.dispose);
      addTearDown(settings.dispose);
      tester.view.physicalSize = const Size(412, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: VehicleFeaturesCard(gateway: gateway, settings: settings),
            ),
          ),
        ),
      );
      // Saved telemetry preference is not evidence of the applied setting.
      expect(find.text('자동'), findsNothing);
      expect(find.textContaining('현재 적용 · 확인 불가'), findsOneWidget);
      expect(find.textContaining('현재 동작 · 대기'), findsOneWidget);
      expect(find.text('신호 수신'), findsOneWidget);
      expect(find.textContaining('왼쪽 경고 없음 · 오른쪽 감지'), findsOneWidget);
      expect(find.text('레이더 트랙'), findsOneWidget);
      expect(find.text('확인할 수 없음'), findsOneWidget);
      expect(find.text('꺼짐'), findsNothing);
      expect(tester.takeException(), isNull);
      gateway.lastTelemetryAt = DateTime.now().subtract(
        const Duration(seconds: 10),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('자동'), findsNothing);
      expect(find.text('신호 수신'), findsNothing);
      expect(find.text('확인할 수 없음'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('demo is not reported as real vehicle capability', (
    tester,
  ) async {
    final gateway = GatewayController()..mode = GatewayMode.demo;
    final settings = KovaParamsController(pollInterval: null);
    addTearDown(gateway.dispose);
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: VehicleFeaturesCard(gateway: gateway, settings: settings),
          ),
        ),
      ),
    );
    expect(find.textContaining('데모 · 실제 차량 상태 아님'), findsOneWidget);
    expect(find.text('확인할 수 없음'), findsNWidgets(2));
    expect(find.text('사용 중'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('lane change mode from the gateway, older builds from setting', () {
    AutoLaneChangeMode mode(Map<String, dynamic> json) =>
        AutoLaneChangeStatus.fromJson(json).mode;
    expect(mode({'mode': 'off', 'setting': 'off'}), AutoLaneChangeMode.off);
    expect(mode({'mode': 'nudge', 'setting': 'off'}), AutoLaneChangeMode.nudge);
    expect(mode({'mode': 'auto', 'setting': 'on'}), AutoLaneChangeMode.auto);
    expect(mode({'mode': 'new'}), AutoLaneChangeMode.unknown);
    expect(mode({'setting': 'on'}), AutoLaneChangeMode.auto);
    expect(mode({'setting': 'off'}), AutoLaneChangeMode.nudge);
    expect(mode({}), AutoLaneChangeMode.unknown);
  });

  for (final applied in <int?>[null, 0, 1, 2]) {
    testWidgets(
      'lane applied $applied uses gateway titles, never saved value',
      (tester) async {
        final server = FakeKovaGateway(
          catalog: {
            'schemaVersion': 1,
            'revision': 1,
            'defaultLocale': 'ko',
            'groups': [
              {'id': 'steering', 'title': '조향'},
            ],
            'settings': [
              {
                'key': 'steering.lane_change_mode',
                'groupId': 'steering',
                'type': 'enum',
                'title': '차선 변경',
                'options': [0, 1, 2],
                'optionTitles': {
                  '0': {'ko': '서버 정지'},
                  '1': {'ko': '서버 수동'},
                  '2': {'ko': '서버 자동'},
                },
                'defaultValue': 2,
                'appliedValue': applied,
                'applyState': 'applying',
                'availability': 'available',
                'runtimeStates': [
                  {'title': '차선 변경 작동', 'state': 'active'},
                ],
              },
            ],
          },
        );
        final settings = KovaParamsController(
          pollInterval: null,
          clientFactory: (endpoint, error) => KovaParamsClient.tryCreate(
            endpoint,
            transport: server,
            onError: error,
          ),
        );
        final gateway = GatewayController()
          ..mode = GatewayMode.live
          ..lastTelemetryAt = DateTime.now();
        addTearDown(settings.dispose);
        addTearDown(gateway.dispose);
        await settings.connect('http://127.0.0.1:18082');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: VehicleFeaturesCard(
                  gateway: gateway,
                  settings: settings,
                ),
              ),
            ),
          ),
        );
        final label = applied == null
            ? '확인 불가'
            : ['서버 정지', '서버 수동', '서버 자동'][applied];
        expect(find.textContaining('현재 적용 · $label'), findsOneWidget);
        expect(find.textContaining('저장된 설정 · 서버 자동'), findsOneWidget);
        Color? laneColor() =>
            tester.widget<Icon>(find.byIcon(Icons.alt_route)).color;
        final context = tester.element(find.byType(VehicleFeaturesCard));
        final colors = Theme.of(context).colorScheme;
        expect(laneColor(), colors.primary);
        expect(find.text('사용 중'), findsOneWidget);
        for (final age in [
          const Duration(seconds: 5),
          const Duration(milliseconds: 6001),
          const Duration(seconds: -1),
        ]) {
          final now = DateTime.now();
          gateway.lastTelemetryAt = now;
          settings.lastReadAt = now.subtract(age);
          await tester.pump(const Duration(seconds: 1));
          final accepted = !age.isNegative && age < const Duration(seconds: 6);
          expect(
            find.textContaining('현재 적용 · ${accepted ? label : '확인 불가'}'),
            findsOneWidget,
          );
          expect(
            laneColor(),
            accepted ? colors.primary : colors.onSurfaceVariant,
          );
          expect(find.text('사용 중'), accepted ? findsOneWidget : findsNothing);
          expect(find.textContaining('저장된 설정 · 서버 자동'), findsOneWidget);
        }
        // Fresh settings cannot make a future-dated telemetry frame current.
        settings.lastReadAt = DateTime.now();
        gateway.lastTelemetryAt = DateTime.now().add(
          const Duration(seconds: 1),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(find.textContaining('현재 적용 · 확인 불가'), findsOneWidget);
        expect(laneColor(), colors.onSurfaceVariant);
        expect(find.text('사용 중'), findsNothing);
        settings.lastReadAt = DateTime.now().subtract(
          const Duration(minutes: 5),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(find.textContaining('현재 적용 · 확인 불가'), findsOneWidget);
        expect(find.textContaining('저장된 설정 · 확인 불가'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  test('runtime states preserve off, waiting, unsupported and unknown', () {
    expect(runtimeFeatureLabel('active'), '사용 중');
    expect(runtimeFeatureLabel('waiting'), '대기');
    expect(runtimeFeatureLabel('unsupported'), '이 차량에서 미지원');
    expect(runtimeFeatureLabel('off'), '꺼짐');
    expect(runtimeFeatureLabel('new-state'), '확인할 수 없음');
  });

  test('automatic cruise preparing while comma starts up', () {
    // kovapilot 11/30: the waiting start reports preparing until comma has started up
    expect(runtimeFeatureLabel('preparing'), '준비 중');
  });
}
