import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/features/kovapilot_git/kovapilot_version_screen.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_support_controller.dart';
import 'package:kovalink/src/widgets/readable_width.dart';

/// Read-only information hub. Opening it performs no network requests; Git
/// and model actions retain their existing routes and authorization checks.
class KovaInfoScreen extends StatelessWidget {
  const KovaInfoScreen({
    required this.gateway,
    required this.kova,
    this.address,
    this.vehicleSupport,
    super.key,
  });
  final GatewayController gateway;
  final KovaParamsController kova;
  final String? address;
  final ValueListenable<VehicleSupportSnapshot?>? vehicleSupport;

  static Route<void> route({
    required GatewayController gateway,
    required KovaParamsController kova,
    String? address,
    ValueListenable<VehicleSupportSnapshot?>? vehicleSupport,
  }) => KovaPageRoute(
    name: KovaRoutes.kovapilotInfo,
    builder: (_) => KovaPage(
      title: 'Git·차량 정보',
      backTooltip: KovaRoutes.backToSettings,
      child: KovaInfoScreen(
        gateway: gateway,
        kova: kova,
        address: address,
        vehicleSupport: vehicleSupport,
      ),
    ),
  );

  ParkVehicleFeatures _supportPanel() => ParkVehicleFeatures(
    snapshot: vehicleSupport?.value,
    storageError: vehicleSupport is VehicleSupportController
        ? (vehicleSupport! as VehicleSupportController).storageError
        : null,
    document:
        vehicleSupport == null &&
            gateway.mode == GatewayMode.live &&
            kova.status == KovaLinkStatus.connected
        ? kova.document
        : null,
    runtimeScene: gateway.scene,
    liveDocument:
        vehicleSupport?.value == null ||
            vehicleSupport?.value?.identity == kova.connectionIdentity
        ? kova.document
        : null,
    liveFresh:
        gateway.mode == GatewayMode.live &&
        !gateway.telemetryStale &&
        gateway.scene.telemetryFresh &&
        gateway.lastTelemetryAt != null &&
        DateTime.now().difference(gateway.lastTelemetryAt!) <=
            const Duration(seconds: 1) &&
        kova.status == KovaLinkStatus.connected &&
        kova.lastReadAt != null &&
        DateTime.now().difference(kova.lastReadAt!) <=
            const Duration(seconds: 6),
    liveUpdates: Listenable.merge([gateway, kova, ?vehicleSupport]),
    currentPanel: _supportPanel,
    telemetryUnavailable:
        gateway.mode == GatewayMode.live && gateway.telemetryStale,
    connected: gateway.mode == GatewayMode.live,
    demo: gateway.mode == GatewayMode.demo,
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([gateway, kova, ?vehicleSupport]),
    builder: (context, _) {
      final saved = vehicleSupport?.value;
      return ReadableListView(
        children: [
          KovapilotVersionEntry(
            endpoint: kova.endpoint ?? address,
            sessionFor: kova.sessionFor,
          ),
          const SizedBox(height: 16),
          _supportPanel(),
          if (saved != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('마지막 확인: ${saved.checkedAt.toLocal()} · 저장된 정보'),
            ),
        ],
      );
    },
  );
}
