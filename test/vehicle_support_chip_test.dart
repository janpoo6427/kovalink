import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

VehicleSupportSnapshot snapshot(List<String> ids) => VehicleSupportSnapshot(
  featureIds: ids,
  checkedAt: DateTime(2026, 12, 1, 9),
  identity: 'a' * 64,
);
void main() {
  testWidgets('landscape showroom chip stays tappable beside orbit area', (
    t,
  ) async {
    t.view.physicalSize = const Size(640, 360);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final gateway = GatewayController()..mode = GatewayMode.disconnected;
    final cache = ValueNotifier<VehicleSupportSnapshot?>(
      snapshot(vehicleSupportNames.keys.toList()),
    );
    addTearDown(gateway.dispose);
    addTearDown(cache.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: RoadViewScreen(
          controller: gateway,
          vehicleSupport: cache,
          gpuSurfaceBuilder: (_, r) => const SizedBox(),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
    await t.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('vehicle-support-details')),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'offline showroom chip opens cached details and observes refresh',
    (t) async {
      final gateway = GatewayController()..mode = GatewayMode.disconnected;
      final cache = ValueNotifier<VehicleSupportSnapshot?>(
        snapshot(['independentLateralControl', 'blindSpotMonitor']),
      );
      addTearDown(gateway.dispose);
      addTearDown(cache.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            controller: gateway,
            vehicleSupport: cache,
            gpuSurfaceBuilder: (_, r) => const SizedBox(),
          ),
        ),
      );
      await t.pump();
      expect(find.text('차량 지원 기능(2)'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('독립 조향 보조'),
        150,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('독립 조향 보조'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('방향지시등 연동 자동 차선 변경'),
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('방향지시등 연동 자동 차선 변경'), findsOneWidget);
      // Timestamp remains part of the scrollable detail header.
      await t.scrollUntilVisible(
        find.text('닫기'),
        150,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.tap(find.text('닫기'));
      await t.pumpAndSettle();
      cache.value = snapshot([]);
      await t.pump();
      expect(find.text('차량 지원 기능(0)'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.textContaining('마지막 연결에서 확인된 지원 기능'),
        150,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.textContaining('마지막 연결에서 확인된 지원 기능'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('unknown chip is not evidence of unsupported vehicle', (t) async {
    await t.pumpWidget(
      const MaterialApp(home: Scaffold(body: ParkVehicleFeatures())),
    );
    expect(find.text('차량 지원 기능(0)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.textContaining('0이어도 미지원이라는 뜻은 아닙니다'),
      120,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('vehicle-support-details')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.textContaining('0이어도 미지원이라는 뜻은 아닙니다'), findsOneWidget);
  });
  testWidgets('small landscape chip and long feature sheet stay scrollable', (
    t,
  ) async {
    t.view.physicalSize = const Size(640, 360);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(640, 360),
            textScaler: TextScaler.linear(1.3),
          ),
          child: Scaffold(
            body: ParkVehicleFeatures(
              snapshot: snapshot(vehicleSupportNames.keys.toList()),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
    await t.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('vehicle-support-details')),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });
}
