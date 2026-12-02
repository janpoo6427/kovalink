// Actual Filament CPU update latency, excluding capture/readback (not FPS).
import "dart:convert";
import "dart:io";
import "dart:ui";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_director.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_theme.dart";
import "package:kovalink/src/gpu_scene/gpu_road_renderer.dart";
import "package:kovalink/src/models/ego_vehicle_profile.dart";
import "package:kovalink/src/services/demo_drive_scenario.dart";
import "headless_gpu.dart";

void main() {
  test(
    "deterministic road update CPU benchmark",
    () async {
      const size = Size(320, 240);
      final gpu = await HeadlessGpu.create(320, 240);
      final renderer = GpuRoadRenderer(gpu.viewer);
      final results = <String, Object>{};
      for (final name in [
        "repeat-day",
        "moving-day",
        "repeat-night",
        "moving-night",
        "showroom-transition",
      ]) {
        final director = SceneDirector();
        final demo = DemoDriveScenario(route: DemoRoute.city);
        final times = <double>[];
        final triangles = <int>[];
        for (var i = 0; i < 44; i++) {
          final moving = name.startsWith("moving");
          final scene = demo.sceneAt(
            Duration(milliseconds: 30000 + (moving ? i * 50 : 0)),
          );
          var frame = director.update(scene, size);
          if (name == "showroom-transition") {
            frame = SceneDirector.showroomFrame(
              frame,
              size,
              EgoVehicleProfile.builtIn,
              (i % 12) / 11,
            );
          }
          final input = GpuFrameInput(
            scene: scene,
            director: frame,
            width: 320,
            height: 240,
            theme: name.endsWith("night") ? SceneTheme.night : SceneTheme.clear,
          );
          final sw = Stopwatch()..start();
          final stats = await renderer.update(input);
          sw.stop();
          if (i >= 8) {
            times.add(sw.elapsedMicroseconds / 1000);
            triangles.add(stats.worldTriangles);
          }
          // Flush actual render work outside the measured update interval.
          await gpu.capture();
        }
        final sorted = [...times]..sort();
        results[name] = {
          "mean_ms": times.reduce((a, b) => a + b) / times.length,
          "p50_ms": sorted[sorted.length ~/ 2],
          "p95_ms": sorted[(sorted.length * .95).ceil() - 1],
          "max_ms": sorted.last,
          "samples_ms": times,
          "triangles": triangles,
        };
      }
      final output = Platform.environment["KOVA_ROAD_PERF_OUT"]!;
      File(
        output,
      ).writeAsStringSync(const JsonEncoder.withIndent("  ").convert(results));
      // ignore: avoid_print
      print(
        jsonEncode(
          results.map(
            (k, v) => MapEntry(
              k,
              Map.of(v as Map)
                ..remove("samples_ms")
                ..remove("triangles"),
            ),
          ),
        ),
      );
      await renderer.dispose();
    },
    skip: Platform.environment["KOVA_ROAD_PERF_OUT"] == null,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
