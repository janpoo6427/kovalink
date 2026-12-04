import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';

KovaParamsDocument fixture(
  List<Map<String, Object>> conditions, {
  bool hidden = false,
  bool value = false,
}) => KovaParamsDocument.fromJson({
  'schemaVersion': 1,
  'revision': 1,
  'defaultLocale': 'ko',
  'groups': [
    {'id': 'test', 'title': 'test'},
  ],
  'settings': [
    {
      'key': 'test.feature',
      'groupId': 'test',
      'title': '사용자 설정',
      'type': 'boolean',
      'value': value,
      'hidden': hidden,
      'availability': 'available',
      'dependencies': conditions,
    },
  ],
});
Map<String, Object> state(String id, String value) => {
  'condition': id,
  'state': value,
  'title': id,
};
void main() {
  test('settings conditions never establish vehicle support', () {
    for (final value in [false, true]) {
      for (final longitudinal in ['met', 'unmet', 'pendingRestart']) {
        final doc = fixture([
          state('openpilotLongitudinalApplied', longitudinal),
          state('blindSpotMonitor', 'met'),
          state('independentLateralControl', 'met'),
          state('blinkerOutput', 'met'),
        ], value: value);
        expect(supportedParkFeatures(doc), isEmpty);
      }
    }
  });
  test(
    'unknown unsupported conflicts hidden or mere setting availability not shown',
    () {
      expect(supportedParkFeatures(null), isEmpty);
      expect(supportedParkFeatures(fixture([])), isEmpty);
      expect(
        supportedParkFeatures(
          fixture([state('blindSpotMonitor', 'met')], hidden: true),
        ),
        isEmpty,
      );
      for (final s in ['unknown', 'unsupported', 'unmet', 'pendingRestart']) {
        expect(
          supportedParkFeatures(fixture([state('blindSpotMonitor', s)])),
          isEmpty,
        );
      }
      expect(
        supportedParkFeatures(
          fixture([
            state('blindSpotMonitor', 'met'),
            state('blindSpotMonitor', 'unsupported'),
          ]),
        ),
        isEmpty,
      );
      expect(
        supportedParkFeatures(
          fixture([state('unknownFutureCondition', 'met')]),
        ),
        isEmpty,
      );
    },
  );
  testWidgets(
    'read-only support list replaces showroom title and instruction',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ParkVehicleFeatures(
              snapshot: VehicleSupportSnapshot(
                featureIds: const [],
                checkedAt: DateTime(2026),
                identity: 'a' * 64,
                vehicleInfo: VehicleInfoSnapshot.fromJson({
                  'schemaVersion': 1,
                  'supportedFeatures': [
                    {
                      'id': 'lane',
                      'name': '방향지시등 연동 자동 차선 변경',
                      'state': 'supported',
                    },
                    {'id': 'long', 'name': '가감속 제어', 'state': 'supported'},
                  ],
                }),
              ),
            ),
          ),
        ),
      );
      expect(find.text('차량 지원 기능(2)'), findsOneWidget);
      expect(find.text('방향지시등 연동 자동 차선 변경'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('vehicle-support-chip')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('vehicle-support-details')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('방향지시등 연동 자동 차선 변경'),
        150,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('방향지시등 연동 자동 차선 변경'), findsOneWidget);
      // Each row now includes support state and guide; scroll to the second
      // row rather than assuming it is built in the first row's viewport.
      await tester.scrollUntilVisible(
        find.text('가감속 제어'),
        100,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('가감속 제어'), findsOneWidget);
      expect(find.text('쇼룸'), findsNothing);
      expect(find.textContaining('D로 전환'), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(Slider), findsNothing);
      await tester.scrollUntilVisible(
        find.text('닫기'),
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('닫기'), findsOneWidget);
      expect(find.text('사용 중'), findsNothing);
      expect(find.text('레이더 트랙'), findsNothing);
    },
  );
  testWidgets('no fictional demo support', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ParkVehicleFeatures(document: null, demo: true)),
      ),
    );
    expect(find.text('차량 연결 후 자동으로 표시됩니다'), findsOneWidget);
    expect(find.text('방향지시등 연동 자동 차선 변경'), findsNothing);
  });
}
