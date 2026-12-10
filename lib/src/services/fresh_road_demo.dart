import 'dart:math' as math;
import 'package:kovalink/src/models/road_scene.dart';

/// Synthetic preview only. Never feeds vehicle controls or live perception.
RoadScene freshRoadDemo(double seconds, {int count = 12}) {
  final bend = math.sin(seconds * .25) * .0014;
  List<ScenePoint> line(double left) => [
    for (var x = 0.0; x <= 140; x += 4)
      ScenePoint(forwardMeters: x, leftMeters: left + bend * x * x),
  ];
  final missing = seconds % 30 > 25 && seconds % 30 < 26;
  return RoadScene(
    monotonicTimeNanos: (seconds * 1e9).round(),
    speedMps: 22,
    setSpeedMps: 25,
    steeringAngleDegrees: 0,
    engaged: !missing,
    gear: VehicleGear.drive,
    telemetryFresh: !missing,
    plannedPath: missing ? [] : line(0),
    leftLane: missing ? [] : line(1.8),
    rightLane: missing ? [] : line(-1.8),
    laneLines: missing
        ? []
        : [
            for (final left in [-5.4, -1.8, 1.8, 5.4])
              LaneLine(
                points: line(left),
                style: left.abs() > 2
                    ? LaneLineStyle.solid
                    : LaneLineStyle.dashed,
              ),
          ],
    roadEdges: missing ? [] : [line(-7.2), line(7.2)],
    objects: missing
        ? []
        : [
            for (var i = 0; i < count; i++)
              TrackedObject(
                id: i + 1,
                distanceMeters:
                    12 + (i ~/ 3) * 15 + math.sin(seconds * .4 + i) * 3,
                leftMeters:
                    (i % 3 - 1) * 3.6 +
                    bend * math.pow(12 + (i ~/ 3) * 15, 2) +
                    (i == 1 ? math.sin(seconds * .35) * 2.3 : 0),
                relativeSpeedMps: 0,
                kind: TrackedObjectKind
                    .values[i % TrackedObjectKind.values.length],
                isLead: i == 1,
                motionHeadingRadians: i % 3 == 0 ? math.pi : 0,
              ),
          ],
  );
}
