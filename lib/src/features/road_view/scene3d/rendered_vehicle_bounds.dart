import "dart:math" as math;
import "dart:ui";

import "package:kovalink/src/features/road_view/scene3d/road_world_painter.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_camera.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_object_filter.dart";
import "package:kovalink/src/models/object_orientation.dart";
import "package:kovalink/src/models/road_scene.dart";

/// Conservative body envelopes for the lightweight software renderer.
///
/// Shares its selected display tracks, body choice, orientation and culling.
/// These are projected boxes, not silhouettes; shadows and labels are excluded.
/// Work is bounded by [RoadWorldPainter.lightObjectLimit], not raw track count.
abstract final class RenderedVehicleBounds {
  /// Per-vehicle bounds relative to [camera.center], after painter roll/cover.
  /// Union their absolute left/right values with the ego envelope for fitting.
  /// Only vehicle/truck bodies are included; honor the objects layer at call site.
  /// Near-plane intersections are included so a crossing box is not under-fit.
  static List<Rect> offsets({
    required RoadScene scene,
    required PerspectiveCamera camera,
    required Size size,
    SceneViewpoint viewpoint = SceneViewpoint.chase,
    double rollRadians = 0,
  }) {
    if (size.isEmpty || !rollRadians.isFinite) return const [];
    final c = math.cos(rollRadians), s = math.sin(rollRadians);
    final cover =
        1 +
        math.sin(rollRadians.abs()) *
            (size.width + size.height) /
            math.min(size.width, size.height) *
            .5;
    final result = <Rect>[];
    for (final object in RoadWorldPainter.lightObjects(scene)) {
      if (object.kind != TrackedObjectKind.vehicle &&
          object.kind != TrackedObjectKind.truck) {
        continue;
      }
      if (!SceneObjectFilter.draws(object, viewpoint, camera)) continue;
      // Match _collectObjects: this sorting/culling center uses track.length,
      // while the actual body below uses the resolved mesh native dimensions.
      if (camera.depthOf(
                V3(
                  object.distanceMeters + object.length / 2,
                  object.leftMeters,
                  0,
                ),
              ) <
              camera.nearDepth &&
          viewpoint != SceneViewpoint.topDown) {
        continue;
      }
      final set = RoadWorldPainter.builtinBodyFor(object);
      final (nl, nw, nh) = set.lod0.size;
      final length = object.lengthMeters ?? nl;
      final width = object.widthMeters ?? nw;
      final height = object.heightMeters ?? nh;
      if (![length, width, height].every((v) => v.isFinite && v > 0)) {
        continue;
      }
      final pose = ObjectOrientation.pose(
        scene,
        object,
        length,
        ObjectOrientation.laneYaw(scene, object.distanceMeters + length / 2),
      );
      if (![pose.rearX, pose.leftY, pose.yaw].every((v) => v.isFinite)) {
        continue;
      }
      final cy = math.cos(pose.yaw), sy = math.sin(pose.yaw);
      // The renderer converts this rotated rear anchor to a centered Canvas
      // pose. Transforming local x=0..length from that anchor is equivalent.
      // Include lod2 protrusions (mirrors/decals) outside the nominal body.
      final mesh = set.lod2;
      final (ml, mw, mh) = mesh.size;
      final b = mesh.bounds;
      final xs = [
        math.min(0.0, b.minX * length / ml),
        math.max(length, b.maxX * length / ml),
      ];
      final ys = [
        math.min(-width / 2, b.minY * width / mw),
        math.max(width / 2, b.maxY * width / mw),
      ];
      final zs = [
        math.min(0.0, b.minZ * height / mh),
        math.max(height, b.maxZ * height / mh),
      ];
      final corners = <V3>[
        for (final x in xs)
          for (final y in ys)
            for (final z in zs)
              V3(pose.rearX + cy * x - sy * y, pose.leftY + sy * x + cy * y, z),
      ];
      final points = <V3>[...corners];
      // The perspective projection of each clipped convex box face reaches
      // its extrema at a corner or an edge/near-plane intersection.
      for (var i = 0; i < 8; i++) {
        for (final bit in [1, 2, 4]) {
          final j = i ^ bit;
          if (j <= i) continue;
          final da = camera.depthOf(corners[i]) - camera.nearDepth;
          final db = camera.depthOf(corners[j]) - camera.nearDepth;
          if ((da >= 0) != (db >= 0)) {
            points.add(V3.lerp(corners[i], corners[j], da / (da - db)));
          }
        }
      }
      var left = double.infinity, top = double.infinity;
      var right = double.negativeInfinity, bottom = double.negativeInfinity;
      for (final point in points) {
        final projected = camera.project(point);
        if (projected == null) continue;
        final delta = projected.offset - camera.center;
        final x = (delta.dx * c - delta.dy * s) * cover;
        final y = (delta.dx * s + delta.dy * c) * cover;
        if (!x.isFinite || !y.isFinite) continue;
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
      }
      final bounds = Rect.fromLTRB(left, top, right, bottom);
      if (bounds.isFinite && !bounds.isEmpty) result.add(bounds);
    }
    return result;
  }
}
