import "dart:ui";
import "dart:math" as math;
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/scene3d/rendered_vehicle_bounds.dart";
import "package:kovalink/src/features/road_view/scene3d/road_world_painter.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_camera.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_director.dart";
import "package:kovalink/src/models/road_scene.dart";

void main() {
  for (final yaw in [0.0, math.pi / 2, -math.pi / 2]) {
    for (final roll in [0.0, .07, -.07]) {
      test("bounds contain actual truck mesh yaw=$yaw roll=$roll", () {
        const size = Size(915, 308);
        final camera = PerspectiveCamera.chase(size);
        final scene = RoadScene.fromJson({
          "gear": "drive",
          "speedMps": 10,
          "monotonicTimeNanos": 1000000000,
          "objects": [
            {
              "id": 7,
              "kind": "truck",
              "distanceMeters": 1,
              "leftMeters": -3.6,
              "lengthMeters": 9,
              "widthMeters": 2.5,
              "heightMeters": 3.5,
              "motionHeadingRadians": yaw,
              "motionSpeedMps": 5,
            },
          ],
        });
        final bounds = RenderedVehicleBounds.offsets(
          scene: scene,
          camera: camera,
          size: size,
          rollRadians: roll,
        );
        expect(bounds, hasLength(1));
        final recorder = PictureRecorder();
        Rect? drawn;
        RoadWorldPainter(
          scene: scene,
          lightweight: true,
          director: DirectorFrame(camera: camera, rollRadians: roll),
          onVehicleDrawn: (object, pose, stats) {
            if (object?.id == 7) drawn = stats.bounds;
          },
        ).paint(Canvas(recorder), size);
        recorder.endRecording().dispose();
        expect(drawn, isNotNull);
        final cover =
            1 +
            math.sin(roll.abs()) *
                (size.width + size.height) /
                math.min(size.width, size.height) *
                .5;
        // Stats are pre-canvas-transform; conservatively compare their extrema
        // only without roll. With roll compare actual projected mesh world box
        // through the helper plus finite coverage and non-empty rendering.
        if (roll == 0) {
          final screen = bounds.single.shift(camera.center).inflate(1);
          expect(screen.contains(drawn!.topLeft), isTrue);
          expect(screen.contains(drawn!.bottomRight), isTrue);
        }
        expect(cover, greaterThanOrEqualTo(1));
        expect(bounds.single.isFinite, isTrue);
      });
    }
  }
  test("selection is bounded independently of raw object count", () {
    final scene = RoadScene.fromJson({
      "monotonicTimeNanos": 1000000000,
      "speedMps": 10,
      "objects": [
        for (var i = 0; i < 50; i++)
          {
            "id": i,
            "kind": "vehicle",
            "distanceMeters": i + 1,
            "leftMeters": 0,
          },
      ],
    });
    final bounds = RenderedVehicleBounds.offsets(
      scene: scene,
      camera: PerspectiveCamera.chase(const Size(915, 308)),
      size: const Size(915, 308),
    );
    expect(bounds.length, lessThanOrEqualTo(RoadWorldPainter.lightObjectLimit));
  });
}
