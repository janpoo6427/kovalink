import 'dart:math' as math;
import 'support/active_road_surface.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

RoadScene scene(String gear) => RoadScene.fromJson({
  'schemaVersion': 2,
  'monotonicTimeNanos': 1000000000,
  'gear': gear,
  'speedMps': 0,
});
void main() {
  const vehicle = EgoVehicleProfile.builtIn;
  for (final size in [const Size(412, 915), const Size(915, 412)]) {
    test('all 360 degree angles fit vehicle on $size', () {
      final d = vehicle.dimensions;
      for (var degrees = 0; degrees <= 360; degrees += 15) {
        final c = SceneDirector.showroomCamera(
          size,
          vehicle,
          orbitRadians: degrees * math.pi / 180,
        );
        for (final x in [-d.length, 0.0]) {
          for (final y in [-d.width / 2, d.width / 2]) {
            for (final z in [0.0, d.height]) {
              expect(
                SceneDirector.showroomBounds(
                  size,
                ).contains(c.project(V3(x, y, z))!.offset),
                isTrue,
                reason: 'angle $degrees',
              );
            }
          }
        }
      }
      final initial = SceneDirector.showroomCamera(size, vehicle);
      final full = SceneDirector.showroomCamera(
        size,
        vehicle,
        orbitRadians: 2 * math.pi,
      );
      expect(full.eye.x, closeTo(initial.eye.x, 1e-6));
      expect(full.eye.y, closeTo(initial.eye.y, 1e-6));
    });
  }
  testWidgets(
    'P hides mode icon; drag rotates; D disables drag and returns to road',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = scene('park');
      addTearDown(g.dispose);
      GpuSurfaceRequest? frame;
      await tester.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            enableLegacyRoadForTesting: true,
            controller: g,
            gpuSurfaceBuilder: (_, request) {
              frame = request;
              return const SizedBox(key: ValueKey('showroom-gpu'));
            },
          ),
        ),
      );
      final initial = (frame!.director.camera as PerspectiveCamera).yawRadians;
      expect(find.byKey(const ValueKey('road-view-mode-button')), findsNothing);
      final gesture = find.byKey(const ValueKey('park-orbit-gesture'));
      expect(gesture, findsOneWidget);
      await tester.drag(gesture, const Offset(100, 0));
      await tester.pump();
      final rotated = (frame!.director.camera as PerspectiveCamera).yawRadians;
      expect((rotated - initial).abs(), greaterThan(.5));
      g.scene = scene('drive');
      g.notifyListeners();
      await tester.pump();
      expect(find.byKey(const ValueKey('park-orbit-gesture')), findsNothing);
      // D immediately disables orbit, but the outgoing studio stays at its
      // pure endpoint until its fade ends. No legacy road camera is exposed.
      DirectorFrame roadFrame() => activeRoadSurface(tester).director;
      final studioElement = find
          .byKey(const ValueKey('showroom-gpu'))
          .evaluate()
          .single;
      expect(frame!.director.showroom, 1);
      expect(
        (frame!.director.camera as PerspectiveCamera).yawRadians,
        closeTo(rotated, 1e-6),
      );
      await tester.drag(find.byType(RoadViewScreen), const Offset(100, 0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('park-orbit-gesture')), findsNothing);
      expect(
        find.byKey(const ValueKey('showroom-gpu')).evaluate().single,
        same(studioElement),
      );
      expect(frame!.director.showroom, 1);
      expect(
        (frame!.director.camera as PerspectiveCamera).yawRadians,
        closeTo(rotated, 1e-6),
      );
      expect(
        find.byKey(const ValueKey('fresh-road-development-surface')),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('showroom-gpu')), findsNothing);
      expect(studioElement.mounted, isFalse);
      expect(activeRoadSurface(tester).painter, isA<FreshRoadPainter>());
      await tester.pump(const Duration(milliseconds: 500));
      expect(roadFrame().showroom, 0);
      expect(activeRoadSurface(tester).painter, isA<FreshRoadPainter>());
      expect(activeRoadSurface(tester).scene, same(g.scene));
      expect(
        (activeRoadSurface(tester).camera as PerspectiveCamera).yawRadians,
        0,
      );
      await tester.drag(find.byType(RoadViewScreen), const Offset(100, 0));
      await tester.pump();
      expect(
        (activeRoadSurface(tester).camera as PerspectiveCamera).yawRadians,
        0,
      );
      expect(find.byKey(const ValueKey('showroom-gpu')), findsNothing);
      expect(
        find.byKey(const ValueKey('road-view-mode-button')),
        findsOneWidget,
      );
      g.scene = scene('park');
      g.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.byKey(const ValueKey('showroom-gpu')), findsOneWidget);
      expect(
        (frame!.director.camera as PerspectiveCamera).yawRadians,
        closeTo(initial, 1e-6),
      );
      expect(find.byKey(const ValueKey('road-view-mode-button')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
