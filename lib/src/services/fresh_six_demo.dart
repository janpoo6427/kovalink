import 'dart:math' as math;
import '../models/road_scene.dart';
import '../features/road_view/fresh_road/fresh_presentation_catalog.dart';
import '../features/road_view/fresh_road/fresh_projected_asset.dart';

/// Explicit synthetic six-class demonstration, never a classifier.
RoadScene freshSixDemo({double seconds = 0}) {
  final t = seconds % 30;
  if (t >= 25 && t < 26) return RoadScene.unavailable;
  return RoadScene(
    monotonicTimeNanos: (seconds * 1e9).round(),
    speedMps: 22,
    setSpeedMps: 25,
    steeringAngleDegrees: 0,
    engaged: true,
    gear: VehicleGear.drive,
    plannedPath: List.generate(
      51,
      (i) => ScenePoint(forwardMeters: i * 2.0, leftMeters: 0),
    ),
    leftLane: List.generate(
      51,
      (i) => ScenePoint(forwardMeters: i * 2.0, leftMeters: 2),
    ),
    rightLane: List.generate(
      51,
      (i) => ScenePoint(forwardMeters: i * 2.0, leftMeters: -2),
    ),
    objects: [
      for (final e in FreshPresentationStyle.values.indexed)
        TrackedObject(
          distanceMeters:
              const [14.0, 14.0, 28.0, 8.0, 32.0, 9.0][e.$1] +
              math.sin(t * .4) * 2,
          leftMeters:
              const [-4.0, 0.0, 4.2, -4.8, -6.5, 4.7][e.$1] +
              (e.$1 == 0 ? math.sin(t * .35) * 1.2 : 0),
          motionHeadingRadians: e.$1 == 3
              ? .55
              : e.$1 == 4
              ? -.18
              : 0,
          relativeSpeedMps: 0,
          id: e.$1,
          kind: TrackedObjectKind.unknown,
          lengthMeters: FreshProjectedAsset(e.$2).dimensions.$1,
          widthMeters: FreshProjectedAsset(e.$2).dimensions.$2,
          heightMeters: FreshProjectedAsset(e.$2).dimensions.$3,
        ),
    ],
  );
}
