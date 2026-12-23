import 'dart:async';
import 'dart:io';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/fresh_road_frame.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_presentation_catalog.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import '../tool/screenshots/shot_support.dart';
import 'lane_guidance_strip_test.dart' as nav;
import 'telemetry_freshness_test.dart' as live;

void main() {
  for (final size in [
    const Size(960, 640),
    const Size(412, 915),
    const Size(915, 412),
    const Size(320, 640),
    const Size(640, 336),
  ]) {
    for (final night in [false, true]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('approved default parity $size $night $scale', (t) async {
          await loadReviewFonts();
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final pair = await t.runAsync(live.connect);
          final (g, ws) = pair!;
          final model = ValueNotifier(VehicleModelLoadResult.bundledDefault);
          final saved = AppSettings(
            sceneTheme: night ? SceneTheme.night : SceneTheme.clear,
          );
          final settings = SettingsController(
            store: MemorySettingsStore(saved.toJson()),
          );
          await settings.load();
          expect(settings.loaded, isTrue);
          addTearDown(model.dispose);
          addTearDown(settings.dispose);
          final key = GlobalKey();
          Future<void> mount(Widget child) async {
            await t.pumpWidget(
              MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                    disableAnimations: true,
                  ),
                  child: child!,
                ),
                home: RepaintBoundary(key: key, child: child),
              ),
            );
            await t.pump();
          }

          Future<RoadScene> packet(bool navigation) async {
            // Capture the accepted producer frame synchronously at notification,
            // not after runAsync returns: the real socket expiry timer can fire
            // during a cold/parallel raster stall before the test resumes.
            final accepted = Completer<RoadScene>();
            final timestamp = navigation ? 2000000000 : 1000000000;
            void capture() {
              final scene = g.scene;
              if (!accepted.isCompleted &&
                  scene.telemetryFresh &&
                  scene.monotonicTimeNanos == timestamp) {
                accepted.complete(scene);
              }
            }

            g.addListener(capture);
            try {
              await t.runAsync(
                () => live.send(g, ws, {
                  ...nav.frames['picture'] as Map<String, dynamic>,
                  'gear': 'drive',
                  'speedMps': 22.0,
                  'setSpeedMps': 25.0,
                  'monotonicTimeNanos': navigation ? 2000000000 : 1000000000,
                  if (!navigation) 'navigation': null,
                  if (!navigation) 'tbt': null,
                  if (!navigation) 'laneGuidance': [],
                  'plannedPath': [
                    for (var x = 0; x <= 100; x += 2) {'x': x, 'y': 0},
                  ],
                  'laneLines': [
                    for (final y in [-2.0, 2.0])
                      {
                        'points': [
                          for (var x = 0; x <= 100; x += 2) {'x': x, 'y': y},
                        ],
                        'probability': 1,
                        'color': 'white',
                        'style': 'solid',
                      },
                  ],
                  'roadEdges': [],
                  'objects': [
                    {
                      'id': 1,
                      'kind': 'vehicle',
                      'distanceMeters': 14,
                      'leftMeters': -4,
                      'relativeSpeedMps': 0,
                    },
                    {
                      'id': 2,
                      'kind': 'vehicle',
                      'distanceMeters': 14,
                      'leftMeters': 0,
                      'relativeSpeedMps': 0,
                      'isLead': navigation,
                    },
                    {
                      'id': 3,
                      'kind': 'truck',
                      'distanceMeters': 28,
                      'leftMeters': 4.2,
                      'relativeSpeedMps': 0,
                    },
                    {
                      'id': 4,
                      'kind': 'pedestrian',
                      'distanceMeters': 9,
                      'leftMeters': 4.7,
                      'relativeSpeedMps': 0,
                    },
                    if (navigation)
                      {
                        'id': 5,
                        'kind': 'vehicle',
                        'distanceMeters': -6,
                        'leftMeters': -3.5,
                        'relativeSpeedMps': 0,
                      },
                  ],
                }),
              );
              return await accepted.future.timeout(const Duration(seconds: 2));
            } finally {
              g.removeListener(capture);
            }
          }

          final stem =
              '${size.width.toInt()}x${size.height.toInt()}-${night ? 'night' : 'day'}-s$scale';
          for (final navigation in [false, true]) {
            final scene = await packet(navigation);
            expect(scene.telemetryFresh, isTrue);
            expect(scene.gear, VehicleGear.drive);
            if (size == const Size(960, 640) &&
                !night &&
                scale == 1 &&
                !navigation) {
              // Reproduce the cold-mount gap deliberately. Expiry must still
              // clear the live controller, without invalidating this immutable
              // already-accepted frame used for presentation parity.
              await t.runAsync(
                () => Future<void>.delayed(
                  GatewayController.telemetryTimeout +
                      const Duration(milliseconds: 100),
                ),
              );
              expect(g.telemetryStale, isTrue);
              expect(g.scene.telemetryFresh, isFalse);
              expect(scene.telemetryFresh, isTrue);
            }
            // Freeze the producer result, not its packet: screenshots may take
            // longer than the live timeout under concurrent test load.
            final snapshot = GatewayController()
              ..mode = GatewayMode.demo
              ..scene = scene;
            addTearDown(snapshot.dispose);
            await mount(
              Scaffold(
                body: FreshRoadFrame(
                  scene: scene,
                  night: night,
                  syntheticStyles: const {
                    0: FreshPresentationStyle.sedan,
                    1: FreshPresentationStyle.sedan,
                    2: FreshPresentationStyle.truck,
                    3: FreshPresentationStyle.pedestrian,
                    4: FreshPresentationStyle.sedan,
                  },
                ),
              ),
            );
            if (Platform.environment['FRESH_PARITY_SHOTS'] == '1') {
              await saveBoundary(
                t,
                key,
                '$stem-${navigation ? 'nav' : 'quiet'}-reference',
              );
            }
            snapshot.lastTelemetryAt = DateTime.now();
            await mount(
              KovaLinkHome(
                enableLegacyRoadForTesting: true,
                controller: snapshot,
                settings: settings,
                vehicleModel: model,
              ),
            );
            final painter = t
                .widgetList<CustomPaint>(find.byType(CustomPaint))
                .map((w) => w.painter)
                .whereType<FreshRoadPainter>()
                .single;
            expect(painter.scene, same(scene));
            expect(painter.syntheticStyles, isEmpty);
            expect(painter.syntheticEgoStyle, FreshPresentationStyle.sedan);
            final hud = t.widget<DriveHud>(find.byType(DriveHud));
            expect(hud.freshStyle, isTrue);
            final roadSize = t.getSize(find.byType(RoadViewScreen));
            final ego = FreshLiveAdapter.egoBounds(
              roadSize,
              viewport: painter.viewport,
            )!;
            expect((ego.center.dx - roadSize.width / 2).abs(), lessThan(1));
            expect(ego.width, greaterThan(roadSize.width < 500 ? 35 : 32));
            expect(ego.bottom, lessThanOrEqualTo(roadSize.height));
            if (Platform.environment['FRESH_PARITY_SHOTS'] == '1') {
              await saveBoundary(
                t,
                key,
                '$stem-${navigation ? 'nav' : 'quiet'}-actual',
              );
            }
            expect(t.takeException(), isNull);
            await t.pumpWidget(const SizedBox());
          }
        });
      }
    }
  }
}
