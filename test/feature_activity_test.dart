import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/feature_activity.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/features/settings/vehicle_features_card.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

KovaParamSetting setting({
  List<String> states = const ['active'],
  bool value = true,
  String? applyState,
  String availability = "available",
  String dependency = "met",
}) => KovaParamSetting.parse({
  'key': 'steering.test',
  'groupId': 'steering',
  'type': 'boolean',
  'access': 'readWrite',
  'applyPolicy': 'immediate',
  'availability': availability,
  'dependencies': [
    {
      'condition': 'openpilotLongitudinalApplied',
      'title': 'longitudinal',
      'state': dependency,
    },
  ],
  'risk': 'display',
  'title': '시험 기능',
  'value': value,
  'defaultValue': false,
  'applyState': ?applyState,
  'runtimeStates': [
    for (final s in states) {'title': '조향', 'state': s},
  ],
});
void main() {
  test('green requires explicit running, not support or selected on', () {
    expect(settingIsRunning(setting(), fresh: true), isTrue);
    for (final states in [
      <String>[],
      ['off'],
      ['waiting'],
      ['paused'],
      ['preparing'],
      ['future'],
      ['active', 'off'],
    ]) {
      expect(settingIsRunning(setting(states: states), fresh: true), isFalse);
    }
    expect(settingIsRunning(setting(value: false), fresh: true), isTrue);
    expect(
      settingIsRunning(setting(applyState: 'pendingRestart'), fresh: true),
      isTrue,
    );
    expect(
      settingIsRunning(
        setting(availability: 'unsupported', dependency: 'unmet'),
        fresh: true,
      ),
      isTrue,
    );
    expect(settingIsRunning(setting(), fresh: false), isFalse);
    expect(settingIsRunning(null, fresh: true), isFalse);
  });
  testWidgets('selected value and green update independently', (t) async {
    Future<void> pump(bool fresh) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeatureActivity(id: 'test', setting: setting(), fresh: fresh),
        ),
      ),
    );
    await pump(true);
    expect(
      t.widget<Icon>(find.byKey(const ValueKey('feature-activity-test'))).color,
      const Color(0xFF1E9E6A),
    );
    expect(find.textContaining('선택값:'), findsOneWidget);
    await pump(false);
    expect(
      t.widget<Icon>(find.byKey(const ValueKey('feature-activity-test'))).color,
      isNot(const Color(0xFF1E9E6A)),
    );
    expect(find.textContaining('이전 수신값'), findsOneWidget);
  });
  testWidgets('drive steering chip opens same support detail without writes', (
    t,
  ) async {
    final gateway = GatewayController()
      ..mode = GatewayMode.live
      ..lastTelemetryAt = DateTime.now()
      ..scene = RoadScene.fromJson({
        'schemaVersion': 1,
        'monotonicTimeNanos': 1,
        'speedMps': 10,
        'gear': 'drive',
        'engaged': true,
      });
    final cache = ValueNotifier<VehicleSupportSnapshot?>(
      VehicleSupportSnapshot(
        featureIds: ['independentLateralControl'],
        checkedAt: DateTime(2026, 12, 1),
        identity: 'a' * 64,
      ),
    );
    addTearDown(gateway.dispose);
    addTearDown(cache.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: RoadViewScreen(
          enableLegacyRoadForTesting: true,
          controller: gateway,
          vehicleSupport: cache,
          gpuSurfaceBuilder: (_, r) => const SizedBox(),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey('drive-vehicle-support-chip')));
    await t.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('vehicle-support-details')),
      findsOneWidget,
    );
    expect(find.text('차량 지원 기능(1)'), findsOneWidget);
    final scroll = find
        .descendant(
          of: find.byKey(const ValueKey('vehicle-support-details')),
          matching: find.byType(Scrollable),
        )
        .first;
    await t.scrollUntilVisible(find.text('독립 조향 보조'), 150, scrollable: scroll);
    expect(find.text('독립 조향 보조'), findsOneWidget);
    expect(
      t
          .widget<Icon>(
            find.byKey(
              const ValueKey('feature-activity-independentLateralControl'),
            ),
          )
          .color,
      isNot(const Color(0xFF1E9E6A)),
    );
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('settings no longer embeds support summary', (t) async {
    final gateway = GatewayController();
    final params = KovaParamsController(pollInterval: null);
    addTearDown(gateway.dispose);
    addTearDown(params.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: KovaParamsPanel(
              controller: params,
              address: null,
              gateway: gateway,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(VehicleFeaturesCard), findsNothing);
  });
}
