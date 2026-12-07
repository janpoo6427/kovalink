import 'road_scene.dart';

/// Display-only cluster status on the actual ego boundaries, never the floor.
/// Unavailable/unknown/stale retains the received lane color. It is not a
/// clearance guarantee and never derives eligibility from turn signals.
abstract final class RoadLaneColor {
  static const availableArgb = 0xFFB8F5D0;
  static const changingArgb = 0xFF22D976;

  static int? overrideArgb(RoadScene scene, LaneLine line) {
    if (line.points.length < 2 || line.fade <= 0.01 || line.probability < 0.2) {
      return null;
    }
    final LaneChangeSide side;
    switch (line.index) {
      case 1:
        side = LaneChangeSide.left;
      case 2:
        side = LaneChangeSide.right;
      default:
        return null; // Do not guess identities of legacy/unindexed lanes.
    }
    if (scene.laneLines.where((l) => l.index == line.index).length != 1) {
      return null; // Ambiguous boundary identity.
    }
    if (scene.targetLaneSide == side) return changingArgb;
    return scene.laneChangeAvailable(side) == true ? availableArgb : null;
  }
}
