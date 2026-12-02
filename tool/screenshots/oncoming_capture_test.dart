import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kovalink/src/models/object_orientation.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import '../gpu/headless_gpu.dart';
import 'shot_support.dart';

RoadScene scene(double x) => RoadScene(
  monotonicTimeNanos: 1000000000,
  speedMps: 20,
  setSpeedMps: 20,
  steeringAngleDegrees: 0,
  engaged: false,
  gear: VehicleGear.drive,
  plannedPath: const [
    ScenePoint(forwardMeters: 0, leftMeters: 0),
    ScenePoint(forwardMeters: 120, leftMeters: 0),
  ],
  leftLane: const [],
  rightLane: const [],
  laneLines: [
    for (final y in [-5.4, -1.8, 1.8, 5.4])
      LaneLine(
        points: [
          ScenePoint(forwardMeters: -20, leftMeters: y),
          ScenePoint(forwardMeters: 120, leftMeters: y),
        ],
      ),
  ],
  objects: [
    TrackedObject(
      id: 4,
      distanceMeters: x,
      leftMeters: 3.6,
      relativeSpeedMps: -35,
      moving: true,
      lane: TrackedObjectLane.left,
    ),
    TrackedObject(
      id: 7,
      distanceMeters: x,
      leftMeters: -3.6,
      relativeSpeedMps: -5,
      moving: true,
      lane: TrackedObjectLane.right,
    ),
  ],
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'CPU and GPU oncoming approach captures',
    () async {
      const size = Size(1080, 1200);
      await loadReviewFonts();
      final out = Platform.environment['KOVA_SHOT_DIR'] ?? 'build/shots';
      Directory(out).createSync(recursive: true);
      final gpu = await HeadlessGpu.create(1080, 1200);
      final renderer = GpuRoadRenderer(gpu.viewer);
      for (final x in [30.0, 15.0]) {
        final road = ObjectOrientationTracker().apply(scene(x));
        final director = SceneDirector().update(road, size);
        await savePainter(
          RoadWorldPainter(scene: road, director: director),
          size,
          'oncoming_cpu_${x.toInt()}',
        );
        final stats = await renderer.update(
          GpuFrameInput(
            scene: road,
            director: director,
            width: 1080,
            height: 1200,
            vehicle: VehicleModelLoadResult.bundledDefault.profile,
          ),
        );
        expect(stats.vehicles, greaterThanOrEqualTo(2));
        final px = await gpu.capture(warmup: 3);
        final im = img.Image.fromBytes(
          width: 1080,
          height: 1200,
          bytes: px.buffer,
          numChannels: 4,
          order: img.ChannelOrder.rgba,
        );
        File(
          '$out/oncoming_gpu_${x.toInt()}.png',
        ).writeAsBytesSync(img.encodePng(im));
      }
      await renderer.dispose();
    },
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
