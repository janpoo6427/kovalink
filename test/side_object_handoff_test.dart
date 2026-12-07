import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/object_continuity.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_markers.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'object_orientation_test.dart' show frame;
import 'telemetry_freshness_test.dart' as live;

TrackedObject sideCar(int source, double x, {bool left = true, int? radarId}) =>
    TrackedObject(
      id: source == 0
          ? (left ? -1 : -2)
          : source == 1
          ? (left ? -3 : -4)
          : radarId ?? 9,
      distanceMeters: x,
      leftMeters: left ? 3.5 : -3.5,
      relativeSpeedMps: source == 2 ? 5 : 0,
      approximate: source < 2,
      blindSpot: source == 1,
      lane: left ? TrackedObjectLane.left : TrackedObjectLane.right,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'estimated body blinks at 2Hz without hiding or changing observed cars',
    () {
      final raw = sideCar(1, -5.6);
      final estimated = raw.atDisplayPosition(-6, 3.5, estimated: true);
      const white = 0xFFF2F3F5;
      for (final ms in [0, 100, 249, 500, 600]) {
        final color = estimated.displayPaint(white, ms * 1000000);
        expect(color, isNot(white));
        expect(color >> 24, 255);
        expect(color & 255, greaterThan(0));
        expect(raw.displayPaint(white, ms * 1000000), white);
      }
      for (final ms in [250, 300, 499, 750]) {
        expect(estimated.displayPaint(white, ms * 1000000), white);
      }
    },
  );

  for (final left in [true, false]) {
    test(
      '${left ? "left" : "right"}: rear gap blind radar stays continuous with raw data intact',
      () {
        final c = ObjectContinuity();
        var ms = 1000;
        double? last;
        var lastWasZone = false;
        Object? body;
        for (final input in <List<TrackedObject>>[
          [sideCar(0, -12, left: left)],
          [sideCar(0, -11, left: left)],
          [],
          [sideCar(1, -5.6, left: left)],
          for (var i = 0; i < 8; i++) [sideCar(1, -5.6, left: left)],
          [],
          [sideCar(2, 0, left: left)],
          for (var i = 1; i <= 12; i++) [sideCar(2, i * .25, left: left)],
        ]) {
          final raw = frame(input, ms: ms);
          final s = c.apply(raw);
          expect(identical(s.objects, raw.objects), true);
          expect(s.leadObject, raw.leadObject);
          expect(s.renderedObjects.length, 1);
          final shown = s.renderedObjects.single;
          // A zone has no physical position: compare only consecutive cars.
          if (last != null && !lastWasZone && !shown.displayAsSideZone) {
            expect(
              (shown.distanceMeters - last).abs(),
              lessThanOrEqualTo(1.000001),
            );
          }
          last = shown.distanceMeters;
          lastWasZone = shown.displayAsSideZone;
          final currentBody = GpuVehicleLibrary.bodyFor(shown);
          body ??= currentBody;
          expect(currentBody, body);
          if (input.isEmpty) expect(shown.displayEstimated, true);
          if (input.isNotEmpty) expect(shown.id, input.single.id);
          // CPU paints measured cars; unknown BSM is a visible side region.
          var drawn = 0;
          final rec = PictureRecorder();
          RoadWorldPainter(
            scene: s,
            viewpoint: SceneViewpoint.topDown,
            layers: const SceneLayers(scenery: false),
            onVehicleDrawn: (o, pose, stats) {
              if (o != null) drawn++;
            },
          ).paint(Canvas(rec), const Size(412, 915));
          rec.endRecording().dispose();
          expect(drawn, shown.displayAsSideZone ? 0 : 1);
          if (shown.displayAsSideZone) {
            final director = SceneDirector().update(
              s,
              const Size(412, 915),
              viewpoint: SceneViewpoint.topDown,
            );
            final zones = SceneMarkers.displayBlindSpots(
              s,
              director.blindSpots,
            );
            expect(zones.where((m) => m.left == left), hasLength(1));
            expect(zones.single.object, isNull);
          }
          ms += 50;
        }
      },
    );
  }

  test('linked radar moving sides does not leave its old ghost', () {
    for (final y in [0.0, -3.5]) {
      final c = ObjectContinuity();
      c.apply(frame([sideCar(1, -5.6)]));
      c.apply(frame([sideCar(1, -5.6)], ms: 1050));
      c.apply(frame([sideCar(2, 0)], ms: 1100));
      final moved = TrackedObject(
        id: 9,
        distanceMeters: 1,
        leftMeters: y,
        relativeSpeedMps: 5,
        lane: y == 0 ? TrackedObjectLane.ego : TrackedObjectLane.right,
      );
      final scene = c.apply(frame([moved], ms: 1150));
      expect(scene.renderedObjects.length, 1);
      expect(scene.renderedObjects.single.leftMeters, y);
    }
  });

  test('fast radar converges before crossing original 10m handoff zone', () {
    final c = ObjectContinuity();
    c.apply(frame([sideCar(1, -5.6)]));
    c.apply(frame([sideCar(1, -5.6)], ms: 1050));
    double? last;
    for (var i = 0; i < 25; i++) {
      final o = TrackedObject(
        id: 9,
        distanceMeters: i.toDouble(),
        leftMeters: 3.5,
        relativeSpeedMps: 20,
        lane: TrackedObjectLane.left,
      );
      final shown = c
          .apply(frame([o], ms: 1100 + i * 50))
          .renderedObjects
          .single;
      if (last != null) {
        expect(
          (shown.distanceMeters - last).abs(),
          lessThanOrEqualTo(1.600001),
        );
      }
      if (i >= 10) expect(shown.distanceMeters, closeTo(i.toDouble(), .001));
      last = shown.distanceMeters;
    }
  });

  test(
    'socket silence expires held display before telemetry stale timeout',
    () async {
      final (controller, ws) = await live.connect();
      Map<String, Object> payload(int ms, double? x) => {
        'monotonicTimeNanos': ms * 1000000,
        'speedMps': 20,
        'gear': 'drive',
        'objects': [
          if (x != null)
            {
              'id': -1,
              'kind': 'vehicle',
              'distanceMeters': x,
              'leftMeters': 3.5,
              'lane': 'left',
              'approximate': true,
              'relativeSpeedMps': 0,
            },
        ],
      };
      await live.send(controller, ws, payload(1000, -12));
      await live.send(controller, ws, payload(1050, -11));
      await live.send(controller, ws, payload(1100, null));
      expect(controller.scene.renderedObjects.single.displayEstimated, true);
      await Future<void>.delayed(const Duration(milliseconds: 240));
      expect(controller.telemetryStale, false);
      expect(controller.scene.objects, isEmpty);
      expect(controller.scene.renderedObjects, isEmpty);
    },
  );

  test(
    'hold expires after 200ms from actual observation, not refresh on empty',
    () {
      final c = ObjectContinuity();
      c.apply(frame([sideCar(0, -12)]));
      c.apply(frame([sideCar(0, -11)], ms: 1050));
      for (final ms in [1100, 1150, 1200, 1250]) {
        final s = c.apply(frame([], ms: ms));
        expect(s.objects, isEmpty);
        expect(s.renderedObjects.single.displayEstimated, true);
      }
      expect(c.apply(frame([], ms: 1251)).renderedObjects, isEmpty);
      final o = sideCar(1, -5.6);
      expect(
        identical(c.apply(frame([o], ms: 1300)).renderedObjects.single, o),
        true,
      );
    },
  );

  test('retreating rear, ordinary radar and unconfirmed slots never held', () {
    for (final source in [0, 1, 2]) {
      final c = ObjectContinuity();
      c.apply(frame([sideCar(source, -11)]));
      if (source != 1) c.apply(frame([sideCar(source, -12)], ms: 1050));
      expect(c.apply(frame([], ms: 1100)).renderedObjects, isEmpty);
    }
  });

  test('ambiguous same-side cars and duplicate ID clear rather than merge', () {
    for (final duplicate in [false, true]) {
      final c = ObjectContinuity();
      c.apply(frame([sideCar(0, -12)]));
      c.apply(frame([sideCar(0, -11)], ms: 1050));
      final a = sideCar(1, -5.6);
      final raw = frame([a, duplicate ? a : sideCar(2, 0)], ms: 1100);
      final s = c.apply(raw);
      expect(s.renderedObjects.length, 2);
      expect(s.renderedObjects.every((o) => !o.displayEstimated), true);
      expect(c.apply(frame([], ms: 1150)).renderedObjects, isEmpty);
    }
  });

  test('reset reverse clock stale unknown objects never retain ghosts', () {
    for (final mode in [
      'reset',
      'reverse',
      'clock',
      'gap',
      'stale',
      'unknown',
    ]) {
      final c = ObjectContinuity();
      c.apply(frame([sideCar(0, -12)]));
      c.apply(frame([sideCar(0, -11)], ms: 1050));
      if (mode == 'reset') c.reset();
      final raw = mode == 'stale'
          ? RoadScene.unavailable
          : mode == 'unknown'
          ? RoadScene.fromJson({
              'monotonicTimeNanos': 1100000000,
              'speedMps': 20,
              'gear': 'drive',
            })
          : frame(
              [],
              ms: mode == 'clock'
                  ? 1000
                  : mode == 'gap'
                  ? 1400
                  : 1100,
              gear: mode == 'reverse' ? VehicleGear.reverse : VehicleGear.drive,
            );
      expect(c.apply(raw).renderedObjects, isEmpty, reason: mode);
    }
  });

  test(
    'direct rear to radar and far source jumps do not guess association',
    () {
      for (final target in [sideCar(2, 0), sideCar(1, 5)]) {
        final c = ObjectContinuity();
        c.apply(frame([sideCar(0, -12)]));
        c.apply(frame([sideCar(0, -11)], ms: 1050));
        expect(
          identical(
            c.apply(frame([target], ms: 1100)).renderedObjects.single,
            target,
          ),
          true,
        );
      }
    },
  );

  test(
    'left and right holds append after observed lead without changing lead selection',
    () {
      final c = ObjectContinuity();
      c.apply(frame([sideCar(0, -12), sideCar(0, -12, left: false)]));
      c.apply(frame([sideCar(0, -11), sideCar(0, -11, left: false)], ms: 1050));
      const lead = TrackedObject(
        id: 77,
        distanceMeters: 20,
        leftMeters: 0,
        relativeSpeedMps: 0,
        isLead: true,
        lane: TrackedObjectLane.ego,
      );
      final s = c.apply(frame([lead], ms: 1100));
      expect(s.renderedObjects.length, 3);
      expect(identical(s.renderedLeadObject, lead), true);
      expect(s.objects, [lead]);
    },
  );
}
