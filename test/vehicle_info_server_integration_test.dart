import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/services/vehicle_support_controller.dart';
import 'vehicle_info_test.dart' show Rig;

void main() {
  const scenarios = {
    '2_big_running': [
      'driving_tinygrad.pkl@3ff6b82bcd83 · 로드됨 · 실행 아님',
      'big_driving_tinygrad.pkl@e62c2ae933bd · 실행 중',
    ],
    '4_big_failed_local_running': [
      'driving_tinygrad.pkl@3ff6b82bcd83 · 실행 중',
      '실행 실패',
    ],
    '5_pid_start_time_changed': ['확인 안 됨', '확인 안 됨'],
    '6_modelv2_stale': ['확인 안 됨', '확인 안 됨'],
    '7_offroad': ['미실행', '미실행'],
  };
  for (final entry in scenarios.entries) {
    testWidgets(
      'server d8fad444b ${entry.key}: receive, persist, restart, display',
      (t) async {
        final raw = jsonDecode(
          File(
            'test/fixtures/vehicle_info_server/${entry.key}.json',
          ).readAsStringSync(),
        );
        late Rig rig;
        addTearDown(() => rig.dispose());

        // Execute the real params-client -> connection binding -> cache path.
        await t.runAsync(() async {
          rig = Rig();
          rig.server.info = raw;
          await rig.connect();
        });
        expect(rig.server.infoGets, 1);
        final snapshot = rig.cache.value!;
        expect(snapshot.features, hasLength(17));
        expect(snapshot.features, contains('항시 조향'));
        expect(snapshot.features, isNot(contains('자동 방향지시등')));
        expect(snapshot.vehicleInfo!.selectedVehicleName, 'HYUNDAI_IONIQ_9');
        expect(snapshot.vehicleInfo!.localModel.displayText, entry.value[0]);
        expect(snapshot.vehicleInfo!.bigModel.displayText, entry.value[1]);
        late Directory root;
        late VehicleSupportController restarted;
        await t.runAsync(() async {
          root = await Directory.systemTemp.createTemp(
            'vehicle-info-integration-',
          );
          final store = FileVehicleSupportStore(() async => root);
          await store.write(snapshot.toJson());
          restarted = VehicleSupportController(store: store);
          await restarted.load();
        });
        addTearDown(() async {
          restarted.dispose();
          await root.delete(recursive: true);
        });
        expect(restarted.value!.toJson(), snapshot.toJson());
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ParkVehicleFeatures(snapshot: restarted.value),
            ),
          ),
        );
        expect(find.text('차량 지원 기능(17)'), findsOneWidget);
        expect(find.text('콤마 미연결'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
        await t.pumpAndSettle();
        final scroll = find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first;
        await t.scrollUntilVisible(
          find.descendant(
            of: find.byKey(const ValueKey('vehicle-support-details')),
            matching: find.text('HYUNDAI_IONIQ_9'),
          ),
          90,
          scrollable: scroll,
        );
        expect(find.text('인식된 차량'), findsOneWidget);
        for (final text in entry.value.toSet()) {
          await t.scrollUntilVisible(
            find.text(text).first,
            70,
            scrollable: scroll,
          );
          expect(find.text(text), findsWidgets);
        }
        await t.scrollUntilVisible(find.text('항시 조향'), 80, scrollable: scroll);
        await t.scrollUntilVisible(
          find.text('자동 방향지시등'),
          80,
          scrollable: scroll,
        );
        expect(find.text('자동 방향지시등'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
