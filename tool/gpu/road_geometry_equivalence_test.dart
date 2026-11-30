// Optional byte-for-byte baseline check; KOVA_ROAD_BASELINE_GLB enables it.
// Set KOVA_ROAD_BASELINE_GLB to a baseline directory. WRITE_BASELINE=1 writes
// reference GLBs when run against the baseline revision; otherwise compares.
import "dart:io";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/scene3d/road_world_painter.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_theme.dart";
import "package:kovalink/src/gpu_scene/road_world_glb.dart" as optimized;
import "package:kovalink/src/gpu_scene/scene_look.dart";
import "package:kovalink/src/services/demo_drive_scenario.dart";

void main() {
  test(
    "world and ribbon remain byte-identical to baseline",
    () {
      for (final route in DemoRoute.values) {
        for (final theme in SceneTheme.values) {
          for (final t in [30.0, 30.05]) {
            final scene = DemoDriveScenario(
              route: route,
            ).sceneAt(Duration(milliseconds: (t * 1000).round()));
            final look = SceneLook.resolve(theme, scene.roadType);
            for (final studio in [0.0, .5, 1.0]) {
              for (final ribbon in [false, true]) {
                const layers = SceneLayers(path: false);
                final file = File(
                  "${Platform.environment["KOVA_ROAD_BASELINE_GLB"]}/${route.name}-${theme.name}-$t-$studio-$ribbon.glb",
                );
                final b = optimized.RoadWorldGlb.build(
                  scene,
                  look,
                  layers: layers,
                  showroom: studio,
                  ribbonOnly: ribbon,
                );
                if (Platform.environment["WRITE_BASELINE"] == "1") {
                  file.parent.createSync(recursive: true);
                  file.writeAsBytesSync(b.glb);
                } else {
                  expect(
                    b.glb,
                    file.readAsBytesSync(),
                    reason: "$route $theme $t studio=$studio ribbon=$ribbon",
                  );
                }
              }
            }
          }
        }
      }
    },
    skip: Platform.environment["KOVA_ROAD_BASELINE_GLB"] == null,
  );
}
