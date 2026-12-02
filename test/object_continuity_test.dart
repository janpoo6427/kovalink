import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/object_continuity.dart';
import 'package:kovalink/src/models/object_orientation.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'object_orientation_test.dart' show frame;

TrackedObject obj(
  int id,
  double x, {
  bool approximate = false,
  bool blind = false,
  TrackedObjectLane lane = TrackedObjectLane.left,
  bool lead = false,
}) => TrackedObject(
  id: id,
  distanceMeters: x,
  leftMeters: lane == TrackedObjectLane.left ? 3.5 : -3.5,
  relativeSpeedMps: 5,
  approximate: approximate,
  blindSpot: blind,
  lane: lane,
  isLead: lead,
);
void main() {
  test('duplicate timestamp takes current observation without lag', () {
    final c = ObjectContinuity();
    c.apply(frame([obj(1, -5)]));
    final o = obj(1, -4);
    expect(identical(c.apply(frame([o])).renderedObjects.single, o), true);
  });
  test('same ID source change bypasses smoothing', () {
    for (final target in [
      obj(1, -4, approximate: true),
      obj(1, -4, blind: true),
    ]) {
      final c = ObjectContinuity();
      c.apply(frame([obj(1, -5)]));
      expect(
        identical(
          c.apply(frame([target], ms: 1050)).renderedObjects.single,
          target,
        ),
        true,
      );
    }
  });
  test('lateral display lag bounded and raw warning result unchanged', () {
    final c = ObjectContinuity();
    c.apply(frame([obj(1, -5)]));
    final o = obj(1, -4).atDisplayPosition(-4, 4.3);
    final raw = frame([o], ms: 1050);
    final s = c.apply(raw);
    expect(
      (s.renderedObjects.single.leftMeters - o.leftMeters).abs(),
      lessThanOrEqualTo(0.3000001),
    );
    expect(identical(s.objects, raw.objects), true);
    expect(s.autoLaneChange, raw.autoLaneChange);
    expect(s.leadObject, raw.leadObject);
  });

  test(
    'same ID eases, bounded lag, preserves raw objects and heading mapping',
    () {
      final c = ObjectContinuity();
      c.apply(frame([obj(1, -5)]));
      final o = obj(1, -4);
      final raw = ObjectOrientationTracker().apply(frame([o], ms: 1050));
      final s = c.apply(raw);
      expect(identical(s.objects, raw.objects), true);
      expect(identical(s.objects.single, o), true);
      expect(s.renderedObjects.single.distanceMeters, inExclusiveRange(-5, -4));
      expect(s.renderedObjects.single.id, 1);
      expect(s.renderedObjects.single.relativeSpeedMps, 5);
      expect(
        s.displayObjectHeadings.containsKey(s.renderedObjects.single),
        true,
      );
      for (var i = 2; i < 10; i++) {
        final x = -5 + i * 2.0;
        final f = c.apply(frame([obj(1, x)], ms: 1000 + i * 50));
        expect(
          (f.renderedObjects.single.distanceMeters - x).abs(),
          lessThanOrEqualTo(1.5),
        );
      }
    },
  );
  test(
    'source IDs are never associated and simultaneous objects never merged',
    () {
      final c = ObjectContinuity();
      c.apply(frame([obj(-1, -12, approximate: true)]));
      final blind = obj(-3, -5.6, approximate: true, blind: true);
      expect(
        identical(
          c.apply(frame([blind], ms: 1050)).renderedObjects.single,
          blind,
        ),
        true,
      );
      final radar = obj(9, 0);
      final s = c.apply(frame([blind, radar], ms: 1100));
      expect(s.renderedObjects.length, 2);
      expect(s.renderedObjects.last.distanceMeters, 0);
    },
  );
  test('missing frame clears history, no stale vehicle drawn', () {
    final c = ObjectContinuity();
    c.apply(frame([obj(1, -5)]));
    expect(c.apply(frame([], ms: 1050)).renderedObjects, isEmpty);
    final o = obj(1, -4);
    expect(
      identical(c.apply(frame([o], ms: 1100)).renderedObjects.single, o),
      true,
    );
  });
  test(
    'reset clock gaps reverse lead ambiguity and position jumps disable smoothing',
    () {
      for (final mode in [
        'reset',
        'rewind',
        'gap',
        'reverse',
        'lead',
        'duplicate',
        'jump',
        'side',
      ]) {
        final c = ObjectContinuity();
        c.apply(frame([obj(1, -5)]));
        if (mode == 'reset') c.reset();
        final o = obj(
          1,
          mode == 'jump' ? 20 : -4,
          lead: mode == 'lead',
          lane: mode == 'side'
              ? TrackedObjectLane.right
              : TrackedObjectLane.left,
        );
        final s = c.apply(
          frame(
            [o, if (mode == 'duplicate') o],
            ms: mode == 'gap'
                ? 1400
                : mode == 'rewind'
                ? 900
                : 1050,
            gear: mode == 'reverse' ? VehicleGear.reverse : VehicleGear.drive,
          ),
        );
        expect(identical(s.renderedObjects.first, o), true, reason: mode);
      }
    },
  );
  test('blindSpot parsing and flags survive display-only cloning', () {
    final o = TrackedObject.fromJson({
      'id': -3,
      'kind': 'vehicle',
      'distanceMeters': -5.6,
      'leftMeters': 3.5,
      'approximate': true,
      'blindSpot': true,
    });
    final copy = o.atDisplayPosition(-6, 3.5);
    expect(copy.blindSpot, true);
    expect(copy.approximate, true);
    expect(copy.id, -3);
    expect(o.distanceMeters, -5.6);
  });
}
