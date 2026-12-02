import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_theme.dart';
import 'package:kovalink/src/gpu_scene/road_world_glb.dart';
import 'package:kovalink/src/gpu_scene/scene_look.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/vehicle_model_manifest.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const vehicle = EgoVehicleProfile.builtIn;
  const size = Size(1080, 1920);
  test('zero blend identical; top-down switches to showroom camera', () {
    final road = DirectorFrame(camera: PerspectiveCamera.chase(size));
    expect(
      identical(SceneDirector.showroomFrame(road, size, vehicle, 0), road),
      isTrue,
    );
    expect(road.showroom, 0);
    final top = DirectorFrame(camera: TopDownCamera(size));
    expect(
      identical(SceneDirector.showroomFrame(top, size, vehicle, 0), top),
      isTrue,
    );
    final studio = SceneDirector.showroomFrame(top, size, vehicle, 1);
    expect(studio.showroom, 1);
    expect(studio.camera, isA<PerspectiveCamera>());
  });
  for (final viewport in [
    const Size(1080, 2340),
    const Size(1920, 1080),
    const Size(800, 800),
  ]) {
    test('studio body and interpolated camera fit $viewport', () {
      final road = DirectorFrame(
        camera: SceneDirector.chaseCamera(viewport, 0),
      );
      final dims = vehicle.dimensions;
      for (final t in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final f = SceneDirector.showroomFrame(road, viewport, vehicle, t);
        expect(f.showroom, t);
        for (final x in [-dims.length, 0.0]) {
          for (final y in [-dims.width / 2, dims.width / 2]) {
            for (final z in [0.0, dims.height]) {
              final p = f.camera.project(V3(x, y, z));
              expect(p, isNotNull);
              expect(p!.offset.dx.isFinite && p.offset.dy.isFinite, isTrue);
              expect((Offset.zero & viewport).contains(p.offset), isTrue);
            }
          }
        }
      }
    });
  }
  for (final viewport in [
    const Size(344, 882),
    const Size(412, 915),
    const Size(915, 412),
    const Size(800, 800),
    const Size(1366, 1024),
  ]) {
    test('front-facing car fills reserved viewport $viewport', () {
      final c = SceneDirector.showroomCamera(viewport, vehicle);
      expect(c.eye.x, greaterThan(0), reason: 'camera is in front of bumper');
      expect(c.faceVisible(const V3(0, 0, 1), const V3(1, 0, 0)), isTrue);
      final d = vehicle.dimensions;
      final points = [
        for (final x in [-d.length, 0.0])
          for (final y in [-d.width / 2, d.width / 2])
            for (final z in [0.0, d.height]) c.project(V3(x, y, z))!.offset,
      ];
      final xs = points.map((p) => p.dx).toList()..sort();
      final ys = points.map((p) => p.dy).toList()..sort();
      final body = Rect.fromLTRB(xs.first, ys.first, xs.last, ys.last);
      final reserved = SceneDirector.showroomBounds(viewport);
      for (final p in points) {
        expect(reserved.contains(p), isTrue);
      }
      expect(
        body.width / reserved.width > .90 ||
            body.height / reserved.height > .90,
        isTrue,
        reason: 'fills at least one limiting axis, not a tiny car',
      );
      expect((body.center - reserved.center).distance, lessThan(2));
      expect(
        identical(c, SceneDirector.showroomCamera(viewport, vehicle)),
        isTrue,
        reason: 'do not solve framing every animation frame',
      );
    });
  }
  test('large SUV body fits studio without changing its dimensions', () {
    const suv = EgoVehicleProfile(
      displayName: 'large SUV',
      dimensions: VehicleDimensions(
        length: 5.2,
        width: 2,
        height: 1.8,
        wheelbase: 3.1,
      ),
      appearance: VehicleAppearance(),
    );
    for (final viewport in [const Size(1080, 2340), const Size(1920, 1080)]) {
      final c = SceneDirector.showroomCamera(viewport, suv);
      for (final x in [-5.2, 0.0]) {
        for (final y in [-1.0, 1.0]) {
          for (final z in [0.0, 1.8]) {
            expect(
              (Offset.zero & viewport).contains(c.project(V3(x, y, z))!.offset),
              isTrue,
            );
          }
        }
      }
    }
  });
  test('yaw single, batch and GPU camera basis agree', () {
    final c = SceneDirector.showroomCamera(size, vehicle);
    final points = Float64List.fromList([-4, 0, 0, 0, 1, 1, -2, -1, 1.8]);
    final screen = Float32List(6), depth = Float64List(3);
    c.projectAll(points, screen, depth);
    for (var i = 0; i < 3; i++) {
      final point = V3(points[i * 3], points[i * 3 + 1], points[i * 3 + 2]);
      final p = c.project(point)!;
      expect(screen[i * 2], closeTo(p.offset.dx, 0.001));
      expect(screen[i * 2 + 1], closeTo(p.offset.dy, 0.001));
      expect(depth[i], closeTo(c.depthOf(point), 1e-9));
      final d = point - c.eye;
      expect(
        depth[i],
        closeTo(
          d.x * c.forward.x + d.y * c.forward.y + d.z * c.forward.z,
          1e-9,
        ),
      );
    }
    final aim = c.project(c.eye + c.forward.scale(10))!;
    expect((aim.offset - c.center).distance, lessThan(1e-8));
    expect(c.yawRadians.abs(), greaterThan(0.4));
  });
  test('studio GPU world tiny, deterministic, contains no road', () {
    final look = SceneLook.resolve(SceneTheme.clear, RoadType.highway);
    final world = RoadWorldGlb.build(RoadScene.idle, look, showroom: 1);
    final bytes = ByteData.sublistView(world.glb);
    final json =
        jsonDecode(
              utf8.decode(
                world.glb.sublist(20, 20 + bytes.getUint32(12, Endian.little)),
              ),
            )
            as Map;
    final names = (json['nodes'] as List).map((n) => n['name']).toList();
    expect(names, ['StudioBackdrop', 'StudioFloor', 'StudioPad']);
    expect(world.lamps, isEmpty);
    final later = DemoDriveScenario(
      route: DemoRoute.city,
    ).sceneAt(const Duration(seconds: 70));
    expect(RoadWorldGlb.build(later, look, showroom: 1).glb, world.glb);
    expect(world.triangles, lessThan(100));
    expect(
      world.glb,
      RoadWorldGlb.build(RoadScene.idle, look, showroom: 1).glb,
    );
    expect(
      RoadWorldGlb.build(RoadScene.idle, look).glb,
      RoadWorldGlb.build(RoadScene.idle, look, showroom: 0).glb,
    );
  });
  test('software showroom only ego, unchanged physical dimensions', () {
    final recorder = PictureRecorder();
    var count = 0;
    final road = DirectorFrame(camera: PerspectiveCamera.chase(size));
    RoadWorldPainter(
      scene: DemoDriveScenario(
        route: DemoRoute.city,
      ).sceneAt(const Duration(seconds: 70)),
      vehicle: vehicle,
      director: SceneDirector.showroomFrame(road, size, vehicle, 1),
      onVehicleDrawn: (object, pose, stats) {
        count++;
        expect(object, isNull);
        expect(pose.rearX, -vehicle.dimensions.length);
        expect(pose.length, vehicle.dimensions.length);
        expect(pose.width, vehicle.dimensions.width);
      },
    ).paint(Canvas(recorder), size);
    recorder.endRecording().dispose();
    expect(count, 1);
  });
}
