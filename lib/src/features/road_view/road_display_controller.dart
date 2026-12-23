import 'dart:async';
import 'package:kovalink/src/services/bev_feed.dart';
import 'package:flutter/foundation.dart';
import 'package:kovalink/src/features/road_view/park_showroom_policy.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

/// Presentation only: never writes vehicle state or invents telemetry.
/// Manual selection lasts for this screen session; null follows automatic policy.
class RoadDisplayController extends ChangeNotifier {
  RoadDisplayController(this.gateway, {this.bev}) {
    bev?.addListener(_sync);
    gateway.addListener(_sync);
    _sync();
  }
  final GatewayController gateway;
  final BevFeed? bev;
  Timer? _freshnessTimer;
  DateTime? _expiredTelemetry;
  bool? _manualShowroom;
  bool _automaticShowroom = true;
  bool get automaticShowroom => _automaticShowroom;
  bool? get manualShowroom => _manualShowroom;
  bool get showroom => _manualShowroom ?? _automaticShowroom;

  void toggle() => selectShowroom(!showroom);
  void selectShowroom(bool? value) {
    if (_manualShowroom == value) return;
    _manualShowroom = value;
    notifyListeners();
  }

  /// A parent widget may replace fields and rebuild without a gateway event.
  /// Refresh silently during that build; normal gateway events notify listeners.
  void refresh() => _sync(notify: false);

  void _sync({bool notify = true}) {
    final previous = _automaticShowroom;
    _automaticShowroom =
        (gateway.mode == GatewayMode.live &&
            (gateway.telemetryStale ||
                gateway.lastTelemetryAt == _expiredTelemetry)) ||
        ParkShowroomPolicy.shouldShow(
          scene: gateway.scene,
          mode: gateway.mode,
          now: DateTime.now(),
          lastTelemetryAt: gateway.lastTelemetryAt,
        );
    if (bev?.phase == BevPhase.live) _automaticShowroom = bev!.parked;
    _freshnessTimer?.cancel();
    _freshnessTimer = null;
    if (gateway.mode == GatewayMode.live &&
        !gateway.telemetryStale &&
        gateway.lastTelemetryAt != null &&
        gateway.lastTelemetryAt != _expiredTelemetry) {
      final received = gateway.lastTelemetryAt!;
      final remaining =
          ParkShowroomPolicy.freshness - DateTime.now().difference(received);
      _freshnessTimer = Timer(
        remaining.isNegative ? Duration.zero : remaining,
        () {
          _expiredTelemetry = received;
          _sync();
        },
      );
    }
    if (notify && previous != _automaticShowroom) notifyListeners();
  }

  @override
  void dispose() {
    gateway.removeListener(_sync);
    bev?.removeListener(_sync);
    _freshnessTimer?.cancel();
    super.dispose();
  }
}
