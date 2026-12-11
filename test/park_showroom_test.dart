import 'package:flutter/material.dart';
import 'support/active_road_surface.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/park_showroom_policy.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

RoadScene scene(String gear, {double speed = 0}) => RoadScene.fromJson({
  'schemaVersion': 2,
  'monotonicTimeNanos': 1000000000,
  'gear': gear,
  'speedMps': speed,
});

RoadWorldPainter canvas(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((widget) => widget.painter)
    .whereType<RoadWorldPainter>()
    .single;

void expectCanvas(
  WidgetTester tester,
  GatewayController gateway, {
  double showroom = 0,
}) {
  expect(find.byKey(const ValueKey('test-showroom-gpu')), findsNothing);
  final surface = activeRoadSurface(tester);
  expect(surface.painter, isA<FreshRoadPainter>());
  expect(surface.scene, same(gateway.scene));
  expect(surface.director.showroom, showroom);
}

void main() {
  group('Park showroom eligibility', () {
    final now = DateTime(2026, 11, 29);
    bool eligible(
      String gear, {
      double speed = 0,
      GatewayMode mode = GatewayMode.live,
      Duration age = Duration.zero,
    }) => ParkShowroomPolicy.shouldShow(
      scene: scene(gear, speed: speed),
      mode: mode,
      now: now,
      lastTelemetryAt: now.subtract(age),
    );
    test('only D selects road, regardless of speed', () {
      for (final gear in ['park', 'reverse', 'neutral', 'unknown']) {
        expect(eligible(gear), isTrue, reason: gear);
      }
      expect(eligible('drive'), isFalse);
      expect(eligible('drive', speed: 20), isFalse);
    });
    test('only fresh live D or demo D selects road', () {
      expect(
        eligible('drive', age: const Duration(milliseconds: 2999)),
        isFalse,
      );
      expect(eligible('drive', age: const Duration(seconds: 3)), isTrue);
      expect(eligible('drive', age: const Duration(seconds: -1)), isTrue);
      for (final mode in GatewayMode.values) {
        expect(
          eligible('drive', mode: mode),
          mode != GatewayMode.live && mode != GatewayMode.demo,
        );
      }
      expect(
        ParkShowroomPolicy.shouldShow(
          scene: scene('drive'),
          mode: GatewayMode.live,
          now: now,
        ),
        isTrue,
      );
    });
  });

  testWidgets('reduced motion changes D and showroom without camera tween', (
    tester,
  ) async {
    final gateway = GatewayController()
      ..mode = GatewayMode.demo
      ..scene = scene('park');
    addTearDown(gateway.dispose);
    GpuSurfaceRequest? frame;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: RoadViewScreen(
            controller: gateway,
            gpuSurfaceBuilder: (_, request) {
              frame = request;
              return const SizedBox(key: ValueKey('test-showroom-gpu'));
            },
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
    expect(frame!.director.showroom, 1);
    gateway.scene = scene('drive');
    gateway.notifyListeners();
    await tester.pump();
    expectCanvas(tester, gateway);
    gateway.scene = scene('park');
    gateway.notifyListeners();
    await tester.pump();
    expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
    expect(frame!.director.showroom, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('connected gear matrix, stopped D, lost data and reconnect', (
    tester,
  ) async {
    final gateway = GatewayController()..mode = GatewayMode.live;
    addTearDown(gateway.dispose);
    GpuSurfaceRequest? frame;
    await tester.pumpWidget(
      MaterialApp(
        home: RoadViewScreen(
          controller: gateway,
          gpuSurfaceBuilder: (_, request) {
            frame = request;
            return const SizedBox(key: ValueKey('test-showroom-gpu'));
          },
        ),
      ),
    );
    expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
    expect(frame!.director.showroom, 1); // connected, no gear yet
    for (final entry in [
      ('park', 0.0),
      ('drive', 12.0),
      ('drive', 0.0),
      ('neutral', 0.0),
      ('reverse', -2.0),
      ('unknown', 0.0),
      ('park', 0.0),
    ]) {
      gateway.scene = scene(entry.$1, speed: entry.$2);
      gateway.lastTelemetryAt = DateTime.now();
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      if (entry.$1 == 'drive') {
        expectCanvas(tester, gateway);
      } else {
        expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
        expect(frame!.director.showroom, 1, reason: '$entry');
      }
    }
    gateway.telemetryStale = true;
    gateway.scene = scene('drive'); // stale D must not select road
    gateway.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
    expect(frame!.director.showroom, 1);
    gateway.telemetryStale = false;
    gateway.lastTelemetryAt = DateTime.now();
    gateway.scene = scene('park');
    gateway.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
    expect(frame!.director.showroom, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'legacy P-D-P uses wall-clock tween even if telemetry timestamp is frozen',
    (tester) async {
      final gateway = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = scene('park');
      addTearDown(gateway.dispose);
      GpuSurfaceRequest? frame;
      await tester.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            controller: gateway,
            enableFreshRoadDevelopment: false,
            gpuSurfaceBuilder: (_, request) {
              frame = request;
              return const SizedBox(key: ValueKey('test-showroom-gpu'));
            },
          ),
        ),
      );
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(frame!.director.showroom, 1);
      expect(
        find.byKey(const ValueKey('park-vehicle-features')),
        findsOneWidget,
      );
      gateway.scene = scene('drive');
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsNothing);
      expect(canvas(tester).lightweight, isTrue);
      expect(canvas(tester).scene, same(gateway.scene));
      final middle = canvas(tester).director!.showroom;
      expect(middle, greaterThan(0));
      expect(middle, lessThan(1));
      gateway.scene = scene('park');
      gateway.notifyListeners();
      await tester.pump();
      expect(frame!.director.showroom, closeTo(middle, .001));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(frame!.director.showroom, 1);
      gateway.scene = scene('drive');
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(canvas(tester).director!.showroom, 0);
      expect(canvas(tester).scene, same(gateway.scene));
      expect(find.byKey(const ValueKey('park-vehicle-features')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'stale P stays showroom; disconnect uses explicitly offline studio',
    (tester) async {
      final gateway = GatewayController()
        ..mode = GatewayMode.live
        ..scene = scene('park')
        ..lastTelemetryAt = DateTime.now().subtract(
          const Duration(milliseconds: 2900),
        );
      addTearDown(gateway.dispose);
      GpuSurfaceRequest? frame;
      await tester.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            controller: gateway,
            gpuSurfaceBuilder: (_, request) {
              frame = request;
              return const SizedBox(key: ValueKey('test-showroom-gpu'));
            },
          ),
        ),
      );
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(frame!.director.showroom, 1);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(frame!.director.showroom, 1);
      gateway.lastTelemetryAt = DateTime.now();
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(frame!.director.showroom, 1);
      gateway.mode = GatewayMode.error;
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(frame!.director.showroom, 1);
      expect(
        find.byKey(const ValueKey('offline-showroom-status')),
        findsOneWidget,
      );
      // Support chip stays available offline; only current telemetry is absent.
      expect(
        find.byKey(const ValueKey('park-vehicle-features')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'silent live transport shows offline studio and fresh D restores road',
    (tester) async {
      final gateway = GatewayController()
        ..mode = GatewayMode.live
        ..scene = scene('drive', speed: 12)
        ..lastTelemetryAt = DateTime.now();
      addTearDown(gateway.dispose);
      GpuSurfaceRequest? frame;
      await tester.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            controller: gateway,
            gpuSurfaceBuilder: (_, request) {
              frame = request;
              return const SizedBox(key: ValueKey('test-showroom-gpu'));
            },
          ),
        ),
      );
      expectCanvas(tester, gateway);
      gateway.telemetryStale = true;
      gateway.scene = RoadScene.unavailable;
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(gateway.mode, GatewayMode.live);
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(frame!.director.showroom, 1);
      expect(frame!.scene, same(RoadScene.idle));
      expect(find.text('주행 데이터 수신 중단 · 오프라인 쇼룸'), findsOneWidget);
      gateway.telemetryStale = false;
      gateway.scene = scene('drive', speed: 10);
      gateway.lastTelemetryAt = DateTime.now();
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expectCanvas(tester, gateway);
      expect(activeRoadSurface(tester).scene.gear, VehicleGear.drive);
      expect(
        find.byKey(const ValueKey('offline-showroom-status')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('non-D uses showroom even with driver and top-down preferences', (
    tester,
  ) async {
    final gateway = GatewayController()
      ..mode = GatewayMode.demo
      ..scene = scene('park');
    addTearDown(gateway.dispose);
    for (final view in [SceneViewpoint.driver, SceneViewpoint.topDown]) {
      GpuSurfaceRequest? frame;
      await tester.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            controller: gateway,
            viewpoint: view,
            gpuSurfaceBuilder: (_, request) {
              frame = request;
              return const SizedBox(key: ValueKey('test-showroom-gpu'));
            },
          ),
        ),
      );
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(frame!.director.showroom, 1);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
