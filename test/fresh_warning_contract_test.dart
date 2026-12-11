import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_markers.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show SceneLayers;
import 'package:kovalink/src/models/road_scene.dart';
import 'fresh_display_contract_test.dart' as fixture;
import 'telemetry_freshness_test.dart' as live;

Future<List<int>> pixels(void Function(Canvas) draw) async {
  final rec = ui.PictureRecorder();
  draw(Canvas(rec));
  final pic = rec.endRecording();
  final image = await pic.toImage(800, 600);
  final result = (await image.toByteData())!.buffer.asUint8List().toList();
  image.dispose();
  pic.dispose();
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const size = Size(800, 600);
  test(
    'marker camera exactly matches fresh point depth polygon and lateral scale',
    () {
      final camera = FreshMarkerCamera(size), fresh = FreshProjection(size);
      for (final x in [-25.0, -8.0, 0.0, 20.0, 150.0]) {
        for (final y in [-4.0, 0.0, 4.0]) {
          for (final z in [0.0, 1.5, 4.0]) {
            final p = ScenePoint(forwardMeters: x, leftMeters: y, upMeters: z),
                v = V3(x, y, z);
            expect(camera.depthOf(v), closeTo(fresh.depth(p), 1e-9));
            final a = camera.project(v), b = fresh.project(p);
            expect(a == null, b == null);
            if (a != null) {
              expect((a.offset - b!).distance, lessThan(1e-8));
              expect(
                camera.pixelsPerMeter(a.depth),
                closeTo(fresh.focal / a.depth, 1e-8),
              );
            }
          }
        }
      }
      final ps = [
        const ScenePoint(forwardMeters: -25, leftMeters: 1),
        const ScenePoint(forwardMeters: 10, leftMeters: 2),
        const ScenePoint(forwardMeters: 10, leftMeters: -2),
      ];
      final a = camera.projectPolygon(
            ps
                .map((p) => V3(p.forwardMeters, p.leftMeters, p.upMeters))
                .toList(),
          )!,
          b = fresh.polygon(ps);
      expect(a.length, b.length);
      for (final p in a) {
        expect(b.any((q) => (q - p).distance < 1e-7), isTrue);
      }
    },
  );
  test(
    'raw lead text/color and side anchors reuse existing marks; display holds cannot create new warning',
    () async {
      const lead = TrackedObject(
        id: 1,
        distanceMeters: 18,
        leftMeters: 0,
        relativeSpeedMps: 0,
        isLead: true,
      );
      const side = TrackedObject(
        id: 2,
        distanceMeters: -2,
        leftMeters: 3.5,
        relativeSpeedMps: 0,
      );
      const fake = TrackedObject(
        id: 3,
        distanceMeters: 99,
        leftMeters: -3.5,
        relativeSpeedMps: 0,
        isLead: true,
        blindSpot: true,
        approximate: true,
        displayEstimated: true,
      );
      final s = fixture.scene([lead, side], display: [fake]);
      final frame = DirectorFrame(
        camera: FreshMarkerCamera(size),
        leadTone: .7,
        blindSpots: const [
          BlindSpotMark(left: true, strength: 1, object: side),
        ],
      );
      final painter = FreshWarningPainter(scene: s, frame: frame);
      expect(painter.warningScene.objects, same(s.objects));
      expect(painter.warningScene.renderedLeadObject, same(lead));
      final actual = await pixels((c) => painter.paint(c, size));
      final expected = await pixels((c) {
        final raw = fixture.scene([lead, side]);
        SceneMarkers.paintBlindSpots(
          c,
          FreshMarkerCamera(size),
          raw,
          frame.blindSpots,
          egoLength: 4.6,
          egoWidth: 1.85,
          timeSeconds: 1,
        );
        SceneMarkers.paintLeadBubble(
          c,
          FreshMarkerCamera(size),
          raw,
          tone: .7,
          minimal: true,
        );
      });
      expect(actual, equals(expected));
      final held = fixture.scene([], display: [fake]);
      final emptyFrame = DirectorFrame(camera: FreshMarkerCamera(size));
      expect(
        await pixels(
          (c) => FreshWarningPainter(
            scene: held,
            frame: emptyFrame,
          ).paint(c, size),
        ),
        equals(await pixels((c) {})),
      );
      expect(SceneDirector.blindSpotObject(held, left: false), isNull);
    },
  );
  testWidgets(
    'real gateway lead and BSM select fresh; raw clear fades independently of hold; silence expires surface',
    (t) async {
      final pair = await t.runAsync(live.connect);
      final (g, ws) = pair!;
      Future<void> send(int ms, List<Map<String, dynamic>> objects) async {
        await t.runAsync(() => live.send(g, ws, fixture.frame(ms, objects)));
        await t.pump();
      }

      Map<String, dynamic> lead() => {
        ...fixture.object(8, 18),
        'leftMeters': 0,
        'lane': 'ego',
        'isLead': true,
      };
      Map<String, dynamic> side() => {
        ...fixture.object(-3, -5.6, approx: true),
        'blindSpot': true,
      };
      await send(1000, [lead(), side()]);
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: size, disableAnimations: true),
            child: RoadViewScreen(
              controller: g,
              enableFreshRoadDevelopment: true,
              layers: const SceneLayers(scenery: false),
            ),
          ),
        ),
      );
      await t.pump();
      FreshWarningPainter current() => t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.foregroundPainter)
          .whereType<FreshWarningPainter>()
          .single;
      expect(current().scene, same(g.scene));
      expect(current().warningScene.renderedLeadObject!.distanceMeters, 18);
      expect(current().frame.blindSpots.single.left, isTrue);
      expect(
        SceneDirector.blindSpotObject(g.scene, left: true),
        same(g.scene.objects.last),
      );
      final warning = await t.runAsync(
        () => pixels((c) => current().paint(c, size)),
      );
      expect(warning!.any((x) => x != 0), isTrue);
      await send(1050, [lead(), side()]);
      await send(1100, []);
      expect(g.scene.renderedObjects.single.displayEstimated, isTrue);
      expect(current().warningScene.renderedObjects, isEmpty);
      expect(current().warningScene.renderedLeadObject, isNull);
      // Director fade remains permitted; held display never generates a new mark.
      final strength = current().frame.blindSpots.single.strength;
      for (final ms in [1300, 1500, 1700, 1900, 2100, 2300]) {
        await send(ms, []);
      }
      expect(current().frame.blindSpots, isEmpty);
      expect(strength, lessThan(1));
      // Unflagged measured positional warning is selected by the same raw selector.
      await send(2350, [fixture.object(9, -2)]);
      expect(current().frame.blindSpots, isNotEmpty);
      expect(current().scene.objects.single.blindSpot, isFalse);
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)),
      );
      await t.pump();
      expect(g.telemetryStale, isTrue);
      expect(
        find.byKey(const ValueKey('fresh-road-development-surface')),
        findsNothing,
      );
      await t.pumpWidget(const SizedBox());
    },
  );
}
