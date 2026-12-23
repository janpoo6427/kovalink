import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/settings/vehicle_signals.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

Map<String, dynamic> wire({bool fresh = true}) => {
  'monotonicTimeNanos': 1000000000,
  'speedMps': 10,
  'gear': 'drive',
  'engaged': true,
  'plannedPath': [
    {'x': 0, 'y': 0},
    {'x': 12, 'y': 0.2},
    {'x': 30, 'y': 1.4},
  ],
  'leftLane': [
    {'x': 0, 'y': 1.8},
    {'x': 40, 'y': 2.0},
  ],
  'rightLane': [
    {'x': 0, 'y': -1.8},
    {'x': 40, 'y': -1.6},
  ],
  'steeringAngleDegrees': -2.5,
  'doorOpen': true,
  'leftBlinker': false,
  'rightBlinker': true,
  'brakeActive': true,
  'autoLaneChange': {
    'blindSpotFresh': fresh,
    'blindSpotLeft': false,
    'blindSpotRight': true,
  },
};

class Feed extends GatewayController {
  void frame(Map<String, dynamic> json) {
    mode = GatewayMode.live;
    gatewayAuthenticated = true;
    lastTelemetryAt = DateTime.now();
    telemetryStale = false;
    scene = RoadScene.fromJson(json);
    notifyListeners();
  }

  void lost() {
    telemetryStale = true;
    scene = RoadScene.unavailable;
    notifyListeners();
  }
}

void main() {
  test(
    'gateway BEV requires an explicit opt-in even on a legacy top-down preference',
    () {
      final old = AppSettings.fromJson({
        'viewpoint': 'topDown',
        'birdsEyeView': true,
      });
      expect(old.gatewayBev, isFalse);
      final opt = AppSettings.fromJson(old.copyWith(gatewayBev: true).toJson());
      expect(opt.gatewayBev, isTrue);
      expect(opt.copyWith(gatewayBev: false).gatewayBev, isFalse);
    },
  );
  testWidgets('the live view is opt-in via More App Settings, and persists', (
    t,
  ) async {
    t.view.physicalSize = const Size(900, 3600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final gateway = Feed()..frame(wire());
    final store = MemorySettingsStore();
    final settings = SettingsController(store: store);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(controller: gateway, settings: settings),
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey('settings-open-more')));
    await t.pumpAndSettle();
    final switcher = find.widgetWithText(SwitchListTile, '로드뷰 시점');
    expect(t.widget<SwitchListTile>(switcher).value, isFalse);
    await t.tap(switcher);
    await t.pumpAndSettle();
    expect(settings.value.gatewayBev, isTrue);
    final reloaded = SettingsController(store: store);
    await reloaded.load();
    expect(reloaded.value.gatewayBev, isTrue);
    await t.pumpWidget(const SizedBox());
    reloaded.dispose();
    settings.dispose();
    gateway.dispose();
  });
  test('missing and confirmed off stay different after geometry smoothing', () {
    final j = wire()
      ..remove('doorOpen')
      ..remove('rightBlinker')
      ..remove('steeringAngleDegrees');
    final s = RoadScene.fromJson(
      j,
    ).withGeometry(plannedPath: [], laneLines: [], roadEdges: []);
    expect(s.signals.door, isNull);
    expect(s.signals.left, false);
    expect(s.signals.right, isNull);
    expect(s.signals.steering, isNull);
  });
  testWidgets('read-only values, stale BSD, missing door, connection loss', (
    t,
  ) async {
    t.view.physicalSize = const Size(800, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = Feed()..frame(wire());
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VehicleSignalsView(controller: c)),
      ),
    );
    expect(find.text('36 km/h'), findsOneWidget);
    expect(find.text('켜짐'), findsOneWidget);
    expect(find.text('꺼짐'), findsOneWidget);
    expect(find.text('밟음'), findsOneWidget);
    expect(find.text('열림'), findsOneWidget);
    expect(find.text('감지 없음'), findsOneWidget);
    expect(find.text('감지'), findsOneWidget);
    c.frame(wire(fresh: false)..remove('doorOpen'));
    await t.pump();
    expect(find.text('감지 없음'), findsNothing);
    expect(find.text('미수신'), findsNWidgets(3));
    c.lost();
    await t.pump();
    expect(find.text('미수신'), findsNWidgets(9));
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });
  testWidgets(
    'live D draws measured scene with orthographic BEV and no native plugin',
    (t) async {
      final c = Feed()..frame(wire());
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: RoadViewScreen(controller: c, gatewayBev: true)),
        ),
      );
      final hit = find.descendant(
        of: find.byKey(const ValueKey('gateway-bev')),
        matching: find.byType(CustomPaint),
      );
      final painter = t.widget<CustomPaint>(hit).painter! as FreshRoadPainter;
      expect(painter.bevCamera, isA<TopDownCamera>());
      final camera = FreshProjection(
        const Size(800, 600),
        topDown: painter.bevCamera,
      );
      final origin = camera.project(painter.scene.plannedPath.first)!;
      final ahead = camera.project(painter.scene.plannedPath.last)!;
      expect(ahead.dy, lessThan(origin.dy));
      expect(ahead.dx, lessThan(origin.dx));
      expect(painter.scene.plannedPath.length, 3);
      expect(painter.scene.speedKph, 36);
      expect(painter.scene.signals.brake, true);
      expect(painter.scene.signals.door, true);
      expect(find.text('문 열림 · 오른쪽 사각지대'), findsOneWidget);
      c.frame(wire(fresh: false)..remove('doorOpen'));
      await t.pump();
      expect(find.text('사각지대 미수신'), findsOneWidget);
      expect(find.textContaining('문 열림'), findsNothing);
      c.gatewayAuthenticated = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoadViewScreen(
              controller: c,
              gatewayBev: true,
              key: const ValueKey('unverified'),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('gateway-bev')), findsNothing);
      c.lost();
      await t.pump();
      expect(find.byKey(const ValueKey('gateway-bev')), findsNothing);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
