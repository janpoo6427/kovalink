import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/vehicle_info_details.dart';

void main() {
  testWidgets(
    'selected car and actually reported model states remain distinct',
    (t) async {
      await t.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: VehicleInfoDetails(
                selectedVehicleName: '예시 차량',
                localModelText: '실제 로컬 모델 · 실행 중',
                bigModelText: '미실행',
              ),
            ),
          ),
        ),
      );
      expect(find.text('예시 차량'), findsOneWidget);
      expect(find.text('실제 로컬 모델 · 실행 중'), findsOneWidget);
      expect(find.text('미실행'), findsOneWidget);
      expect(find.textContaining('마지막 연결 때 확인한 모델 정보'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
    },
  );
  testWidgets('missing values never invent runtime names', (t) async {
    await t.pumpWidget(
      const MaterialApp(home: Scaffold(body: VehicleInfoDetails())),
    );
    expect(find.text('확인 안 됨'), findsNWidgets(3));
  });
  testWidgets('long reported names wrap with large accessibility text', (
    t,
  ) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 640),
            textScaler: TextScaler.linear(1.5),
          ),
          child: Scaffold(
            body: SingleChildScrollView(
              child: VehicleInfoDetails(
                selectedVehicleName: '아주 긴 차량 이름 ' * 8,
                localModelText: '실행 모델 이름 ' * 12,
                bigModelText: '확인 안 됨',
              ),
            ),
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
  });
}
