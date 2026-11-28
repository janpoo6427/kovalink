import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

/// Display-only: never infer Park from zero speed, standby or a lost link.
abstract final class ParkShowroomPolicy {
  static const freshness = Duration(seconds: 3);

  static bool shouldShow({
    required RoadScene scene,
    required GatewayMode mode,
    required DateTime now,
    DateTime? lastTelemetryAt,
  }) {
    if (scene.gear != VehicleGear.park ||
        !scene.speedMps.isFinite ||
        scene.speedMps.abs() > 0.1) {
      return false;
    }
    if (mode == GatewayMode.demo) return true;
    if (mode != GatewayMode.live || lastTelemetryAt == null) return false;
    final age = now.difference(lastTelemetryAt);
    return !age.isNegative && age < freshness;
  }
}
