import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh_loader.dart';
import '../gpu/headless_gpu.dart';
import 'shot_support.dart';
import 'park_orbit_capture_test.dart' show parked;

void main() {
  testWidgets(
    'both selectable bundled GLBs render in native Filament app surface',
    (tester) async {
      await tester.runAsync(loadReviewFonts);
      tester.view.physicalSize = const Size(1200, 720);
      tester.view.devicePixelRatio = 1;
      final gpu = (await tester.runAsync(() => HeadlessGpu.create(1200, 720)))!;
      final renderer = GpuRoadRenderer(gpu.viewer);
      final library = VehicleModelLibrary(
        storageRoot: () async => Directory.systemTemp,
      );
      final entries = (await tester.runAsync(library.list))!;
      expect(
        entries.map((e) => e.id),
        containsAll(['kovalink-basic', 'kovalink-sedan', 'khronos-toy-car']),
      );
      for (final id in ['kovalink-basic', 'kovalink-sedan']) {
        final loaded = (await tester.runAsync(() => library.load(id)))!;
        expect(loaded.manifest.id, id);
        final mesh = (await tester.runAsync(
          () => VehicleMeshLoader.load(loaded.glbAssetPath, loaded.manifest),
        ))!;
        expect(mesh.mesh, isNotNull, reason: mesh.warnings.join('\n'));
        final model = ValueNotifier(loaded.withMesh(mesh.mesh, mesh.warnings));
        final glb = File(loaded.glbAssetPath!).readAsBytesSync();
        for (final theme in [SceneTheme.clear, SceneTheme.night]) {
          final gateway = GatewayController()
            ..mode = GatewayMode.live
            ..lastTelemetryAt = DateTime.now()
            ..scene = parked('park');
          final key = GlobalKey();
          ui.Image? image;
          final director = SceneDirector();
          final frame = director.update(
            gateway.scene,
            const Size(1200, 720),
            vehicle: loaded.profile,
          );
          var previous = 0.0;
          for (final view in [
            ('quarter', 0.0),
            ('front', 2.30 - math.pi),
            ('side', 2.30 - math.pi / 2),
            ('rear', 2.30),
          ]) {
            final showroom = SceneDirector.showroomFrame(
              frame,
              const Size(1200, 720),
              loaded.profile,
              1,
              orbitRadians: view.$2,
            );
            image = (await tester.runAsync(() async {
              final stats = await renderer.update(
                GpuFrameInput(
                  scene: gateway.scene,
                  director: showroom,
                  width: 1200,
                  height: 720,
                  theme: theme,
                  vehicle: loaded.profile,
                  egoPackGlb: id == 'kovalink-basic' ? null : glb,
                  egoPackKey: id,
                  egoBodyNode: loaded.manifest.nodes.body,
                ),
              );
              final pixels = await gpu.capture(warmup: 3);
              final done = Completer<ui.Image>();
              ui.decodeImageFromPixels(
                pixels,
                1200,
                720,
                ui.PixelFormat.rgba8888,
                done.complete,
              );
              // ignore: avoid_print
              print(
                'NATIVE_PACK $id ${view.$1} ${theme.name} world=${stats.worldTriangles} vehicles=${stats.vehicles}',
              );
              return done.future;
            }))!;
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
                      director: director,
                      renderQuality: RenderQuality.high,
                      gpuSurfaceBuilder: (context, request) =>
                          RawImage(image: image, fit: BoxFit.fill),
                    ),
                  ),
                ),
              ),
            );
            if (view.$2 != previous) {
              await tester.drag(
                find.byKey(const ValueKey('park-orbit-gesture')),
                Offset(-(view.$2 - previous) * 1200 / (2 * math.pi), 0),
              );
            }
            previous = view.$2;
            await tester.pump();
            await saveBoundary(tester, key, 'gpu-$id-${theme.name}-${view.$1}');
          }
          await tester.pumpWidget(const SizedBox());
          gateway.dispose();
        }
        model.dispose();
      }
      await tester.runAsync(renderer.dispose);
      tester.view.reset();
    },
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
