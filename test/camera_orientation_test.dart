import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/models/road_scene.dart';

Rect painted(PerspectiveCamera camera, Size size) {
  Rect? bounds;
  final recorder = PictureRecorder();
  final scene = RoadScene.fromJson({
    'speedMps': 16.67,
    'monotonicTimeNanos': 0,
  });
  final frame = SceneDirector().update(scene, size);
  RoadWorldPainter(
    scene: scene,
    director: DirectorFrame(
      camera: camera,
      rollRadians: 0,
      path: frame.path,
      blindSpots: frame.blindSpots,
      leadTone: frame.leadTone,
    ),
    onVehicleDrawn: (o, p, s) {
      if (o == null) bounds = s.bounds;
    },
  ).paint(Canvas(recorder), size);
  recorder.endRecording().dispose();
  return bounds!;
}

void main() {
  for (final speed in [0.0, 15.0, 30.0]) {
    test(
      'close elevated physical camera and panel-relative body framing $speed',
      () {
        final reference = SceneDirector.chaseCamera(
          const Size(400, 800),
          speed,
        );
        for (final size in const [
          Size(412, 824),
          Size(320, 640),
          Size(915, 308),
          Size(640, 288),
          Size(1200, 796),
        ]) {
          final camera = SceneDirector.chaseCamera(size, speed);
          expect(camera.eye.x, closeTo(reference.eye.x, 1e-10));
          expect(camera.eye.z, closeTo(reference.eye.z, 1e-10));
          expect(camera.pitchRadians, closeTo(reference.pitchRadians, 1e-10));
          expect(camera.pitchRadians, closeTo(0.80, 1e-10));
          expect(camera.horizonY, lessThan(size.height * 0.12));
          final unshifted = PerspectiveCamera(
            eye: camera.eye,
            pitchRadians: camera.pitchRadians,
            focalPixels: camera.focalPixels,
            center: Offset(size.width / 2, size.height / 2),
            viewportSize: size,
          );
          final before = painted(unshifted, size),
              after = painted(camera, size);
          debugPrint(
            'CLOSE_BODY $size speed=$speed bounds=$after widthFraction=${after.width / size.width} heightFraction=${after.height / size.height} bottomFraction=${after.bottom / size.height} pitch=${camera.pitchRadians} fov=${camera.verticalFov(size.height)}',
          );
          expect(after.height / size.height, inInclusiveRange(0.17, 0.31));
          expect(after.width / size.width, lessThanOrEqualTo(0.245));
          expect(after.bottom / size.height, inInclusiveRange(0.85, 0.88));
          expect(after.width, closeTo(before.width, 0.001));
          expect(after.height, closeTo(before.height, 0.001));
          expect(after.bottom, lessThan(size.height - 8));
          expect(after.top, greaterThan(0));
          expect(after.center.dx, closeTo(size.width / 2, 0.1));
        }
      },
    );
  }
}
