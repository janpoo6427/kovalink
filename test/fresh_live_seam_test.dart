import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show RoadWorldPainter, SceneLayers;
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

RoadScene sample({
  String gear = 'drive',
  List<TrackedObject> objects = const [],
  List<TrackedObject>? display,
  bool fresh = true,
  bool nav = false,
}) => RoadScene(
  monotonicTimeNanos: 1000000000,
  speedMps: 20,
  setSpeedMps: 25,
  steeringAngleDegrees: 0,
  engaged: true,
  gear: gear == 'drive' ? VehicleGear.drive : VehicleGear.park,
  telemetryFresh: fresh,
  plannedPath: const [],
  leftLane: const [],
  rightLane: const [],
  objects: objects,
  displayObjects: display,
  navigation: nav
      ? const NavigationLink(source: NavigationSource.carrotV2)
      : null,
  tbt: nav
      ? const TbtInstruction(
          maneuver: TbtManeuver.turnLeft,
          distanceMeters: 300,
        )
      : null,
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const surface = ValueKey('fresh-road-development-surface');
  testWidgets(
    'saved legacy flag and every viewpoint retain Fresh with no oldroad',
    (t) async {
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = sample();
      addTearDown(g.dispose);
      Future<void> show({
        bool enabled = true,
        SceneViewpoint view = SceneViewpoint.chase,
        SceneLayers layers = const SceneLayers(scenery: false),
      }) async {
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                disableAnimations: true,
                size: Size(800, 600),
              ),
              child: RoadViewScreen(
                enableLegacyRoadForTesting: true,
                controller: g,
                enableFreshRoadDevelopment: enabled,
                viewpoint: view,
                layers: layers,
              ),
            ),
          ),
        );
        await t.pump();
      }

      void expectFresh() {
        expect(find.byKey(surface), findsOneWidget);
        final painters = t
            .widgetList<CustomPaint>(
              find.byType(CustomPaint, skipOffstage: false),
            )
            .map((p) => p.painter);
        expect(painters.whereType<RoadWorldPainter>(), isEmpty);
        final fresh = painters.whereType<FreshRoadPainter>().single;
        expect(fresh.scene, same(g.scene));
        expect(fresh.syntheticStyles, isEmpty);
      }

      for (final enabled in [false, true]) {
        for (final view in SceneViewpoint.values) {
          await show(enabled: enabled, view: view);
          expectFresh();
        }
      }
      await show();
      expect(find.byKey(surface), findsOneWidget);
      expect(find.byType(DriveHud), findsOneWidget);
      expect(find.byType(SignalPill), findsOneWidget);
      final paint = t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<FreshRoadPainter>()
          .single;
      expect(paint.scene, same(g.scene));
      expect(paint.syntheticStyles, isEmpty);
      await show(view: SceneViewpoint.driver);
      expectFresh();
      await show(layers: const SceneLayers(objects: false));
      expect(find.byKey(surface), findsOneWidget);
      final hidden = t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<FreshRoadPainter>()
          .single;
      expect(hidden.layers.objects, isFalse);
      expect(
        t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((p) => p.foregroundPainter)
            .whereType<FreshWarningPainter>(),
        isEmpty,
      );
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'nav BSM held stale showroom and camera retain original lifecycle',
    (t) async {
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = sample();
      final mode = ValueNotifier(RoadViewMode.scene);
      addTearDown(g.dispose);
      addTearDown(mode.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              disableAnimations: true,
              size: Size(800, 600),
            ),
            child: RoadViewScreen(
              enableLegacyRoadForTesting: true,
              controller: g,
              enableFreshRoadDevelopment: true,
              modeController: mode,
              layers: const SceneLayers(scenery: false),
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(surface), findsOneWidget);
      Future<void> change(RoadScene s) async {
        g.scene = s;
        g.notifyListeners();
        await t.pump();
      }

      await change(sample(nav: true));
      expect(find.byKey(surface), findsOneWidget);
      expect(find.byType(NavCards), findsOneWidget);
      expect(find.byKey(const ValueKey('tbt-card')), findsOneWidget);
      await change(
        sample(
          objects: const [
            TrackedObject(
              distanceMeters: -2,
              leftMeters: 3,
              relativeSpeedMps: 0,
              approximate: true,
              blindSpot: true,
            ),
          ],
        ),
      );
      expect(find.byKey(surface), findsOneWidget);
      await change(sample(display: const []));
      expect(find.byKey(surface), findsOneWidget);
      await change(sample(fresh: false));
      expect(find.byKey(surface), findsNothing);
      await change(sample(gear: 'park'));
      expect(find.byKey(surface), findsNothing);
      await change(sample());
      expect(find.byKey(surface), findsOneWidget);
      mode.value = RoadViewMode.camera;
      await t.pump();
      expect(find.byKey(surface), findsNothing);
      mode.value = RoadViewMode.overlay;
      await t.pump();
      expect(find.byKey(surface), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
  test(
    'selection accepts integrated display lead and positional BSM contracts',
    () {
      expect(
        FreshLiveAdapter.sceneExclusion(sample(display: const [])),
        isNull,
      );
      expect(
        FreshLiveAdapter.sceneExclusion(
          sample(
            objects: const [
              TrackedObject(
                distanceMeters: 20,
                leftMeters: 0,
                relativeSpeedMps: 0,
                isLead: true,
              ),
            ],
          ),
        ),
        isNull,
      );
      expect(
        FreshLiveAdapter.sceneExclusion(
          sample(
            objects: const [
              TrackedObject(
                distanceMeters: -2,
                leftMeters: 3,
                relativeSpeedMps: 0,
              ),
            ],
          ),
        ),
        isNull,
      );
      expect(
        FreshLiveAdapter.sceneExclusion(
          sample(
            objects: const [
              TrackedObject(
                distanceMeters: 20,
                leftMeters: 4,
                relativeSpeedMps: 0,
                displayHoldUntilNanos: 1200000000,
              ),
            ],
          ),
        ),
        isNull,
      );
      expect(
        FreshLiveAdapter.egoBounds(const Size(960, 640))!.isFinite,
        isTrue,
      );
    },
  );
  test(
    'approximate BSM uses side-only occupancy not reported precision; source immutable',
    () async {
      Future<List<int>> pixels(double distance, double width) async {
        final o = TrackedObject(
          distanceMeters: distance,
          leftMeters: 3,
          relativeSpeedMps: 0,
          approximate: true,
          blindSpot: true,
          widthMeters: width,
        );
        final s = sample(objects: [o]);
        final rec = ui.PictureRecorder();
        FreshRoadPainter(
          scene: s,
          night: false,
        ).paint(Canvas(rec), const Size(800, 600));
        final pic = rec.endRecording(), im = await pic.toImage(800, 600);
        final bytes = (await im.toByteData())!.buffer.asUint8List().toList();
        im.dispose();
        pic.dispose();
        expect(o.distanceMeters, distance);
        expect(o.widthMeters, width);
        return bytes;
      }

      expect(await pixels(3, 2), equals(await pixels(30, 12)));
    },
  );
}
