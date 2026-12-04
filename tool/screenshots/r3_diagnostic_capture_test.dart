import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh.dart';
import 'shot_support.dart';
import 'park_orbit_capture_test.dart' show parked;

void main() {
  final mode = Platform.environment['KOVA_DIAG_LOD'] ?? 'full';
  for (final body in [BuiltinBody.suv, BuiltinBody.sedan]) {
    for (final theme in [SceneTheme.clear, SceneTheme.night]) {
      testWidgets('review ${body.name} ${theme.name}', (tester) async {
        await tester.runAsync(loadReviewFonts);
        tester.view.physicalSize = const Size(1200, 720);
        tester.view.devicePixelRatio = 1;
        final gateway = GatewayController()
          ..mode = GatewayMode.live
          ..lastTelemetryAt = DateTime.now()
          ..scene = parked('park');
        final original = BuiltinVehicles.byKind(body);
        final levels = VehicleMeshSet.fromMesh(original);
        final chosen = mode == 'lod1' ? levels.lod1 : original;
        final mesh = VehicleMesh(
          positions: chosen.positions,
          normals: chosen.normals,
          indices: chosen.indices,
          triangleMaterials: chosen.triangleMaterials,
          nominalSize: chosen.nominalSize,
          materials: [
            for (final m in chosen.materials)
              if (mode == 'matte')
                MeshMaterial(
                  name: m.name,
                  role: m.role,
                  baseColor: m.baseColor,
                  metallic: 0,
                  roughness: 1,
                  emissive: m.emissive,
                )
              else
                m,
          ],
        );
        final model = ValueNotifier(
          VehicleModelLoadResult.bundledDefault.withMesh(
            VehicleMeshSet(lod0: mesh, lod1: mesh, lod2: mesh),
          ),
        );
        final key = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: KovaLinkApp.theme(Brightness.dark),
            debugShowCheckedModeBanner: false,
            home: RepaintBoundary(
              key: key,
              child: Scaffold(
                body: RoadViewScreen(
                  controller: gateway,
                  vehicleModel: model,
                  theme: theme,
                  renderQuality: RenderQuality.saver,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        // Dragging changes the actual application's orbit; same angles before/after.
        var previous = 0.0;
        for (final view in [
          ('quarter', 0.0),
          ('front', 2.30 - math.pi),
          ('side', 2.30 - math.pi / 2),
          ('rear', 2.30),
        ]) {
          if (view.$2 != previous) {
            await tester.drag(
              find.byKey(const ValueKey('park-orbit-gesture')),
              Offset(-(view.$2 - previous) * 1200 / (2 * math.pi), 0),
            );
            await tester.pump();
          }
          previous = view.$2;
          await saveBoundary(
            tester,
            key,
            '${body.name}-${theme.name}-${view.$1}',
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        gateway.dispose();
        model.dispose();
        tester.view.reset();
        expect(Directory(shotDirectory).existsSync(), isTrue);
      });
    }
  }
}
