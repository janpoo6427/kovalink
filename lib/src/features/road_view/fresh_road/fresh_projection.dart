import 'dart:math' as math;
import 'dart:ui';

import '../../../models/road_scene.dart';

/// Independent display camera. Coordinates remain meters, left-positive.
/// This is not the physical video camera and never rewrites telemetry.
class FreshProjection {
  FreshProjection(this.size, {Rect? viewport})
    : viewport = viewport ?? Offset.zero & size,
      focal = math.min(
        (viewport?.width ?? size.width) * .92,
        (viewport?.height ?? size.height) *
            (size.width > size.height && size.height < 520 ? 1.35 : .90),
      );

  final Rect viewport;
  Offset get center => Offset(
    viewport.center.dx,
    viewport.top +
        viewport.height *
            (size.width > size.height && size.height < 520 ? .30 : .565),
  );

  final Size size;
  final double focal;
  static const near = .65;
  // Widen the measured rear-adjacent field without per-object clamping or
  // extrapolation. Center preserves the original low ego composition.
  static const cameraBack = 24.0;
  static const cameraHeight = 10.0;
  static final _cos = math.cos(.28);
  static final _sin = math.sin(.28);

  static bool valid(ScenePoint p) =>
      p.forwardMeters.isFinite && p.leftMeters.isFinite && p.upMeters.isFinite;

  double depth(ScenePoint p) =>
      (p.forwardMeters + cameraBack) * _cos +
      (cameraHeight - p.upMeters) * _sin;

  Offset? project(ScenePoint p) {
    if (!valid(p)) return null;
    final d = depth(p);
    if (!d.isFinite || d < near - 1e-9) return null;
    final vertical =
        (cameraHeight - p.upMeters) * _cos -
        (p.forwardMeters + cameraBack) * _sin;
    final result = Offset(
      center.dx - focal * p.leftMeters / math.max(near, d),
      center.dy + focal * vertical / math.max(near, d),
    );
    return result.dx.isFinite && result.dy.isFinite ? result : null;
  }

  static ScenePoint mix(ScenePoint a, ScenePoint b, double t) => ScenePoint(
    forwardMeters: a.forwardMeters + (b.forwardMeters - a.forwardMeters) * t,
    leftMeters: a.leftMeters + (b.leftMeters - a.leftMeters) * t,
    upMeters: a.upMeters + (b.upMeters - a.upMeters) * t,
  );

  /// Clip in camera space BEFORE dividing. Never clamps a hidden endpoint
  /// onto the screen, and preserves a visible fragment crossing the plane.
  (Offset, Offset)? segment(ScenePoint a, ScenePoint b) {
    if (!valid(a) || !valid(b)) return null;
    final da = depth(a), db = depth(b);
    if (!da.isFinite || !db.isFinite || (da < near && db < near)) {
      return null;
    }
    if (da < near) a = mix(a, b, (near - da) / (db - da));
    if (db < near) b = mix(a, b, (near - depth(a)) / (db - depth(a)));
    final pa = project(a), pb = project(b);
    return pa == null || pb == null ? null : (pa, pb);
  }

  /// One-plane Sutherland–Hodgman clipping; procedural faces have at most 12 points.
  List<Offset> polygon(List<ScenePoint> input) {
    if (input.length < 3 || input.any((p) => !valid(p))) return const [];
    final clipped = <ScenePoint>[];
    var a = input.last;
    var da = depth(a);
    for (final b in input) {
      final db = depth(b);
      if ((da >= near) != (db >= near)) {
        clipped.add(mix(a, b, (near - da) / (db - da)));
      }
      if (db >= near) clipped.add(b);
      a = b;
      da = db;
    }
    return clipped.map(project).whereType<Offset>().toList(growable: false);
  }
}

/// Exact batching, NOT decimation: every adjacent source pair is preserved.
/// Bounds a Canvas path's verbs without bounding or silently dropping input.
Iterable<List<ScenePoint>> freshGeometryBatches(
  List<ScenePoint> points, {
  int maxSegments = 96,
}) sync* {
  if (maxSegments < 1) throw ArgumentError.value(maxSegments, 'maxSegments');
  for (var start = 0; start + 1 < points.length; start += maxSegments) {
    yield points.sublist(
      start,
      math.min(points.length, start + maxSegments + 1),
    );
  }
}
