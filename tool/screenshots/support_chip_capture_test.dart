import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'shot_support.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';

void main() {
  testWidgets('cached showroom chip and details captures', (t) async {
    await loadReviewFonts();
    t.view.physicalSize = const Size(540, 960);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final gateway = GatewayController()..mode = GatewayMode.disconnected;
    addTearDown(gateway.dispose);
    final saved = ValueNotifier<VehicleSupportSnapshot?>(
      VehicleSupportSnapshot(
        featureIds: [
          'independentLateralControl',
          'openpilotLongitudinalApplied',
          'blindSpotMonitor',
        ],
        checkedAt: DateTime(2026, 12, 1, 9),
        identity: 'a' * 64,
      ),
    );
    addTearDown(saved.dispose);
    final key = GlobalKey();
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: RoadViewScreen(
              controller: gateway,
              vehicleSupport: saved,
              renderQuality: RenderQuality.saver,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await saveBoundary(t, key, 'support-chip-offline');
    await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
    await t.pumpAndSettle();
    await saveBoundary(t, key, 'support-chip-details');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
