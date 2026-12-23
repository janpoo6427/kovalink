import 'dart:io';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/vehicle_model_manifest.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'fresh_live_seam_test.dart' as seam;
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../tool/screenshots/shot_support.dart';
import 'lane_guidance_strip_test.dart' as nav;
import 'telemetry_freshness_test.dart' as live;

void main() {
  const selected = ValueKey('fresh-road-development-surface');
  for (final size in [
    const Size(320, 640),
    const Size(412, 915),
    const Size(915, 412),
    const Size(640, 336),
    const Size(800, 1200),
  ]) {
    for (final scale in [1.0, 2.0]) {
      for (final night in [false, true]) {
        testWidgets('explicit legacy mapper home $size scale=$scale night=$night', (
          t,
        ) async {
          await loadReviewFonts();
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final pair = await t.runAsync(live.connect);
          final (g, ws) = pair!;
          await t.runAsync(
            () => live.send(g, ws, {
              ...nav.frames['picture'] as Map<String, dynamic>,
              'gear': 'drive',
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
              'roadEdges': [
                for (final y in [-7.2, 7.2])
                  [
                    for (var x = 0; x <= 140; x += 4) {'x': x, 'y': y},
                  ],
              ],
              'objects': [
                {
                  'id': 7,
                  'kind': 'vehicle',
                  'distanceMeters': 18,
                  'leftMeters': 0,
                  'relativeSpeedMps': 0,
                  'isLead': true,
                },
                {
                  'id': 8,
                  'kind': 'vehicle',
                  'distanceMeters': -11,
                  'leftMeters': 3.5,
                  'relativeSpeedMps': 2,
                },
                {
                  'id': 9,
                  'kind': 'vehicle',
                  'distanceMeters': -6,
                  'leftMeters': -3.5,
                  'relativeSpeedMps': -2,
                },
              ],
            }),
          );
          final model = ValueNotifier(VehicleModelLoadResult.bundledDefault);
          final settings = SettingsController(
            store: MemorySettingsStore(),
            initial: AppSettings(
              sceneTheme: night ? SceneTheme.night : SceneTheme.clear,
            ),
          );
          addTearDown(model.dispose);
          addTearDown(settings.dispose);
          final key = GlobalKey();
          await t.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  padding: const EdgeInsets.only(top: 24, bottom: 24),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: RepaintBoundary(
                key: key,
                child: KovaLinkHome(
                  enableLegacyRoadForTesting: true,
                  controller: g,
                  settings: settings,
                  vehicleModel: model,
                ),
              ),
            ),
          );
          await t.pump();
          expect(find.byKey(selected), findsOneWidget);
          final painter = t
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((w) => w.painter)
              .whereType<FreshRoadPainter>()
              .single;
          expect(painter.night, night);
          expect(painter.scene, same(g.scene));
          expect(painter.scene.laneLines, hasLength(4));
          // Gateway resamples observed 0..140m geometry at its existing 2m grid.
          expect(painter.scene.plannedPath, hasLength(71));
          expect(painter.scene.plannedPath.first.forwardMeters, 0);
          expect(painter.scene.plannedPath.last.forwardMeters, 140);
          expect(painter.layers, const AppSettings().layers);
          final hud = t.widget<DriveHud>(find.byType(DriveHud));
          final speedRect = t.getRect(
            find.byKey(const ValueKey('speed-number')),
          );
          final gearRect = t.getRect(find.byKey(const ValueKey('gear-plate')));
          final unitRect = t.getRect(
            find
                .descendant(
                  of: find.byType(DriveHud),
                  matching: find.text('km/h'),
                )
                .first,
          );
          final signalRect = t.getRect(find.byType(SignalPill));
          for (final rect in [speedRect, gearRect, unitRect]) {
            expect(rect.overlaps(signalRect), isFalse);
          }
          final roadSize = t.getSize(find.byType(RoadViewScreen));
          expect(
            hud.projectedEgo,
            FreshLiveAdapter.egoBounds(roadSize, viewport: painter.viewport),
          );
          final ego = hud.projectedEgo!;
          expect(ego.left, greaterThanOrEqualTo(0));
          expect(ego.right, lessThanOrEqualTo(roadSize.width));
          expect(ego.bottom, lessThanOrEqualTo(roadSize.height));
          final tbt = find.byKey(const ValueKey('tbt-card'));
          if (tbt.evaluate().isNotEmpty) {
            for (final rect in [speedRect, gearRect, unitRect]) {
              expect(t.getRect(tbt).overlaps(rect), isFalse);
            }
            final origin = t.getTopLeft(find.byType(RoadViewScreen));
            expect(
              t.getRect(tbt).shift(-origin).overlaps(ego.inflate(4)),
              isFalse,
              reason: "nav=${t.getRect(tbt).shift(-origin)} ego=$ego",
            );
          }
          expect(t.takeException(), isNull);
          if (Platform.environment['FRESH_PRODUCTION_SHOTS'] == '1') {
            await saveBoundary(
              t,
              key,
              'home-${size.width.toInt()}x${size.height.toInt()}-s$scale-${night ? 'night' : 'day'}',
            );
          }
          g.mode = GatewayMode.demo;
          g.notifyListeners();
          await t.pump();
          expect(find.byKey(selected), findsOneWidget);
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  }
  testWidgets(
    'themes layers and every model/view/old flag retain Fresh without oldroad',
    (t) async {
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = seam.sample();
      final model = ValueNotifier(VehicleModelLoadResult.bundledDefault);
      addTearDown(g.dispose);
      addTearDown(model.dispose);
      Future<void> show({
        SceneTheme theme = SceneTheme.clear,
        SceneLayers layers = const SceneLayers(),
        bool overlay = false,
        bool enabled = true,
        SceneViewpoint view = SceneViewpoint.chase,
      }) async {
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: RoadViewScreen(
                enableLegacyRoadForTesting: true,
                controller: g,
                vehicleModel: model,
                theme: theme,
                layers: layers,
                nativeVehicleOverlay: overlay,
                enableFreshRoadDevelopment: enabled,
                viewpoint: view,
              ),
            ),
          ),
        );
        await t.pump();
      }

      void expectFresh() {
        expect(find.byKey(selected), findsOneWidget);
        final painters = t
            .widgetList<CustomPaint>(
              find.byType(CustomPaint, skipOffstage: false),
            )
            .map((p) => p.painter);
        expect(painters.whereType<RoadWorldPainter>(), isEmpty);
        final fresh = painters.whereType<FreshRoadPainter>().single;
        expect(fresh.scene, same(g.scene));
      }

      for (final theme in SceneTheme.values) {
        await show(theme: theme);
        expect(find.byKey(selected), findsOneWidget);
        final painter = t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((p) => p.painter)
            .whereType<FreshRoadPainter>()
            .single;
        expect(painter.night, theme == SceneTheme.night);
      }
      await show(
        layers: const SceneLayers(lanes: false, path: false, objects: false),
      );
      final paint = t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<FreshRoadPainter>()
          .single;
      expect(
        paint.layers,
        const SceneLayers(lanes: false, path: false, objects: false),
      );
      await show(overlay: true);
      expectFresh();
      await show(view: SceneViewpoint.driver);
      expectFresh();
      final base = VehicleModelLoadResult.bundledDefault;
      final custom = VehicleModelLoadResult(
        glbAssetPath: 'custom.glb',
        manifest: VehicleModelManifest(
          schemaVersion: 1,
          id: 'custom-preserved',
          displayName: 'Custom',
          asset: 'custom.glb',
          coordinateSystem: base.manifest.coordinateSystem,
          dimensions: base.manifest.dimensions,
          nodes: base.manifest.nodes,
          cameras: base.manifest.cameras,
          appearance: base.manifest.appearance,
        ),
      );
      // Load actual catalog manifests, plus imported/loading/fallback states.
      // Model mesh rendering is covered independently; this is routing only.
      final models = <VehicleModelLoadResult>[base];
      for (final entry in VehicleModelLibrary.builtInPacks.entries) {
        final loaded = await VehicleModelRepository.loadBundled(
          directory: entry.value,
        );
        expect(loaded.manifest.id, entry.key);
        models.add(loaded);
      }
      models.addAll([
        custom,
        VehicleModelLoadResult(
          manifest: custom.manifest,
          glbAssetPath: null,
          warnings: const ['model unavailable'],
        ),
      ]);
      for (final enabled in [false, true]) {
        for (final view in SceneViewpoint.values) {
          for (final overlay in [false, true]) {
            await show(enabled: enabled, view: view, overlay: overlay);
            for (final selectedModel in models) {
              model.value = selectedModel;
              await t.pump();
              expectFresh();
            }
            model.value = base;
            await t.pump();
            expectFresh();
          }
        }
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  test(
    'rear adjacent observed path remains continuous, naturally crossing frame edges',
    () {
      for (final size in [const Size(412, 915), const Size(800, 600)]) {
        final p = FreshProjection(size);
        Offset? previous;
        for (var i = 0; i <= 240; i++) {
          final x = -12 + i * .1;
          final point = p.project(
            ScenePoint(forwardMeters: x, leftMeters: 3.5, upMeters: 0),
          )!;
          expect(point.dx.isFinite && point.dy.isFinite, isTrue);
          // Close chase framing must not teleport an offscreen rear track to
          // an edge or shrink the entire road to force it inside the viewport.
          if (previous != null) {
            expect((point - previous).distance, lessThan(30));
            expect(point.dy, lessThan(previous.dy));
          }
          previous = point;
        }
      }
    },
  );
}
