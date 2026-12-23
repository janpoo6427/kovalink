import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show SceneLayers;
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/road_lane_color.dart';
import 'telemetry_freshness_test.dart' as live;
import 'cluster_lane_change_test.dart' as cluster;
import 'lane_guidance_strip_test.dart' as nav;
import 'fresh_display_contract_test.dart' as image;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const surface = ValueKey('fresh-road-development-surface');
  for (final size in [const Size(800, 600), const Size(800, 1200)]) {
    testWidgets('gateway nav cluster lead BSM display clear and expiry $size', (
      t,
    ) async {
      await t.binding.setSurfaceSize(size);
      addTearDown(() => t.binding.setSurfaceSize(null));
      final pair = await t.runAsync(live.connect);
      final (g, ws) = pair!;
      Map<String, dynamic> payload(
        int ms, {
        bool tbt = true,
        bool lanes = true,
        bool status = true,
        bool end = false,
      }) => {
        ...nav.frames['picture'] as Map<String, dynamic>,
        ...cluster.frame(
          ms: ms,
          cluster: status
              ? {...cluster.state(left: true), 'rightAvailable': true}
              : null,
        ),
        'gear': 'drive',
        'navigation': end ? null : {'source': 'carrotV2'},
        'tbt': tbt && !end
            ? {'maneuver': 'turnRight', 'distanceMeters': 400}
            : null,
        'laneGuidance': lanes && !end
            ? (nav.frames['picture'] as Map<String, dynamic>)['laneGuidance']
            : [],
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
            'distanceMeters': -2,
            'leftMeters': 3.5,
            'relativeSpeedMps': 0,
          },
        ],
      };
      Future<void> send(Map<String, dynamic> p) async {
        await t.runAsync(() => live.send(g, ws, p));
        await t.pump();
      }

      await send(payload(1000));
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: size, disableAnimations: true),
            child: RoadViewScreen(
              enableLegacyRoadForTesting: true,
              controller: g,
              enableFreshRoadDevelopment: true,
              layers: const SceneLayers(scenery: false),
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(surface), findsOneWidget);
      expect(find.byKey(const ValueKey('tbt-card')), findsOneWidget);
      expect(find.byKey(const ValueKey('lane-guidance-strip')), findsOneWidget);
      final fresh = t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.foregroundPainter)
          .whereType<FreshWarningPainter>()
          .single;
      final ego = FreshLiveAdapter.egoBounds(size, viewport: fresh.viewport)!;
      expect(
        t.getRect(find.byKey(const ValueKey('tbt-card'))).overlaps(ego),
        isFalse,
      );
      final hud = t.widget<DriveHud>(find.byType(DriveHud));
      expect(hud.projectedEgo, ego);
      final warning = t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.foregroundPainter)
          .whereType<FreshWarningPainter>()
          .single;
      expect(warning.scene, same(g.scene));
      expect(warning.frame.blindSpots, isNotEmpty);
      expect(warning.warningScene.leadObject, isNotNull);
      expect(
        RoadLaneColor.overrideArgb(
          g.scene,
          g.scene.laneLines.firstWhere((l) => l.index == 1),
        ),
        RoadLaneColor.changingArgb,
      );
      // Geometry policy changes pixels in the actual gateway-produced scene.
      final marked = g.scene;
      final rawLanes = marked.laneLines;
      final markedPixels = await t.runAsync(
        () => image.pixels(FreshRoadPainter(scene: marked, night: false)),
      );
      final offPayload = payload(1025, status: false);
      await send(offPayload);
      final offPixels = await t.runAsync(
        () => image.pixels(FreshRoadPainter(scene: g.scene, night: false)),
      );
      expect(markedPixels, isNot(equals(offPixels)));
      expect(
        rawLanes.firstWhere((l) => l.index == 1).color,
        LaneLineColor.white,
      );
      // Without TBT, existing vehicle badge is shown only if its whole layout fits.
      await send(payload(1050, tbt: false));
      expect(find.byKey(surface), findsOneWidget);
      expect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
        findsOneWidget,
      );
      final guide = t.getRect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
      );
      expect(guide.overlaps(ego.inflate(16)), isFalse);
      expect(guide.bottom, lessThan(ego.top));
      await send(payload(1100, end: true, status: false));
      expect(find.byKey(surface), findsOneWidget);
      expect(find.byKey(const ValueKey('tbt-card')), findsNothing);
      expect(find.byKey(const ValueKey('lane-guidance-strip')), findsNothing);
      expect(g.scene.clusterLaneChange, isNull);
      expect(
        g.scene.laneLines.every(
          (l) => RoadLaneColor.overrideArgb(g.scene, l) == null,
        ),
        isTrue,
      );
      await send(payload(1125));
      final missing = payload(1130, end: true, status: false)
        ..remove('navigation')
        ..remove('tbt')
        ..remove('laneGuidance');
      await send(missing);
      expect(g.scene.navigationReported, isFalse);
      expect(find.byKey(const ValueKey('tbt-card')), findsNothing);
      await t.pump(const Duration(milliseconds: 501));
      await send(payload(1150));
      expect(find.byKey(surface), findsOneWidget);

      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)),
      );
      await t.pump();
      expect(g.telemetryStale, isTrue);
      expect(find.byKey(surface), findsNothing);
      expect(g.scene.clusterLaneChange, isNull);
      expect(g.scene.tbt, isNull);
      await t.pumpWidget(const SizedBox());
    });
  }
  test(
    'fresh indexed lane marks consume same selector; neutral and ambiguous never invent status',
    () async {
      final active = cluster.scene(
        cluster: {...cluster.state(left: true), 'rightAvailable': true},
      );
      final neutral = cluster.scene();
      Future<List<int>> render(RoadScene s) =>
          image.pixels(FreshRoadPainter(scene: s, night: false));
      expect(await render(active), isNot(equals(await render(neutral))));
      expect(
        await render(cluster.scene(cluster: cluster.state())),
        equals(await render(neutral)),
      );
      expect(
        await render(
          cluster.scene(cluster: cluster.state(left: true), indexed: false),
        ),
        equals(await render(cluster.scene(indexed: false))),
      );
      expect(
        active.laneLines.firstWhere((l) => l.index == 1).color,
        LaneLineColor.white,
      );
    },
  );
}
