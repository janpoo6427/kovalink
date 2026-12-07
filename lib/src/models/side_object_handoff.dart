import 'dart:math' as math;
import 'package:kovalink/src/models/road_scene.dart';

/// User-selected visual continuity, NOT physical track association. Source IDs,
/// warnings and raw geometry are untouched. A single occupancy per side may
/// bridge rear-cell -> blind-spot -> radar; uncertain displays carry a label.
class SideObjectHandoff {
  static const holdNanos = 200000000;
  final _sides = <TrackedObjectLane, _Side>{};
  int? _time;
  void reset() {
    _sides.clear();
    _time = null;
  }

  static bool _eligible(
    TrackedObject o,
    TrackedObjectLane lane, {
    bool continuing = false,
  }) =>
      o.lane == lane &&
      !o.isLead &&
      o.kind == TrackedObjectKind.vehicle &&
      o.distanceMeters.isFinite &&
      o.leftMeters.isFinite &&
      o.distanceMeters >= -25 &&
      o.distanceMeters <= (continuing ? 180 : 10) &&
      o.leftMeters.abs() >= 2 &&
      o.leftMeters.abs() <= 5 &&
      (lane == TrackedObjectLane.left ? o.leftMeters > 0 : o.leftMeters < 0) &&
      (o.motionHeadingRadians == null ||
          math.cos(o.motionHeadingRadians!) > .7) &&
      o.relativeSpeedMps.isFinite;

  static int _source(TrackedObject o, TrackedObjectLane lane) {
    final left = lane == TrackedObjectLane.left;
    if (o.id == (left ? -1 : -2) && o.approximate && !o.blindSpot) return 0;
    if (o.id == (left ? -3 : -4) && o.approximate && o.blindSpot) return 1;
    if (o.id != null && o.id! >= 0 && !o.approximate && !o.blindSpot) return 2;
    return -1;
  }

  RoadScene apply(RoadScene scene) {
    final now = scene.monotonicTimeNanos;
    final previous = _time;
    if (!scene.telemetryFresh ||
        !scene.objectsReported ||
        scene.gear != VehicleGear.drive ||
        (previous != null && (now <= previous || now - previous > 250000000))) {
      reset();
      return scene;
    }
    final dt = previous == null ? 0.0 : (now - previous) / 1e9;
    _time = now;
    final shown = [...scene.renderedObjects];
    final headings = {...scene.displayObjectHeadings};
    final counts = <int, int>{};
    for (final o in scene.objects) {
      if (o.id != null) counts.update(o.id!, (n) => n + 1, ifAbsent: () => 1);
    }
    for (final lane in [TrackedObjectLane.left, TrackedObjectLane.right]) {
      // Count every object on this side, not only eligible candidates. Unknown
      // lane labels and additional cars must not turn into a false match.
      final candidates = scene.objects
          .where(
            (o) =>
                o.lane == lane ||
                (lane == TrackedObjectLane.left
                    ? o.leftMeters > 1.75
                    : o.leftMeters < -1.75),
          )
          .toList();
      final old = _sides[lane];
      if (candidates.isEmpty) {
        if (old != null &&
            !counts.containsKey(old.raw.id) &&
            old.samples >= 2 &&
            old.bridgeable &&
            now - old.observed <= holdNanos) {
          // Freeze the last position: occupancy slots have no measured velocity.
          // Never fabricate forward motion through a gap.
          shown.add(
            old.display.atDisplayPosition(
              old.display.distanceMeters,
              old.display.leftMeters,
              estimated: true,
              holdUntilNanos: old.observed + holdNanos,
            ),
          );
        } else {
          _sides.remove(lane);
        }
        continue;
      }
      if (candidates.length != 1) {
        _sides.remove(lane);
        continue;
      }
      final o = candidates.single;
      final source = _source(o, lane);
      if (!_eligible(
            o,
            lane,
            continuing: old?.linked == true && old?.raw.id == o.id,
          ) ||
          source < 0 ||
          counts[o.id] != 1) {
        _sides.remove(lane);
        continue;
      }
      final index = scene.objects.indexOf(o);
      var display = shown[index];
      var samples = 1;
      var approaching = false;
      var linked = false;
      var appearance = o.id!;
      var sedan = o.approximate;
      if (old != null && now - old.observed <= holdNanos) {
        final delta = o.distanceMeters - old.raw.distanceMeters;
        final lateral = (o.leftMeters - old.raw.leftMeters).abs();
        final same =
            o.id == old.raw.id &&
            source == old.source &&
            o.approximate == old.raw.approximate &&
            o.blindSpot == old.raw.blindSpot;
        final handoff =
            old.samples >= 2 &&
            lateral <= .65 &&
            ((old.source == 0 &&
                    source == 1 &&
                    old.approaching &&
                    old.raw.distanceMeters >= -17 &&
                    delta >= 0 &&
                    delta <= 12) ||
                (old.source == 1 &&
                    source == 2 &&
                    o.distanceMeters >= -7 &&
                    o.distanceMeters <= 2 &&
                    delta >= -1 &&
                    delta <= 8 &&
                    o.relativeSpeedMps >= -.5 &&
                    o.relativeSpeedMps <= 20));
        if ((same && delta.abs() <= 4 && lateral <= 1) || handoff) {
          samples = old.samples + 1;
          approaching =
              source == 0 &&
              (delta > .02 || (delta >= -.02 && old.approaching));
          linked = old.linked || handoff;
          appearance = old.appearance;
          sedan = old.sedan;
          if (linked && source == 2 && !same) {
            // Start radar at its measured position, never at a BSM coordinate.
            // Later linked observations use the measured-delta convergence
            // below, avoiding sustained EMA lag on a moving vehicle.
            display = display.atDisplayPosition(
              display.distanceMeters,
              display.leftMeters,
              appearanceId: appearance,
              sedan: sedan,
            );
          } else if (linked) {
            // Follow measured displacement, then consume the remaining source
            // offset at 12m/s. Unlike a fixed world-speed cap this converges
            // even when the observed vehicle itself moves at 20m/s.
            final predictedX = old.display.distanceMeters + (same ? delta : 0);
            final predictedY =
                old.display.leftMeters +
                (same ? o.leftMeters - old.raw.leftMeters : 0);
            final x =
                predictedX +
                (o.distanceMeters - predictedX).clamp(-12 * dt, 12 * dt);
            final y =
                predictedY + (o.leftMeters - predictedY).clamp(-2 * dt, 2 * dt);
            display = o.atDisplayPosition(
              x,
              y,
              estimated:
                  (x - o.distanceMeters).abs() > .15 ||
                  (y - o.leftMeters).abs() > .1,
              appearanceId: appearance,
              sedan: sedan,
            );
          }
        }
      }
      // Only stock occupancy sources seed the bridge; ordinary radar misses
      // keep the existing immediate-removal behavior.
      final bridgeable = source == 1 || (source == 0 && approaching) || linked;
      _sides[lane] = _Side(
        o,
        display,
        source,
        now,
        samples,
        approaching,
        linked,
        bridgeable,
        appearance,
        sedan,
      );
      shown[index] = display;
      final heading = headings.remove(scene.renderedObjects[index]);
      if (heading != null) headings[display] = heading;
    }
    return scene.withGeometry(
      plannedPath: scene.plannedPath,
      laneLines: scene.laneLines,
      roadEdges: scene.roadEdges,
      displayObjects: List.unmodifiable(shown),
      displayObjectHeadings: Map.unmodifiable(headings),
    );
  }
}

class _Side {
  _Side(
    this.raw,
    this.display,
    this.source,
    this.observed,
    this.samples,
    this.approaching,
    this.linked,
    this.bridgeable,
    this.appearance,
    this.sedan,
  );
  final TrackedObject raw, display;
  final int source, observed, samples, appearance;
  final bool approaching, linked, bridgeable, sedan;
}
