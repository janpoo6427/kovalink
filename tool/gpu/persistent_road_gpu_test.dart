import "package:flutter/foundation.dart" show listEquals;
// ignore: implementation_imports
import "package:thermion_dart/src/filament/src/implementation/ffi_surface_orientation.dart";
// ignore: implementation_imports
import "package:thermion_dart/src/filament/src/interface/surface_orientation.dart";
import "package:thermion_dart/thermion_dart.dart" show Float32List, TypedData;
import "dart:io";
import "dart:ui";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as img;
import "package:kovalink/src/gpu_scene/persistent_road_geometry.dart";
import "package:kovalink/src/gpu_scene/road_world_glb.dart";
import "package:kovalink/src/gpu_scene/scene_look.dart";
import "package:kovalink/src/gpu_scene/gpu_road_renderer.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_director.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_theme.dart";
import "package:kovalink/src/features/road_view/scene3d/road_world_painter.dart";
import "package:kovalink/src/services/demo_drive_scenario.dart";
import "headless_gpu.dart";
import "persistent_road_baseline.dart" as baseline;

void main() {
  test(
    "persistent actual backend updates, material variants, growth and disposal",
    () async {
      final gpu = await HeadlessGpu.create(320, 240);
      final road = PersistentRoadGeometry(gpu.viewer);
      final demo = DemoDriveScenario(route: DemoRoute.city);
      RoadWorldMesh world(
        int ms, {
        SceneTheme theme = SceneTheme.clear,
        double studio = 0,
        bool ribbon = false,
      }) {
        final scene = demo.sceneAt(Duration(milliseconds: ms));
        return RoadWorldGlb.build(
          scene,
          SceneLook.resolve(theme, scene.roadType),
          layers: const SceneLayers(path: false),
          showroom: studio,
          ribbonOnly: ribbon,
        );
      }

      // Position-only uploads are safe only when the absent-UV tangent
      // generator actually produces the same frame. Verify against native API.
      final a = world(30000).geometry.meshes;
      final b = world(30050).geometry.meshes;
      var checked = 0;
      for (final mesh in a) {
        final peers = b.where((m) => m.name == mesh.name);
        if (peers.isEmpty) continue;
        final p = mesh.primitives.first, q = peers.first.primitives.first;
        if (p.uvs != null ||
            q.uvs != null ||
            !listEquals(p.normals, q.normals) ||
            !listEquals(p.indices, q.indices) ||
            listEquals(p.positions, q.positions)) {
          continue;
        }
        Future<TypedData> quats(dynamic p) async {
          final builder = FFISurfaceOrientationBuilder()
            ..vertexCount(p.vertexCount)
            ..positions(p.positions)
            ..normals(p.normals)
            ..uvs(Float32List(p.vertexCount * 2))
            ..triangleCount(p.indices.length ~/ 3)
            ..trianglesUint32(p.indices);
          final orientation = await builder.build();
          try {
            return await orientation.getQuats(
              QuaternionFormat.FLOAT4,
              p.vertexCount,
            );
          } finally {
            await orientation.destroy();
          }
        }

        final x = await quats(p), y = await quats(q);
        expect(
          x.buffer.asUint8List(),
          y.buffer.asUint8List(),
          reason: mesh.name,
        );
        checked++;
      }
      expect(checked, greaterThan(0));
      await road.update(world(30000), shadows: true);
      final initialLoads = road.materialLoads;
      final initialCreates = road.creates;
      await road.update(world(30000), shadows: true);
      expect(road.uploads, 0);
      expect(road.creates, initialCreates);
      await road.update(world(30050), shadows: true);
      expect(road.uploads, greaterThan(0));
      expect(
        road.creates - initialCreates,
        lessThan(initialCreates),
        reason: "motion must retain most primitive entities",
      );
      expect(
        road.materialLoads,
        initialLoads,
        reason: "motion must not reload material GLB",
      );
      for (final ms in [30100, 32000, 40000, 70000]) {
        await road.update(world(ms), shadows: true);
        await gpu.capture();
      }
      await road.update(world(30000, theme: SceneTheme.night), shadows: true);
      await road.update(world(30000, theme: SceneTheme.rain), shadows: false);
      await road.update(world(30000, studio: .5), shadows: false);
      await road.setVisible(false);
      await gpu.capture();
      await road.setVisible(true);
      await road.update(world(30000, studio: 1), shadows: false);
      await road.update(world(30000, ribbon: true), shadows: false);
      await road.dispose();
      await road.dispose();
      await road.update(world(30000), shadows: true);
      await gpu.capture();
      await road.dispose();
      await gpu.dispose();
    },
    skip: Platform.environment["KOVA_PERSISTENT_GPU"] != "1",
    timeout: const Timeout(Duration(minutes: 10)),
  );

  test(
    "persistent baseline paired portrait captures",
    () async {
      final out = Platform.environment["KOVA_PERSISTENT_SHOTS"]!;
      Directory(out).createSync(recursive: true);
      const w = 540, h = 960;
      final gpu = await HeadlessGpu.create(w, h);
      final demo = DemoDriveScenario(route: DemoRoute.city);
      for (final old in [true, false]) {
        final dynamic renderer = old
            ? baseline.BaselineGpuRoadRenderer(gpu.viewer)
            : GpuRoadRenderer(gpu.viewer);
        for (final theme in [SceneTheme.clear, SceneTheme.night]) {
          for (final ms in [30000, 30050]) {
            final scene = demo.sceneAt(Duration(milliseconds: ms));
            final frame = SceneDirector().update(scene, const Size(540, 960));
            if (old) {
              await renderer.update(
                baseline.GpuFrameInput(
                  scene: scene,
                  director: frame,
                  width: w,
                  height: h,
                  theme: theme,
                ),
              );
            } else {
              await renderer.update(
                GpuFrameInput(
                  scene: scene,
                  director: frame,
                  width: w,
                  height: h,
                  theme: theme,
                ),
              );
            }
            final bytes = await gpu.capture(warmup: 3);
            final im = img.Image.fromBytes(
              width: w,
              height: h,
              bytes: bytes.buffer,
              numChannels: 4,
              order: img.ChannelOrder.rgba,
            );
            File(
              "$out/${old ? "before" : "after"}-${theme.name}-$ms.png",
            ).writeAsBytesSync(img.encodePng(im));
          }
        }
        await renderer.dispose();
      }
      await gpu.dispose();
    },
    skip: Platform.environment["KOVA_PERSISTENT_SHOTS"] == null,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
