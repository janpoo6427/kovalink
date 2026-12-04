import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import '../../test/settings_gateway_contract_test.dart' as fixture;
import '../../test/support/fake_kova_gateway.dart';
import 'shot_support.dart';

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('gateway choices and support guides scale $scale', (t) async {
      await loadReviewFonts();
      t.view.physicalSize = const Size(412, 915);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final raw = fixture.item('차선 변경', 0)
        ..['hiddenOptions'] = [
          {
            'value': 2,
            'guide': {'ko': '자동 차선 변경은 사각지대 감지(BSM)가 있는 차량에서 사용할 수 있어요.'},
          },
        ];
      final g = FakeKovaGateway(catalog: fixture.catalog([raw]));
      final c = fixture.controller(g);
      addTearDown(c.dispose);
      await c.connect('http://127.0.0.1:18082');
      final boundary = GlobalKey();
      Widget app(Widget child) => MaterialApp(
        theme: KovaTheme.light(),
        builder: (context, child) => RepaintBoundary(
          key: boundary,
          child: MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: SafeArea(child: SingleChildScrollView(child: child)),
        ),
      );
      await t.pumpWidget(
        app(
          KovaSettingTile(
            setting: c.document!.setting('차선 변경')!,
            document: c.document!,
            controller: c,
            detail: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await saveBoundary(t, boundary, 'choice-guide-$scale');
      await t.ensureVisible(find.byKey(const ValueKey('kova-choice-차선 변경')));
      await t.tap(find.byKey(const ValueKey('kova-choice-차선 변경')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('kova-option-차선 변경-2')), findsNothing);
      expect(t.takeException(), isNull);
      await saveBoundary(t, boundary, 'choice-sheet-$scale');
      // Modal uses navigator overlay, so the next capture uses its own root boundary.
      Navigator.of(
        t.element(find.byKey(const ValueKey('kova-option-차선 변경-1'))),
      ).pop();
      await t.pumpAndSettle();
      final info = VehicleInfoSnapshot.fromJson({
        'schemaVersion': 1,
        'supportedFeatures': [
          {
            'id': 'lane',
            'name': '차선 변경',
            'state': 'supported',
            'guide': {'ko': '자동 모드는 BSM 신호가 필요해요.'},
          },
          {
            'id': 'radar',
            'name': '차선 변경 속도 맞추기',
            'state': 'unsupported',
            'guide': {'ko': '이 차량은 레이더가 없어 지원하지 않습니다.'},
          },
          {
            'id': 'unknown',
            'name': '기타 기능',
            'state': 'unknown',
            'guide': {'en': 'Connect the vehicle to check support.'},
          },
        ],
      });
      await t.pumpWidget(
        app(
          ParkVehicleFeatures(
            snapshot: VehicleSupportSnapshot(
              featureIds: [],
              checkedAt: DateTime(2026, 12, 4),
              identity: 'a' * 64,
              vehicleInfo: info,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
      await t.pumpAndSettle();
      final target = find.text('이 차량은 레이더가 없어 지원하지 않습니다.');
      await t.scrollUntilVisible(
        target,
        150,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(t.takeException(), isNull);
      await saveBoundary(t, boundary, 'support-guide-$scale');
      await t.pumpWidget(const SizedBox());
    });
  }
}
