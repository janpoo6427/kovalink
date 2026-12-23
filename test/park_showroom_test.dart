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

void expectNoOldRoad(WidgetTester tester) {
  expect(
    tester
        .widgetList<CustomPaint>(find.byType(CustomPaint, skipOffstage: false))
        .map((widget) => widget.painter)
        .whereType<RoadWorldPainter>(),
    isEmpty,
    reason: 'injected studio needs no legacy road or software underlay',
  );
}

void expectCanvas(
  WidgetTester tester,
  GatewayController gateway, {
  double showroom = 0,
}) {
  expect(find.byKey(const ValueKey('test-showroom-gpu')), findsNothing);
  expectNoOldRoad(tester);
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
            enableLegacyRoadForTesting: true,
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
          enableLegacyRoadForTesting: true,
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
    'saved legacy flag P-D-P fades pure studio and Fresh endpoints with frozen telemetry',
    (tester) async {
      final gateway = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = scene('park');
      addTearDown(gateway.dispose);
      final frames = <GpuSurfaceRequest>[];
      await tester.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            enableLegacyRoadForTesting: true,
            controller: gateway,
            enableFreshRoadDevelopment: false,
            gpuSurfaceBuilder: (_, request) {
              frames.add(request);
              return const SizedBox(key: ValueKey('test-showroom-gpu'));
            },
          ),
        ),
      );
      final frozenTimestamp = gateway.scene.monotonicTimeNanos;
      void expectPureEndpoints() {
        expectNoOldRoad(tester);
        expect(frames, isNotEmpty);
        expect(
          frames.every((request) => request.director.showroom == 1),
          isTrue,
          reason: 'even outgoing/reversed studio frames stay at endpoint 1',
        );
        final fresh = find.byKey(
          const ValueKey('fresh-road-development-surface'),
        );
        final studio = find.byKey(const ValueKey('test-showroom-gpu'));
        expect(
          fresh.evaluate().isNotEmpty && studio.evaluate().isNotEmpty,
          isFalse,
          reason: 'fade through ground, never two ego renderers',
        );
        if (fresh.evaluate().isNotEmpty) {
          expectCanvas(tester, gateway);
        }
        expect(gateway.scene.monotonicTimeNanos, frozenTimestamp);
      }

      Future<void> change(String gear) async {
        gateway.scene = scene(gear);
        gateway.notifyListeners();
        await tester.pump();
        expectPureEndpoints();
      }

      Future<void> advance(int milliseconds) async {
        await tester.pump(Duration(milliseconds: milliseconds));
        expectPureEndpoints();
      }

      expectPureEndpoints();
      expect(
        find.byKey(const ValueKey('park-vehicle-features')),
        findsOneWidget,
      );
      await change('drive');
      await advance(100);
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(
        tester
            .widget<Opacity>(
              find.byKey(const ValueKey('fresh-showroom-transition')),
            )
            .opacity,
        inExclusiveRange(0.0, 1.0),
      );
      // Reverse before the outgoing showroom has disappeared.
      await change('park');
      await advance(1200);
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(
        tester
            .widget<Opacity>(
              find.byKey(const ValueKey('fresh-showroom-transition')),
            )
            .opacity,
        1,
      );
      // Complete P-D and verify the incoming road never morphs through oldroad.
      await change('drive');
      await advance(600);
      expectCanvas(tester, gateway);
      expect(
        tester
            .widget<Opacity>(
              find.byKey(const ValueKey('fresh-road-transition')),
            )
            .opacity,
        inExclusiveRange(0.0, 1.0),
      );
      // Rapid D-P-D reversal after Fresh has appeared also stays endpoint-only.
      await change('park');
      await advance(100);
      await change('drive');
      await advance(1200);
      expectCanvas(tester, gateway);
      expect(
        tester
            .widget<Opacity>(
              find.byKey(const ValueKey('fresh-road-transition')),
            )
            .opacity,
        1,
      );
      expect(find.byKey(const ValueKey('park-vehicle-features')), findsNothing);
      await change('park');
      await advance(1200);
      expect(find.byKey(const ValueKey('test-showroom-gpu')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('park-vehicle-features')),
        findsOneWidget,
      );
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
            enableLegacyRoadForTesting: true,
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
            enableLegacyRoadForTesting: true,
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
            enableLegacyRoadForTesting: true,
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
