import 'dart:math' as math;
import 'package:kovalink/src/models/side_object_handoff.dart';
import 'package:kovalink/src/models/road_scene.dart';

/// Bounded same-ID smoothing followed by explicitly labelled side occupancy
/// presentation. Raw sensor slots are not physical vehicle identities; the
/// optional short visual bridge never changes raw objects or safety warnings.
class ObjectContinuity {
  final _handoff = SideObjectHandoff();
  final _last = <int, _Observation>{};
  int? _time;
  void reset() {
    _handoff.reset();
    _last.clear();
    _time = null;
  }

  static bool _eligible(TrackedObject o) =>
      !o.isLead &&
      o.kind == TrackedObjectKind.vehicle &&
      (o.lane == TrackedObjectLane.left || o.lane == TrackedObjectLane.right) &&
      o.distanceMeters.isFinite &&
      o.leftMeters.isFinite;

  RoadScene apply(RoadScene scene) {
    final now = scene.monotonicTimeNanos;
    final previous = _time;
    if (previous != null && (now <= previous || now - previous > 250000000)) {
      reset();
    }
    final dt = _time == null ? 0.0 : (now - _time!) / 1e9;
    _time = now;
    if (scene.gear == VehicleGear.reverse) {
      reset();
      return scene;
    }
    final counts = <int, int>{};
    for (final o in scene.objects) {
      if (o.id != null) counts.update(o.id!, (n) => n + 1, ifAbsent: () => 1);
    }
    _last.removeWhere((id, _) => counts[id] != 1);
    final shown = <TrackedObject>[];
    final headings = <TrackedObject, double>{};
    for (final o in scene.objects) {
      final id = o.id;
      final old = _last[id];
      var display = o;
      if (_eligible(o) && id != null && counts[id] == 1) {
        if (old != null &&
            old.raw.lane == o.lane &&
            old.raw.approximate == o.approximate &&
            old.raw.blindSpot == o.blindSpot &&
            (old.raw.distanceMeters - o.distanceMeters).abs() <= 4 &&
            (old.raw.leftMeters - o.leftMeters).abs() <= 1 &&
            (o.motionHeadingRadians == null ||
                math.cos(o.motionHeadingRadians!) > 0.7)) {
          // ~80ms time constant, never more than 1.5m longitudinal/0.3m
          // lateral display lag. No prediction for approximate sources.
          final alpha = 1 - math.exp(-dt / 0.08);
          final x = old.x + (o.distanceMeters - old.x) * alpha;
          final y = old.y + (o.leftMeters - old.y) * alpha;
          display = o.atDisplayPosition(
            o.distanceMeters + (x - o.distanceMeters).clamp(-1.5, 1.5),
            o.leftMeters + (y - o.leftMeters).clamp(-0.3, 0.3),
          );
        }
        _last[id] = _Observation(o, display.distanceMeters, display.leftMeters);
      } else if (id != null) {
        _last.remove(id);
      }
      shown.add(display);
      final heading = scene.displayObjectHeadings[o];
      if (heading != null) headings[display] = heading;
    }
    return _handoff.apply(
      scene.withGeometry(
        plannedPath: scene.plannedPath,
        laneLines: scene.laneLines,
        roadEdges: scene.roadEdges,
        displayObjectHeadings: Map.unmodifiable(headings),
        displayObjects: List.unmodifiable(shown),
      ),
    );
  }
}

class _Observation {
  _Observation(this.raw, this.x, this.y);
  final TrackedObject raw;
  final double x, y;
}
