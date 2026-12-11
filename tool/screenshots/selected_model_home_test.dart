import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh_loader.dart';
import '../../test/lane_guidance_strip_test.dart' as nav;
import 'shot_support.dart';

void main() {
  for (final night in [false, true]) {
    testWidgets('selected sedan actual home night=$night', (t) async {
      await loadReviewFonts();
      t.view.physicalSize = const Size(412, 915);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = RoadScene.fromJson({
          ...nav.frames['picture'] as Map<String, dynamic>,
          'gear': 'drive',
          'speedMps': 22.0,
          'monotonicTimeNanos': 1000000000,
          'plannedPath': [
            for (var x = 0; x <= 140; x += 4) {'x': x, 'y': 0},
          ],
          'laneLines': [
            for (final y in [-5.4, -1.8, 1.8, 5.4])
              {
                'points': [
                  for (var x = 0; x <= 140; x += 4) {'x': x, 'y': y},
                ],
                'probability': 1,
                'color': 'white',
                'style': 'dashed',
              },
          ],
          'roadEdges': [],
        });
      final model = ValueNotifier(VehicleModelLoadResult.bundledDefault);
      final settings = SettingsController(
        store: MemorySettingsStore(),
        initial: AppSettings(
          sceneTheme: night ? SceneTheme.night : SceneTheme.clear,
        ),
      );
      addTearDown(g.dispose);
      addTearDown(model.dispose);
      addTearDown(settings.dispose);
      final key = GlobalKey();
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(
            key: key,
            child: KovaLinkHome(
              controller: g,
              vehicleModel: model,
              settings: settings,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final original = g.scene;
      for (final name in ['kovalink_sedan', 'toy_car']) {
        final selected = await t.runAsync(() async {
          final loaded = await VehicleModelRepository.loadBundled(
            directory: 'assets/vehicles/$name/',
          );
          final mesh = await VehicleMeshLoader.load(
            loaded.glbAssetPath,
            loaded.manifest,
          );
          expect(mesh.mesh, isNotNull);
          return loaded.withMesh(mesh.mesh, mesh.warnings);
        });
        model.value = selected!;
        await t.pumpAndSettle();
        final painters = t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((p) => p.painter);
        expect(painters.whereType<RoadWorldPainter>(), isEmpty);
        expect(
          painters.whereType<FreshRoadPainter>().single.egoModel,
          same(model.value),
        );
        expect(g.scene, same(original));
        await saveBoundary(t, key, 'home-$name-${night ? 'night' : 'day'}');
        expect(t.takeException(), isNull);
      }
      await t.pumpWidget(const SizedBox());
    });
  }
}
