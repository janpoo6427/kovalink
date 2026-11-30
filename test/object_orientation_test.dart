import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/object_orientation.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';

TrackedObject car({
  int? id = 1,
  double relative = -35,
  double? heading,
  double? speed,
  bool? moving,
  bool lead = false,
  bool approximate = false,
  double x = 20,
  double y = 3.6,
  TrackedObjectKind kind = TrackedObjectKind.vehicle,
}) => TrackedObject(
  id: id,
  distanceMeters: x,
  leftMeters: y,
  relativeSpeedMps: relative,
  motionHeadingRadians: heading,
  motionSpeedMps: speed,
  moving: moving,
  isLead: lead,
  approximate: approximate,
  kind: kind,
  lane: TrackedObjectLane.left,
);
RoadScene frame(
  List<TrackedObject> objects, {
  int ms = 1000,
  double speed = 20,
  VehicleGear gear = VehicleGear.drive,
  double curve = 0,
}) => RoadScene(
  monotonicTimeNanos: ms * 1000000,
  speedMps: speed,
  setSpeedMps: 20,
  steeringAngleDegrees: 0,
  engaged: false,
  gear: gear,
  plannedPath: [
    const ScenePoint(forwardMeters: 0, leftMeters: 0),
    ScenePoint(forwardMeters: 100, leftMeters: curve * 100),
  ],
  leftLane: const [],
  rightLane: const [],
  objects: objects,
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('reverse clears inferred direction memory immediately', () {
    final tracker = ObjectOrientationTracker();
    tracker.apply(frame([car()]));
    final o = car();
    final shown = tracker.apply(
      frame([o], ms: 1100, gear: VehicleGear.reverse),
    );
    expect(shown.displayObjectHeadings, isEmpty);
    expect(ObjectOrientation.pose(shown, o, 4, 0).oncoming, false);
  });
  test('stationary radar error band cannot create oncoming', () {
    for (final ground in [-1.99, -1.8, -0.1, 0.0, 1.99]) {
      final o = car(relative: ground - 20);
      expect(ObjectOrientation.observed(frame([o]), o), null);
    }
  });

  test('ground velocity, not lane side or closing rate, selects facing', () {
    for (final relative in [-19.0, -20.0, -21.0, 1.0]) {
      final o = car(relative: relative);
      final p = ObjectOrientation.pose(frame([o]), o, 4, 0);
      expect(p.oncoming, false);
      expect(p.yaw, closeTo(0, 1e-9));
    }
    for (final y in [-3.6, 3.6]) {
      final o = car(y: y);
      final p = ObjectOrientation.pose(frame([o]), o, 4, 0);
      expect(p.oncoming, true);
      expect(p.yaw.abs(), closeTo(math.pi, 1e-9));
      expect(p.rearX, closeTo(24, 1e-9));
      expect(p.leftY, closeTo(y, 1e-9));
    }
  });
  test(
    'exclude lead, approximate, stationary, nonvehicles and reverse fallback',
    () {
      for (final o in [
        car(lead: true),
        car(approximate: true),
        car(moving: false),
        car(kind: TrackedObjectKind.pedestrian),
        car(kind: TrackedObjectKind.trafficCone),
      ]) {
        expect(ObjectOrientation.pose(frame([o]), o, 4, 0).oncoming, false);
      }
      final o = car();
      expect(
        ObjectOrientation.observed(frame([o], gear: VehicleGear.reverse), o),
        null,
      );
    },
  );
  test('explicit crossing and opposite headings win over scalar speed', () {
    for (final heading in [-math.pi, -math.pi / 2, math.pi / 2, math.pi]) {
      final o = car(relative: 0, heading: heading, speed: 8);
      expect(ObjectOrientation.pose(frame([o]), o, 4, 0).yaw, heading);
    }
  });
  test('all turns preserve observed center including curved oncoming', () {
    for (final heading in [-math.pi, -1.2, 0.7, math.pi]) {
      final o = car(heading: heading, speed: 10);
      final p = ObjectOrientation.pose(frame([o]), o, 4, 0);
      expect(p.rearX + 2 * math.cos(p.yaw), closeTo(22, 1e-9));
      expect(p.leftY + 2 * math.sin(p.yaw), closeTo(3.6, 1e-9));
    }
    final o = car();
    final p = ObjectOrientation.pose(frame([o], curve: .2), o, 4, .2);
    expect(p.oncoming, true);
    expect(p.rearX + 2 * math.cos(p.yaw), closeTo(22, 1e-9));
    expect(p.leftY + 2 * math.sin(p.yaw), closeTo(3.6, 1e-9));
  });
  test('invalid values do not produce invalid poses', () {
    final o = car(relative: double.nan, heading: double.infinity, speed: 5);
    final p = ObjectOrientation.pose(frame([o]), o, 4, 0);
    expect(p.yaw, 0);
    expect(p.rearX.isFinite, true);
  });
  test('brief unknown holds then expires, preserving raw object identity', () {
    final tracker = ObjectOrientationTracker();
    tracker.apply(frame([car()]));
    final stopped = car(relative: -20, moving: false);
    final raw = frame([stopped], ms: 1200);
    final shown = tracker.apply(raw);
    expect(identical(shown.objects, raw.objects), true);
    expect(identical(shown.objects.single, stopped), true);
    expect(shown.displayObjectHeadings[stopped]!.abs(), closeTo(math.pi, 1e-9));
    final expired = tracker.apply(frame([stopped], ms: 1600));
    expect(expired.displayObjectHeadings, isEmpty);
  });
  test(
    'front/back flip needs consistent evidence, repeated time does not count',
    () {
      final tracker = ObjectOrientationTracker();
      tracker.apply(frame([car()]));
      final forward = car(relative: 0);
      double yaw(int ms) => tracker
          .apply(frame([forward], ms: ms))
          .displayObjectHeadings[forward]!;
      expect(yaw(1100).abs(), closeTo(math.pi, 1e-9));
      expect(yaw(1100).abs(), closeTo(math.pi, 1e-9));
      expect(yaw(1300).abs(), closeTo(math.pi, 1e-9));
      expect(yaw(1400), closeTo(0, 1e-9));
    },
  );
  test('heading smoothing crosses pi by shortest arc', () {
    final tracker = ObjectOrientationTracker();
    tracker.apply(frame([car(heading: 3.1, speed: 8)]));
    final o = car(heading: -3.1, speed: 8);
    final yaw = tracker.apply(frame([o], ms: 1100)).displayObjectHeadings[o]!;
    expect(yaw.abs(), greaterThan(3));
  });
  test(
    'disappearance, reset, reused ID jump, duplicate ID do not inherit yaw',
    () {
      for (final mode in [
        'missing',
        'reset',
        'jump',
        'duplicate',
        'timeback',
        'gap',
      ]) {
        final tracker = ObjectOrientationTracker();
        tracker.apply(frame([car()]));
        if (mode == 'missing') tracker.apply(frame([], ms: 1050));
        if (mode == 'reset') tracker.reset();
        final o = car(relative: -20, x: mode == 'jump' ? 60 : 20);
        final shown = tracker.apply(
          frame(
            [o, if (mode == 'duplicate') car(relative: -20)],
            ms: mode == 'timeback'
                ? 900
                : mode == 'gap'
                ? 2200
                : 1100,
          ),
        );
        expect(shown.displayObjectHeadings, isEmpty, reason: mode);
      }
    },
  );
  test('null IDs never share memory and lead clears old orientation', () {
    final tracker = ObjectOrientationTracker();
    tracker.apply(frame([car(id: null)]));
    expect(
      tracker
          .apply(frame([car(id: null, relative: -20)], ms: 1100))
          .displayObjectHeadings,
      isEmpty,
    );
    tracker.apply(frame([car()], ms: 1200));
    expect(
      tracker.apply(frame([car(lead: true)], ms: 1300)).displayObjectHeadings,
      isEmpty,
    );
  });
  test(
    'software renderer consumes shared pose, draws front and approach without coordinate edits',
    () {
      for (final x in [30.0, 20.0, 10.0]) {
        final o = car(x: x);
        final scene = ObjectOrientationTracker().apply(frame([o]));
        var drawn = false;
        final recorder = PictureRecorder();
        RoadWorldPainter(
          scene: scene,
          onVehicleDrawn: (object, pose, stats) {
            if (!identical(object, o)) return;
            drawn = true;
            final expected = ObjectOrientation.pose(scene, o, pose.length, 0);
            expect(pose.yaw, expected.yaw);
            expect(
              pose.rearX + pose.length / 2,
              closeTo(
                expected.rearX + pose.length / 2 * math.cos(expected.yaw),
                1e-9,
              ),
            );
            expect(
              pose.leftY,
              closeTo(
                expected.leftY + pose.length / 2 * math.sin(expected.yaw),
                1e-9,
              ),
            );
            expect(pose.yaw.abs(), closeTo(math.pi, 1e-9));
            expect(o.distanceMeters, x);
          },
        ).paint(Canvas(recorder), const Size(1080, 1920));
        recorder.endRecording().dispose();
        expect(drawn, true);
      }
    },
  );
}
