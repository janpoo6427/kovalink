import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'shot_support.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';

void main() {
  for (final size in [
    const Size(412, 915),
    const Size(320, 640),
    const Size(915, 412),
  ]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('showroom design $size scale $scale', (t) async {
        await loadReviewFonts();
        t.view.physicalSize = size;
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
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  padding: const EdgeInsets.only(top: 24, bottom: 24),
                ),
                child: child!,
              ),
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
        await saveBoundary(
          t,
          key,
          'showroom-${size.width.toInt()}-${size.height.toInt()}-$scale',
        );
        final car = t.getRect(find.byKey(const ValueKey('park-orbit-gesture')));
        final panel = t.getRect(
          find.byKey(const PageStorageKey('showroom-summary-scroll')),
        );
        expect(
          car.overlaps(panel),
          isFalse,
          reason: 'vehicle orbit and summary must not compete',
        );
        final scrollFinder = find.byKey(
          const PageStorageKey('showroom-summary-scroll'),
        );
        final scroll = t
            .widget<SingleChildScrollView>(scrollFinder)
            .controller!;
        if (scroll.position.maxScrollExtent > 0) {
          await t.drag(scrollFinder, const Offset(0, -200));
          await t.pumpAndSettle();
          expect(scroll.offset, greaterThan(0));
          scroll.jumpTo(scroll.position.maxScrollExtent);
          await t.pump();
          await saveBoundary(
            t,
            key,
            'showroom-scrolled-${size.width.toInt()}-${size.height.toInt()}-$scale',
          );
        }
        await t.tapAt(panel.topCenter + const Offset(0, 24));
        await t.pumpAndSettle();

        await t.drag(
          find.byKey(const ValueKey('vehicle-support-details')),
          const Offset(0, -340),
        );
        await t.pumpAndSettle();

        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
