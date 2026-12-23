import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show SceneLayers;
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_presentation_catalog.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'telemetry_freshness_test.dart' as live;

RoadScene scene(
  List<TrackedObject> raw, {
  List<TrackedObject>? display,
  Map<TrackedObject, double> headings = const {},
  int nanos = 1000000000,
}) => RoadScene(
  monotonicTimeNanos: nanos,
  speedMps: 20,
  setSpeedMps: 20,
  steeringAngleDegrees: 0,
  engaged: false,
  gear: VehicleGear.drive,
  plannedPath: const [],
  leftLane: const [],
  rightLane: const [],
  objects: raw,
  displayObjects: display,
  displayObjectHeadings: headings,
);
Future<List<int>> pixels(FreshRoadPainter painter) async {
  final rec = ui.PictureRecorder();
  painter.paint(Canvas(rec), const Size(800, 600));
  final picture = rec.endRecording();
  final image = await picture.toImage(800, 600);
  final result = (await image.toByteData())!.buffer.asUint8List().toList();
  image.dispose();
  picture.dispose();
  return result;
}

Map<String, dynamic> object(
  int id,
  double x, {
  bool approx = false,
  double relative = 0,
}) => {
  'id': id,
  'kind': 'vehicle',
  'lane': 'left',
  'distanceMeters': x,
  'leftMeters': 3.5,
  'relativeSpeedMps': relative,
  'approximate': approx,
};
Map<String, dynamic> frame(int ms, List<Map<String, dynamic>> objects) => {
  ...live.frame(ms, engaged: false),
  'objects': objects,
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'actual gateway display smoothing + heading select fresh; raw remains original; hold timer removes geometry',
    (t) async {
      final pair = await t.runAsync(live.connect);
      final (g, ws) = pair!;
      Future<void> send(int ms, List<Map<String, dynamic>> os) async {
        await t.runAsync(() => live.send(g, ws, frame(ms, os)));
        await t.pump();
      }

      await send(1000, [object(7, 20, relative: -35)]);
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(800, 600),
              disableAnimations: true,
            ),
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
      FreshRoadPainter current() => t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<FreshRoadPainter>()
          .single;
      await send(1050, [object(7, 21, relative: -35)]);
      final s = g.scene,
          raw = s.objects.single,
          display = s.renderedObjects.single;
      expect(current().scene, same(s));
      expect(s.displayObjects, isNotNull);
      expect(raw.distanceMeters, 21);
      expect(raw.id, 7);
      expect(raw.kind, TrackedObjectKind.vehicle);
      expect(raw.motionHeadingRadians, isNull);
      expect(display.distanceMeters, inExclusiveRange(20, 21));
      expect(s.displayObjectHeadings[display]!.abs(), closeTo(math.pi, 1e-9));
      final painted = await t.runAsync(() => pixels(current()));
      final expected = await t.runAsync(
        () => pixels(
          FreshRoadPainter(
            scene: scene(
              [display],
              headings: {display: math.pi},
              nanos: s.monotonicTimeNanos,
            ),
            night: false,
            viewport: current().viewport,
          ),
        ),
      );
      expect(painted, equals(expected));
      expect(s.objects.single, same(raw));
      expect(raw.distanceMeters, 21);
      // Duplicate timestamp and source-change policies belong to Gateway's producer.
      await send(1050, [object(7, 22, relative: -35)]);
      expect(g.scene.renderedObjects.single, same(g.scene.objects.single));
      expect(current().scene, same(g.scene));
      await send(1100, [object(7, 23, approx: true)]);
      expect(g.scene.renderedObjects.single, same(g.scene.objects.single));
      expect(current().scene, same(g.scene));
      await send(1125, [object(7, 24), object(7, 25)]);
      expect(g.scene.renderedObjects.length, 2);
      expect(g.scene.renderedObjects.first, same(g.scene.objects.first));
      expect(g.scene.renderedObjects.last, same(g.scene.objects.last));
      expect(current().scene, same(g.scene));
      // Seed the existing stock rear-cell hold, not a locally fabricated hold.
      await send(1150, [object(-1, -12, approx: true)]);
      await send(1200, [object(-1, -11, approx: true)]);
      await send(1250, []);
      final held = g.scene;
      expect(held.objects, isEmpty);
      expect(held.renderedObjects.single.displayEstimated, isTrue);
      expect(held.renderedObjects.single.displayHoldUntilNanos, 1400000000);
      expect(current().scene, same(held));
      expect(current().syntheticStyles, isEmpty);
      // No telemetry packet: exercise the real gateway wall-clock hold timer.
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 230)),
      );
      await t.pump();
      expect(g.telemetryStale, isFalse);
      expect(g.scene.objects, isEmpty);
      expect(g.scene.renderedObjects, isEmpty);
      expect(current().scene, same(g.scene));
      await t.pumpWidget(const SizedBox());
    },
  );
  test(
    'display list is authoritative; heading keys are display identity; preview keeps raw index even with no styles',
    () async {
      const raw = TrackedObject(
        id: 1,
        distanceMeters: 30,
        leftMeters: -3,
        relativeSpeedMps: 0,
      );
      const shown = TrackedObject(
        id: 1,
        distanceMeters: 18,
        leftMeters: 3,
        relativeSpeedMps: 0,
      );
      final s = scene(
        [raw],
        display: [shown],
        headings: {shown: math.pi / 2, raw: -math.pi / 2},
      );
      Future<List<int>> render(RoadScene s) =>
          pixels(FreshRoadPainter(scene: s, night: false));
      expect(
        await render(s),
        equals(await render(scene([shown], headings: {shown: math.pi / 2}))),
      );
      expect(await render(s), isNot(equals(await render(scene([shown])))));
      expect(
        await render(scene([raw], display: [])),
        equals(await render(scene([]))),
      );
      for (final styles in [
        <int, FreshPresentationStyle>{},
        {0: FreshPresentationStyle.bus},
      ]) {
        expect(
          await pixels(
            FreshRoadPainter.syntheticPreview(
              scene: s,
              night: false,
              styles: styles,
            ),
          ),
          equals(
            await pixels(
              FreshRoadPainter.syntheticPreview(
                scene: scene([raw]),
                night: false,
                styles: styles,
              ),
            ),
          ),
        );
      }
      expect(raw.distanceMeters, 30);
      expect(raw.id, 1);
      expect(raw.motionHeadingRadians, isNull);
    },
  );
  test(
    'held deadline inclusive, expired removed, estimated blink uses producer displayPaint not frame animation',
    () async {
      const held = TrackedObject(
        id: -1,
        distanceMeters: 12,
        leftMeters: 3,
        relativeSpeedMps: 0,
        approximate: true,
        displayEstimated: true,
        displayHoldUntilNanos: 1200000000,
      );
      Future<List<int>> render(int nanos, List<TrackedObject> os) => pixels(
        FreshRoadPainter(
          scene: scene([], display: os, nanos: nanos),
          night: false,
        ),
      );
      expect(
        await render(1200000000, [held]),
        isNot(equals(await render(1200000000, []))),
      );
      expect(
        await render(1200000001, [held]),
        equals(await render(1200000001, [])),
      );
      const estimated = TrackedObject(
        distanceMeters: 12,
        leftMeters: 3,
        relativeSpeedMps: 0,
        approximate: true,
        displayEstimated: true,
      );
      expect(
        estimated.displayPaint(0xffb9bec5, 1000000000),
        isNot(estimated.displayPaint(0xffb9bec5, 1250000000)),
      );
      expect(
        await render(1000000000, [estimated]),
        isNot(equals(await render(1250000000, [estimated]))),
      );
    },
  );
}
