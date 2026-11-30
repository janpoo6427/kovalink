import 'dart:math' as math;

import 'package:kovalink/src/models/road_scene.dart';

/// Shared CPU/GPU display policy. Never changes telemetry or track positions.
class ObjectOrientation {
  static bool eligible(TrackedObject o) => !o.approximate && !o.isLead;

  static double laneYaw(RoadScene scene, double x) {
    if (scene.plannedPath.length < 2) return 0;
    final a = math.min(x - 2, scene.plannedPath.last.forwardMeters - 4);
    final slope = (scene.pathLeftAt(a + 4) - scene.pathLeftAt(a)) / 4;
    return slope.isFinite ? math.atan(slope).clamp(-0.6, 0.6) : 0;
  }

  /// Ground heading wins. Legacy scalar radar speed is used only away from
  /// zero, with forward ego motion and no explicit stationary/approximate flag.
  /// Lane side and closing speed alone never establish oncoming traffic.
  static double? observed(RoadScene scene, TrackedObject o) {
    if (!eligible(o) || o.moving == false) return null;
    final heading = o.motionHeadingRadians;
    final speed = o.motionSpeedMps;
    if (heading != null &&
        heading.isFinite &&
        heading.abs() <= math.pi &&
        speed != null &&
        speed.isFinite &&
        speed >= 2) {
      return heading;
    }
    if ((o.kind != TrackedObjectKind.vehicle &&
            o.kind != TrackedObjectKind.truck) ||
        !scene.speedMps.isFinite ||
        scene.speedMps < 0 ||
        scene.gear == VehicleGear.reverse ||
        !o.relativeSpeedMps.isFinite) {
      return null;
    }
    final groundSpeed = scene.speedMps + o.relativeSpeedMps;
    if (groundSpeed.abs() < 2) return null;
    final lane = laneYaw(scene, o.distanceMeters + o.length / 2);
    return groundSpeed < 0 ? wrap(lane + math.pi) : lane;
  }

  static double wrap(double radians) =>
      math.atan2(math.sin(radians), math.cos(radians));

  static ({double rearX, double leftY, double yaw, bool oncoming}) pose(
    RoadScene scene,
    TrackedObject o,
    double length,
    double laneYaw,
  ) {
    final heading = eligible(o)
        ? scene.displayObjectHeadings[o] ?? observed(scene, o)
        : null;
    if (heading == null) {
      final rear = o.crossingRear(laneYaw, length);
      return (rearX: rear.x, leftY: rear.y, yaw: laneYaw, oncoming: false);
    }
    final rear = o.crossingRear(heading, length);
    return (
      rearX: rear.x,
      leftY: rear.y,
      yaw: heading,
      oncoming: math.cos(heading) < -0.5,
    );
  }
}

/// Track-local, bounded display memory, driven by telemetry timestamps rather
/// than rendering FPS. Missing IDs are not matched by list order or proximity.
class ObjectOrientationTracker {
  final _tracks = <int, _Heading>{};
  int? _lastTime;

  void reset() {
    _tracks.clear();
    _lastTime = null;
  }

  RoadScene apply(RoadScene scene) {
    final now = scene.monotonicTimeNanos;
    final previousTime = _lastTime;
    if (previousTime != null &&
        (now < previousTime || now - previousTime > 1000000000)) {
      reset();
    }
    final dt = _lastTime == null
        ? 0.0
        : ((now - _lastTime!) / 1e9).clamp(0.0, 0.2);
    _lastTime = now;
    final counts = <int, int>{};
    for (final o in scene.objects) {
      if (o.id != null) counts.update(o.id!, (n) => n + 1, ifAbsent: () => 1);
    }
    _tracks.removeWhere((id, _) => counts[id] != 1);
    final headings = <TrackedObject, double>{};
    for (final o in scene.objects) {
      final id = o.id;
      if (!ObjectOrientation.eligible(o)) {
        if (id != null) _tracks.remove(id);
        continue;
      }
      final target = ObjectOrientation.observed(scene, o);
      if (id == null || counts[id] != 1) {
        if (target != null) headings[o] = target;
        continue;
      }
      var state = _tracks[id];
      if (state != null &&
          (state.kind != o.kind ||
              (o.distanceMeters - state.x).abs() > 15 ||
              (o.leftMeters - state.y).abs() > 5)) {
        _tracks.remove(id);
        state = null;
      }
      if (target == null) {
        if (scene.gear == VehicleGear.reverse) {
          _tracks.remove(id);
          continue;
        }
        if (state != null && now - state.observedAt <= 500000000) {
          headings[o] = state.yaw;
          state.x = o.distanceMeters;
          state.y = o.leftMeters;
          state.pendingAt = null;
        } else {
          _tracks.remove(id);
        }
        continue;
      }
      if (state == null) {
        state = _Heading(target, now, o);
        _tracks[id] = state;
      } else {
        final delta = ObjectOrientation.wrap(target - state.yaw);
        // A sudden front/back reversal needs 300ms of consistent evidence.
        if (delta.abs() > math.pi / 2) {
          if (state.pendingAt == null ||
              ObjectOrientation.wrap(target - state.pendingYaw).abs() > 0.6) {
            state.pendingAt = now;
            state.pendingYaw = target;
          }
          if (now - state.pendingAt! >= 300000000) {
            state.yaw = target;
            state.pendingAt = null;
          }
        } else {
          state.pendingAt = null;
          state.yaw = ObjectOrientation.wrap(
            state.yaw + delta * (1 - math.exp(-dt / 0.15)),
          );
        }
        state.observedAt = now;
        state.x = o.distanceMeters;
        state.y = o.leftMeters;
      }
      headings[o] = state.yaw;
    }
    return scene.withGeometry(
      plannedPath: scene.plannedPath,
      laneLines: scene.laneLines,
      roadEdges: scene.roadEdges,
      displayObjectHeadings: Map.unmodifiable(headings),
    );
  }
}

class _Heading {
  _Heading(this.yaw, this.observedAt, TrackedObject o)
    : x = o.distanceMeters,
      y = o.leftMeters,
      kind = o.kind;
  double yaw;
  int observedAt;
  double x, y;
  final TrackedObjectKind kind;
  int? pendingAt;
  double pendingYaw = 0;
}
