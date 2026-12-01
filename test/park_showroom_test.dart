import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/park_showroom_policy.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

RoadScene scene(String gear, {double speed = 0}) => RoadScene.fromJson({
  'schemaVersion': 2,
  'monotonicTimeNanos': 1000000000,
  'gear': gear,
  'speedMps': speed,
});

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
    test('only explicit stopped P, never stopped D/R/N/unknown', () {
      expect(eligible('park'), isTrue);
      for (final gear in ['drive', 'reverse', 'neutral', 'unknown']) {
        expect(eligible(gear), isFalse, reason: gear);
      }
      expect(eligible('park', speed: 1), isFalse);
      expect(eligible('park', speed: -1), isFalse);
    });
    test('fresh live data or demo only', () {
      expect(eligible('park', age: const Duration(milliseconds: 2999)), isTrue);
      expect(eligible('park', age: const Duration(seconds: 3)), isFalse);
      expect(eligible('park', age: const Duration(seconds: -1)), isFalse);
      for (final mode in GatewayMode.values) {
        expect(
          eligible('park', mode: mode),
          mode == GatewayMode.live || mode == GatewayMode.demo,
        );
      }
      expect(
        ParkShowroomPolicy.shouldShow(
          scene: scene('park'),
          mode: GatewayMode.live,
          now: now,
        ),
        isFalse,
      );
    });
  });

  testWidgets(
    'P-D-P uses wall-clock tween even if telemetry timestamp is frozen',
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
            gpuSurfaceBuilder: (_, request) {
              frame = request;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(frame!.director.showroom, 1);
      expect(
        find.byKey(const ValueKey('park-vehicle-features')),
        findsOneWidget,
      );
      gateway.scene = scene('drive');
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final middle = frame!.director.showroom;
      expect(middle, greaterThan(0));
      expect(middle, lessThan(1));
      gateway.scene = scene('park');
      gateway.notifyListeners();
      await tester.pump();
      expect(frame!.director.showroom, closeTo(middle, .001));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(frame!.director.showroom, 1);
      gateway.scene = scene('drive');
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(frame!.director.showroom, 0);
      expect(find.byKey(const ValueKey('park-vehicle-features')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('stale P expires; disconnect uses an explicitly offline studio', (
    tester,
  ) async {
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
            return const SizedBox();
          },
        ),
      ),
    );
    expect(frame!.director.showroom, 1);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(frame!.director.showroom, 0);
    gateway.lastTelemetryAt = DateTime.now();
    gateway.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(frame!.director.showroom, 1);
    gateway.mode = GatewayMode.error;
    gateway.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(frame!.director.showroom, 1);
    expect(
      find.byKey(const ValueKey('offline-showroom-status')),
      findsOneWidget,
    );
    // Support chip stays available offline; only current telemetry is absent.
    expect(find.byKey(const ValueKey('park-vehicle-features')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('explicit driver and top-down views retain their cameras in P', (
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
              return const SizedBox();
            },
          ),
        ),
      );
      expect(frame!.director.showroom, 0);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
