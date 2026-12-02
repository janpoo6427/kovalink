import 'package:kovalink/src/models/vehicle_info.dart';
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
        featureIds: const [],
        vehicleInfo: VehicleInfoSnapshot.fromJson({
          'schemaVersion': 1,
          'selectedVehicleName': '예시 차량 · KIA_EV9',
          'vehicleSource': 'auto_fingerprint',
          'supportedFeatures': [
            {'id': 'lateral', 'name': '독립 조향 보조', 'state': 'supported'},
            {'id': 'longitudinal', 'name': '가감속 제어', 'state': 'supported'},
            {
              'id': 'autoLaneChange',
              'name': '방향지시등 연동 자동 차선 변경',
              'state': 'supported',
            },
          ],
          'models': {
            'running': 'local',
            'modelV2Fresh': true,
            'local': {'state': 'running', 'name': '예시 로컬 모델'},
            'big': {'state': 'not_loaded', 'name': null},
          },
        }),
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
    await t.drag(
      find.byKey(const ValueKey('vehicle-support-details')),
      const Offset(0, -340),
    );
    await t.pumpAndSettle();
    await saveBoundary(t, key, 'vehicle-info-details-lower');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
