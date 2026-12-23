import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_markers.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show SceneLayers;
import 'package:kovalink/src/models/road_scene.dart';
import 'fresh_display_contract_test.dart' as fixture;
import 'package:kovalink/src/services/gateway_controller.dart';

// Only transport is replaced: parsing, continuity and expiry use the real
// controller in the widget test zone, so rasterization cannot advance timers.
class _TelemetrySocket extends Stream<dynamic> implements WebSocket {
  final _frames = StreamController<dynamic>(sync: true);

  void emit(Object frame) => _frames.add(jsonEncode(frame));

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _frames.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Future<void> close([int? code, String? reason]) => _frames.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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
        // Blind spots moved to FreshRoadPainter (ID.4 BEV red lane/car).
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
      // ID.4 BEV red lane: raw marks light their side; a display hold alone
      // never does, and neither does stale telemetry.
      expect(
        FreshRoadPainter(
          scene: s,
          night: true,
          blindSpots: frame.blindSpots,
        ).blindLaneStrength,
        {true: 1.0},
      );
      expect(
        FreshRoadPainter(scene: held, night: true).blindLaneStrength,
        isEmpty,
      );
      expect(
        FreshRoadPainter(
          scene: RoadScene.unavailable,
          night: true,
          blindSpots: frame.blindSpots,
        ).blindLaneStrength,
        isEmpty,
      );
    },
  );
  testWidgets(
    'gateway controller with in-memory transport: lead and BSM select fresh; raw clear fades independently of hold; silence expires surface',
    (t) async {
      final socket = _TelemetrySocket();
      final g = GatewayController(webSocketConnector: (_) async => socket);
      addTearDown(g.dispose);
      expect(await g.connect('ws://127.0.0.1:8082/v1/telemetry'), isNull);
      Future<void> send(int ms, List<Map<String, dynamic>> objects) async {
        socket.emit(fixture.frame(ms, objects));
        expect(g.scene.monotonicTimeNanos, ms * 1000000);
        expect(g.errorMessage, isNull);
        expect(g.telemetryStale, isFalse);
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
      expect(g.scene.objects, isEmpty);
      expect(g.scene.renderedObjects, hasLength(1));
      expect(g.scene.renderedObjects.single.displayHoldUntilNanos, 1250000000);
      // Last observation 1050ms + 200ms hold - current frame 1100ms:
      // the production receive-side timer must expire at exactly 150ms.
      await t.pump(const Duration(milliseconds: 149));
      expect(g.scene.renderedObjects, hasLength(1));
      expect(g.scene.renderedObjects.single.displayEstimated, isTrue);
      expect(g.telemetryStale, isFalse);
      expect(current().warningScene.renderedObjects, isEmpty);
      expect(current().warningScene.renderedLeadObject, isNull);
      await t.pump(const Duration(milliseconds: 1));
      expect(g.scene.monotonicTimeNanos, 1100000000);
      expect(g.scene.objects, isEmpty);
      expect(g.scene.renderedObjects, isEmpty);
      expect(g.telemetryStale, isFalse);
      expect(current().scene, same(g.scene));
      for (final ms in [1300, 1500, 1700, 1900, 2100, 2300]) {
        await send(ms, []);
      }
      expect(current().frame.blindSpots, isEmpty);
      expect(strength, lessThan(1));
      // Unflagged measured positional warning is selected by the same raw selector.
      await send(2350, [fixture.object(9, -2)]);
      expect(current().frame.blindSpots, isNotEmpty);
      expect(current().scene.objects.single.blindSpot, isFalse);
      await t.pump(const Duration(milliseconds: 1100));
      expect(g.telemetryStale, isTrue);
      expect(
        find.byKey(const ValueKey('fresh-road-development-surface')),
        findsNothing,
      );
      await t.pumpWidget(const SizedBox());
    },
  );
}
