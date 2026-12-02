import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';

void main() {
  testWidgets(
    'final API recognized vehicle and runtime states stay distinct offline',
    (t) async {
      final info = VehicleInfoSnapshot.fromJson({
        'schemaVersion': 1,
        'selectedVehicleName': 'KIA_EV9',
        'vehicleSource': 'last_route',
        'supportedFeatures': [
          {
            'id': 'test.supported',
            'name': '예시 지원 기능',
            'state': 'supported',
            'reason': null,
          },
          {
            'id': 'test.unsupported',
            'name': '미지원 기능',
            'state': 'unsupported',
            'reason': null,
          },
        ],
        'models': {
          'running': 'local',
          'modelV2Fresh': true,
          'local': {'name': 'runtime-model@abcdef', 'state': 'running'},
          'big': {'name': null, 'state': 'failed'},
        },
      });
      final snap = VehicleSupportSnapshot(
        featureIds: const [],
        checkedAt: DateTime(2026, 12, 1),
        identity: 'a' * 64,
        vehicleInfo: info,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ParkVehicleFeatures(snapshot: snap)),
        ),
      );
      expect(find.text('차량 지원 기능(1)'), findsOneWidget);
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
          matching: find.text('KIA_EV9'),
        ),
        100,
        scrollable: scroll,
      );
      expect(find.text('인식된 차량'), findsOneWidget);
      expect(find.text('마지막 주행에서 인식한 차량'), findsWidgets);
      await t.scrollUntilVisible(
        find.text('runtime-model@abcdef · 실행 중'),
        100,
        scrollable: scroll,
      );
      expect(find.text('runtime-model@abcdef · 실행 중'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('예시 지원 기능'),
        100,
        scrollable: scroll,
      );
      expect(find.text('미지원 기능'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
}
