import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/features/road_view/scene3d/vehicle_mesh_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/models/object_orientation.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'object_orientation_test.dart' show car, frame;

class Probe extends SceneCamera {
  final SceneCamera base = PerspectiveCamera.chase(const Size(1080, 1920));
  Float64List? vertices;
  @override
  double get nearDepth => base.nearDepth;
  @override
  double depthOf(V3 p) => base.depthOf(p);
  @override
  ProjectedPoint? project(V3 p) => base.project(p);
  @override
  double? get horizonY => base.horizonY;
  @override
  double pixelsPerMeter(double d) => base.pixelsPerMeter(d);
  @override
  bool faceVisible(V3 p, V3 n) => base.faceVisible(p, n);
  @override
  V3? get eyePoint => base.eyePoint;
  @override
  void projectAll(Float64List xyz, Float32List screen, Float64List depth) {
    vertices = Float64List.fromList(xyz);
    base.projectAll(xyz, screen, depth);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'actual CPU transformed mesh vertices have same center as GPU rear transform',
    () {
      for (final heading in [0.0, math.pi / 2, -math.pi / 2, math.pi, -2.9]) {
        final o = car(heading: heading, speed: 8);
        final scene = frame([o]);
        VehiclePose? actual;
        final recording = PictureRecorder();
        RoadWorldPainter(
          scene: scene,
          onVehicleDrawn: (object, pose, stats) {
            if (identical(object, o)) actual = pose;
          },
        ).paint(Canvas(recording), const Size(1080, 1920));
        recording.endRecording().dispose();
        expect(actual, isNotNull);
        final pose = actual!;
        final probe = Probe();
        final recorder = PictureRecorder();
        VehicleMeshPainter.paint(
          canvas: Canvas(recorder),
          camera: probe,
          palette: ScenePalette.resolve(SceneTheme.clear, RoadType.unknown),
          mesh: RoadWorldPainter.builtinBodyFor(o).lod0,
          pose: pose,
          shadow: false,
          options: SoftwareRenderOptions.off,
        );
        recorder.endRecording().dispose();
        final v = probe.vertices!;
        final mesh = RoadWorldPainter.builtinBodyFor(o).lod0;
        final (nl, nw, _) = mesh.size;
        final gpu = ObjectOrientation.pose(scene, o, pose.length, 0);
        // Compare every transformed vertex, not just the pose metadata.
        for (var i = 0; i < mesh.vertexCount; i++) {
          final x = mesh.positions[i * 3] * pose.length / nl;
          final y = mesh.positions[i * 3 + 1] * pose.width / nw;
          expect(
            v[i * 3],
            closeTo(
              gpu.rearX + math.cos(heading) * x - math.sin(heading) * y,
              1e-6,
            ),
          );
          expect(
            v[i * 3 + 1],
            closeTo(
              gpu.leftY + math.sin(heading) * x + math.cos(heading) * y,
              1e-6,
            ),
          );
        }
      }
    },
  );
}
