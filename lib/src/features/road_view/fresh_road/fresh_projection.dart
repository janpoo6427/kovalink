import 'dart:math' as math;
import 'dart:ui';
import '../scene3d/scene_camera.dart' show V3, TopDownCamera;

import '../../../models/road_scene.dart';

/// Independent display camera. Coordinates remain meters, left-positive.
/// This is not the physical video camera and never rewrites telemetry.
class FreshProjection {
  FreshProjection(this.size, {Rect? viewport, this.topDown})
    : viewport = viewport ?? Offset.zero & size,
      focal = math.min(
        (viewport?.width ?? size.width) * .92,
        (viewport?.height ?? size.height) * 1.05,
      );

  final Rect viewport;
  final TopDownCamera? topDown;
  // Reference chase framing: one camera for every metric object. On a narrow
  // screen preserve the ego's lower-center anchor without changing geometry.
  Offset get center => Offset(
    viewport.center.dx,
    viewport.top + viewport.height * .953 - focal * _rearGroundRatio,
  );
  static final _rearGroundRatio =
      (cameraHeight * _cos - (cameraBack - 4.6) * _sin) /
      ((cameraBack - 4.6) * _cos + cameraHeight * _sin);

  final Size size;
  final double focal;
  static const near = .65;
  // Approved close chase distance. Rear vehicles leave the viewport naturally;
  // do not shrink the entire scene or clamp an individual tracked object.
  static const cameraBack = 16.0;
  static const cameraHeight = 10.0;
  static final _cos = math.cos(.28);
  static final _sin = math.sin(.28);

  static bool valid(ScenePoint p) =>
      p.forwardMeters.isFinite && p.leftMeters.isFinite && p.upMeters.isFinite;

  double depth(ScenePoint p) => topDown != null
      ? 1000 - p.upMeters
      : (p.forwardMeters + cameraBack) * _cos +
            (cameraHeight - p.upMeters) * _sin;

  Offset? project(ScenePoint p) {
    if (!valid(p)) return null;
    if (topDown case final camera?) {
      return camera
          .project(V3(p.forwardMeters, p.leftMeters, p.upMeters))
          ?.offset;
    }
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
