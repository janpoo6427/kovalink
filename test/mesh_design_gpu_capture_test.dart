// Worker-only optional visual verification of the actual GPU renderer.
import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_theme.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import '../tool/gpu/headless_gpu.dart';

void main() {
  test(
    'park GPU studio captures',
    () async {
      final w = int.parse(Platform.environment["KOVA_SHOT_WIDTH"] ?? "960");
      final h = int.parse(Platform.environment["KOVA_SHOT_HEIGHT"] ?? "720");
      final gpu = await HeadlessGpu.create(w, h);
      final renderer = GpuRoadRenderer(gpu.viewer);
      final out = Directory(Platform.environment['KOVA_PARK_GPU_SHOTS']!);
      out.createSync(recursive: true);
      final road = SceneDirector().update(
        RoadScene.idle,
        Size(w * 1.0, h * 1.0),
      );
      for (final theme in [SceneTheme.clear, SceneTheme.night]) {
        for (final angle in [0.0, 1.57, 3.14, -1.57]) {
          const blend = 1.0;
          final frame = SceneDirector.showroomFrame(
            road,
            Size(w * 1.0, h * 1.0),
            EgoVehicleProfile.builtIn,
            blend,
            orbitRadians: angle,
          );
          await renderer.update(
            GpuFrameInput(
              scene: RoadScene.idle,
              director: frame,
              width: w,
              height: h,
              theme: theme,
            ),
          );
          final px = await gpu.capture(warmup: 3);
          final image = img.Image.fromBytes(
            width: w,
            height: h,
            bytes: px.buffer,
            numChannels: 4,
            order: img.ChannelOrder.rgba,
          );
          File(
            '${out.path}/mesh-${theme.name}-$angle.png',
          ).writeAsBytesSync(img.encodePng(image));
        }
      }
      await renderer.dispose();
    },
    skip: Platform.environment['KOVA_PARK_GPU_SHOTS'] == null,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
