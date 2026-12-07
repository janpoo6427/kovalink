import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kovalink/src/gpu_scene/persistent_road_geometry.dart';
import 'package:kovalink/src/gpu_scene/road_world_glb.dart';
import 'package:kovalink/src/gpu_scene/scene_look.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_theme.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/models/road_scene.dart';
import '../tool/gpu/headless_gpu.dart';
import 'cluster_lane_change_test.dart' as fixture;

void main() {
  test(
    'persistent GPU lane colors update, clear and full model path stays visible',
    () async {
      const w = 540, h = 800;
      final gpu = await HeadlessGpu.create(w, h);
      final look = SceneLook.resolve(SceneTheme.clear, RoadType.unknown);
      RoadScene state(Map<String, dynamic>? cluster) => RoadScene.fromJson({
        ...fixture.frame(cluster: cluster),
        'plannedPath': [
          for (final x in [4, 12, 25, 50, 80])
            {'x': x, 'y': x > 25 ? (x - 25) * .012 : 0},
        ],
        'objects': [
          {
            'distanceMeters': 18,
            'leftMeters': 0,
            'relativeSpeedMps': 0,
            'isLead': true,
            'kind': 'vehicle',
          },
        ],
      });
      final neutral = state(null);
      final available = state({
        ...fixture.state(),
        'leftAvailable': true,
        'rightAvailable': true,
      });
      final changing = state({
        ...fixture.state(left: true),
        'leftAvailable': true,
        'rightAvailable': true,
      });
      final right = state({
        ...fixture.state(right: true),
        'leftAvailable': true,
        'rightAvailable': true,
      });
      final stale = RoadScene.unavailable.withGeometry(
        plannedPath: neutral.plannedPath,
        laneLines: neutral.laneLines,
        roadEdges: neutral.roadEdges,
      );
      final road = PersistentRoadGeometry(gpu.viewer);
      RoadWorldMesh mesh(RoadScene s) => RoadWorldGlb.build(
        s,
        look,
        layers: const SceneLayers(path: false, scenery: false),
      );
      await road.update(mesh(neutral), shadows: false);
      final initial = road.creates, loads = road.materialLoads;
      await road.update(mesh(neutral), shadows: false);
      expect(road.creates, initial);
      expect(road.materialLoads, loads);
      await road.update(mesh(available), shadows: false);
      expect(road.materialLoads, greaterThan(loads));
      final availableLoads = road.materialLoads;
      await road.update(mesh(changing), shadows: false);
      expect(road.materialLoads, greaterThan(availableLoads));
      final changingLoads = road.materialLoads;
      await road.update(mesh(changing), shadows: false);
      expect(road.materialLoads, changingLoads);
      await road.update(mesh(neutral), shadows: false);
      expect(road.creates, greaterThan(initial));
      await road.dispose();
      final out = Platform.environment['KOVA_LANE_CAPTURE_DIR'];
      if (out != null) Directory(out).createSync(recursive: true);
      final renderer = GpuRoadRenderer(gpu.viewer);
      for (final theme in [SceneTheme.clear, SceneTheme.night]) {
        for (final entry in {
          'neutral': neutral,
          'available': available,
          'left-changing': changing,
          'right-changing': right,
          'stale': stale,
        }.entries) {
          final frame = SceneDirector().update(
            entry.value,
            const Size(540, 800),
          );
          await renderer.update(
            GpuFrameInput(
              scene: entry.value,
              director: frame,
              width: w,
              height: h,
              theme: theme,
              layers: const SceneLayers(scenery: false),
            ),
          );
          final rgba = await gpu.capture(warmup: 3);
          expect(rgba.any((b) => b > 0), true);
          if (out != null) {
            final image = img.Image.fromBytes(
              width: w,
              height: h,
              bytes: rgba.buffer,
              numChannels: 4,
              order: img.ChannelOrder.rgba,
            );
            File(
              '$out/gpu-${theme.name}-${entry.key}.png',
            ).writeAsBytesSync(img.encodePng(image));
            final recorder = PictureRecorder();
            RoadWorldPainter(
              scene: entry.value,
              director: frame,
              theme: theme,
              layers: const SceneLayers(scenery: false),
            ).paint(Canvas(recorder), const Size(540, 800));
            final picture = recorder.endRecording();
            final cpu = await picture.toImage(w, h);
            final bytes = await cpu.toByteData(format: ImageByteFormat.png);
            File(
              '$out/cpu-${theme.name}-${entry.key}.png',
            ).writeAsBytesSync(bytes!.buffer.asUint8List());
            cpu.dispose();
            picture.dispose();
          }
        }
      }
      await renderer.dispose();
      await gpu.dispose();
    },
    skip: Platform.environment['KOVA_LANE_GPU'] != '1',
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
