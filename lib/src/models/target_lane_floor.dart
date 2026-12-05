import 'dart:math' as math;
import 'road_scene.dart';

/// Adjacent-lane floor in the app's left-positive frame. Both renderers use
/// these same bounds; absent/ambiguous boundaries produce no colored floor.
class TargetLaneFloor {
  const TargetLaneFloor(
    this.left,
    this.right,
    this.start,
    this.end,
    this.side,
    this.changing,
    this.available,
  );
  final LaneChangeSide side;
  final bool changing;
  final bool? available;
  final LaneLine left;
  final LaneLine right;
  final double start;
  final double end;
  int get argb => changing ? 0xFF22D976 : 0xFFB8F5D0;
  double get opacity => changing ? 0.46 : 0.14;

  static Iterable<TargetLaneFloor> forScene(RoadScene scene) sync* {
    for (final side in LaneChangeSide.values) {
      final floor = fromScene(scene, side: side);
      if (floor != null) yield floor;
    }
  }

  double leftAt(double x) => RoadScene.interpolateLeft(left.points, x) - 0.16;
  double rightAt(double x) => RoadScene.interpolateLeft(right.points, x) + 0.16;

  static TargetLaneFloor? fromScene(RoadScene scene, {LaneChangeSide? side}) {
    side ??= scene.targetLaneSide;
    if (side == null) return null;
    final changing = scene.targetLaneSide == side;
    final available = scene.laneChangeAvailable(side);
    if (!changing && available != true) return null;
    final lines = scene.laneLines
        .where(
          (l) => l.points.length >= 2 && l.fade > 0.01 && l.probability >= 0.2,
        )
        .toList();
    LaneLine? left, right;
    if (lines.any((l) => l.index != null)) {
      final li = side == LaneChangeSide.left ? 0 : 2;
      final ri = li + 1;
      final ls = lines.where((l) => l.index == li).toList();
      final rs = lines.where((l) => l.index == ri).toList();
      if (ls.length != 1 || rs.length != 1) return null;
      left = ls.single;
      right = rs.single;
    } else {
      // Legacy/demo unindexed boundaries: find the two on the requested
      // side of the vehicle, not the two nearest the changing planned path.
      final candidates =
          lines.where((l) {
            final y = RoadScene.interpolateLeft(l.points, 0);
            return side == LaneChangeSide.left ? y > 0 : y < 0;
          }).toList()..sort(
            (a, b) => RoadScene.interpolateLeft(
              a.points,
              0,
            ).abs().compareTo(RoadScene.interpolateLeft(b.points, 0).abs()),
          );
      if (candidates.length < 2) return null;
      left = candidates[side == LaneChangeSide.left ? 1 : 0];
      right = candidates[side == LaneChangeSide.left ? 0 : 1];
    }
    final start = math.max(
      0.0,
      math.max(
        left.points.first.forwardMeters,
        right.points.first.forwardMeters,
      ),
    );
    final end = math.min(
      left.points.last.forwardMeters,
      right.points.last.forwardMeters,
    );
    if (end <= start + 1) return null;
    final floor = TargetLaneFloor(
      left,
      right,
      start,
      end,
      side,
      changing,
      available,
    );
    // Reject crossed or implausible bounds at every point and sampled span.
    final xs = <double>[
      start,
      end,
      ...left.points.map((p) => p.forwardMeters),
      ...right.points.map((p) => p.forwardMeters),
      for (var x = start; x < end; x += 2) x,
    ];
    for (final x in xs.where((x) => x >= start && x <= end)) {
      final width = floor.leftAt(x) - floor.rightAt(x);
      if (!width.isFinite || width < 1 || width > 6) return null;
    }
    return floor;
  }
}
