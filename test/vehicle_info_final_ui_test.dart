import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';

void main() {
  testWidgets(
    'zero supported count still lists unsupported and unknown with guides',
    (t) async {
      final info = VehicleInfoSnapshot.fromJson({
        'schemaVersion': 1,
        'supportedFeatures': [
          {
            'id': 'no',
            'name': '미지원 항목',
            'state': 'unsupported',
            'guide': {'ko': '차량 조건 미충족'},
          },
          {
            'id': 'unknown',
            'name': '미확인 항목',
            'state': 'unknown',
            'guide': {'en': 'Vehicle not recognized'},
          },
        ],
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ParkVehicleFeatures(
              snapshot: VehicleSupportSnapshot(
                featureIds: const [],
                checkedAt: DateTime(2026),
                identity: 'a' * 64,
                vehicleInfo: info,
              ),
            ),
          ),
        ),
      );
      expect(find.text('차량 지원 기능(0)'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
      await t.pumpAndSettle();
      final scroll = find
          .descendant(
            of: find.byKey(const ValueKey('vehicle-support-details')),
            matching: find.byType(Scrollable),
          )
          .first;
      await t.scrollUntilVisible(
        find.text('차량 조건 미충족'),
        100,
        scrollable: scroll,
      );
      expect(find.text('미지원 항목'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('Vehicle not recognized'),
        100,
        scrollable: scroll,
      );
      expect(find.text('미확인 항목'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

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
            'guide': {'ko': '이 차량에는 필요한 센서가 없습니다', 'en': 'Missing sensor'},
          },
          {
            'id': 'test.unknown',
            'name': '미확인 기능',
            'state': 'unknown',
            'guide': {'en': 'Connect the vehicle'},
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
      await t.scrollUntilVisible(
        find.text('이 차량에는 필요한 센서가 없습니다'),
        100,
        scrollable: scroll,
      );
      expect(find.text('미지원 기능'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('Connect the vehicle'),
        100,
        scrollable: scroll,
      );
      expect(find.text('미확인 기능'), findsOneWidget);
      expect(find.text('지원 여부 확인 불가'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
