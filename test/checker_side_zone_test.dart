import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/object_continuity.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_markers.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_object_filter.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'object_orientation_test.dart' show frame;
import 'side_object_handoff_test.dart' show sideCar;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final left in [true, false]) {
    test(
      '$left: BSM region not mesh; real director raw warnings unchanged',
      () {
        final c = ObjectContinuity();
        final d = SceneDirector();
        for (final ms in [1000, 1050, 1100]) {
          final input = frame([sideCar(1, -5.6, left: left)], ms: ms);
          final s = c.apply(input);
          expect(identical(s.objects, input.objects), true);
          final warning = SceneDirector.blindSpotObject(s, left: left);
          expect(identical(warning, input.objects.single), true);
          for (final v in [SceneViewpoint.chase, SceneViewpoint.topDown]) {
            final f = d.update(s, const Size(412, 915), viewpoint: v);
            expect(f.blindSpots.single.object, warning);
            final marks = SceneMarkers.displayBlindSpots(s, f.blindSpots);
            expect(marks.length, 1);
            expect(marks.single.left, left);
            expect(
              marks.single.object,
              isNull,
              reason: 'no fake-position ring',
            );
            expect(
              SceneObjectFilter.draws(s.renderedObjects.single, v, f.camera),
              false,
            );
            expect(RoadWorldPainter.lightObjects(s), isEmpty);
            var cars = 0;
            final rec = PictureRecorder();
            RoadWorldPainter(
              scene: s,
              director: f,
              viewpoint: v,
              layers: const SceneLayers(scenery: false),
              onVehicleDrawn: (o, p, stats) {
                if (o != null) cars++;
              },
            ).paint(Canvas(rec), const Size(412, 915));
            rec.endRecording().dispose();
            expect(cars, 0);
          }
        }
      },
    );
    test(
      '$left: radar starts measured then follows linked observed displacement',
      () {
        final c = ObjectContinuity();
        c.apply(frame([sideCar(1, -5.6, left: left)]));
        c.apply(frame([sideCar(1, -5.6, left: left)], ms: 1050));
        final first = c.apply(frame([sideCar(2, 1.2, left: left)], ms: 1100));
        expect(first.renderedObjects.single.distanceMeters, 1.2);
        final second = c.apply(frame([sideCar(2, 2.2, left: left)], ms: 1150));
        // Exact EMA was a v1 implementation assumption, not a user contract.
        // Linked observations now retain measured displacement without lag.
        expect(
          second.renderedObjects.single.distanceMeters,
          closeTo(2.2, 1e-9),
        );
        expect(second.objects.single.distanceMeters, 2.2);
        expect(second.renderedObjects.single.displayAsSideZone, false);
        expect(second.renderedObjects.single.displayHoldUntilNanos, isNull);
      },
    );
    test(
      '$left: region hold freeze and hard expiry independent of warning fade',
      () {
        final c = ObjectContinuity();
        final d = SceneDirector();
        c.apply(frame([sideCar(1, -5.6, left: left)]));
        final last = c.apply(frame([sideCar(1, -5.6, left: left)], ms: 1050));
        d.update(last, const Size(412, 915));
        for (final ms in [1100, 1150, 1200, 1250]) {
          final s = c.apply(frame([], ms: ms));
          final f = d.update(s, const Size(412, 915));
          expect(s.renderedObjects.single.distanceMeters, -5.6);
          expect(s.renderedObjects.single.displayHoldUntilNanos, 1250000000);
          expect(SceneMarkers.displayBlindSpots(s, f.blindSpots).length, 1);
        }
        final expired = c.apply(frame([], ms: 1251));
        final f = d.update(expired, const Size(412, 915));
        expect(
          f.blindSpots,
          isNotEmpty,
          reason: 'original warning fade is not rewritten',
        );
        expect(SceneMarkers.displayBlindSpots(expired, f.blindSpots), isEmpty);
        expect(expired.renderedObjects, isEmpty);
      },
    );
    test('$left: two measured cars retained; BSM plus radar not merged', () {
      for (final twoRadar in [false, true]) {
        final raw = frame([
          sideCar(twoRadar ? 2 : 1, -5.6, left: left, radarId: 9),
          sideCar(2, 1, left: left, radarId: 10),
        ]);
        final s = ObjectContinuity().apply(raw);
        expect(s.objects, raw.objects);
        expect(s.renderedObjects.length, 2);
        final f = SceneDirector().update(
          s,
          const Size(412, 915),
          viewpoint: SceneViewpoint.topDown,
        );
        final cars = s.renderedObjects
            .where(
              (o) =>
                  SceneObjectFilter.draws(o, SceneViewpoint.topDown, f.camera),
            )
            .toList();
        expect(cars.length, twoRadar ? 2 : 1);
        expect(cars.map((o) => o.id), twoRadar ? [9, 10] : [10]);
        if (!twoRadar) {
          expect(
            SceneMarkers.displayBlindSpots(
              s,
              f.blindSpots,
            ).where((m) => m.left == left),
            hasLength(1),
          );
        }
      }
    });
  }
  test(
    'a frozen radar gap keeps last smoothed coordinate and original deadline',
    () {
      final c = ObjectContinuity();
      c.apply(frame([sideCar(1, -5.6)]));
      c.apply(frame([sideCar(1, -5.6)], ms: 1050));
      c.apply(frame([sideCar(2, 1.2)], ms: 1100));
      final observed = c
          .apply(frame([sideCar(2, 2.2)], ms: 1150))
          .renderedObjects
          .single;
      for (final ms in [1200, 1250, 1300, 1350]) {
        final held = c.apply(frame([], ms: ms)).renderedObjects.single;
        expect(held.distanceMeters, observed.distanceMeters);
        expect(held.leftMeters, observed.leftMeters);
        expect(held.displayHoldUntilNanos, 1350000000);
      }
      expect(c.apply(frame([], ms: 1351)).renderedObjects, isEmpty);
    },
  );
  test('rear-cell observation remains a car; lead is not hidden', () {
    expect(sideCar(0, -12).displayAsSideZone, false);
    const lead = TrackedObject(
      id: 77,
      distanceMeters: 4,
      leftMeters: 0,
      relativeSpeedMps: 0,
      approximate: true,
      blindSpot: true,
      isLead: true,
    );
    expect(lead.displayAsSideZone, false);
  });
}
