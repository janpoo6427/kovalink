import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

/// Display selection only: showroom does not imply the vehicle is parked.
/// Only a fresh explicit D selects the road, including D at zero speed.
abstract final class ParkShowroomPolicy {
  static const freshness = Duration(seconds: 3);

  static bool shouldShow({
    required RoadScene scene,
    required GatewayMode mode,
    required DateTime now,
    DateTime? lastTelemetryAt,
  }) {
    if (mode == GatewayMode.demo) return scene.gear != VehicleGear.drive;
    if (mode != GatewayMode.live || lastTelemetryAt == null) return true;
    final age = now.difference(lastTelemetryAt);
    return age.isNegative ||
        age >= freshness ||
        scene.gear != VehicleGear.drive;
  }
}
