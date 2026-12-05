import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'cluster_lane_change_test.dart' as fixture;

void main() {
  for (final width in [200.0, 300.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'readable status independent of unchanged blinkers $width $scale',
        (t) async {
          final s = fixture.scene(
            cluster: {
              ...fixture.state(left: true),
              'leftAvailable': true,
              'rightAvailable': false,
            },
          );
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: Center(
                    child: SizedBox(
                      width: width,
                      height: 44,
                      child: SignalPill(scene: s, compact: true),
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(find.text('좌 변경 중 · 우 미충족 · 안전 보장 아님'), findsOneWidget);
          expect(find.byTooltip(LaneChangeStatusLabel.help), findsOneWidget);
          final left = t.widget<Icon>(
            find.byKey(const ValueKey('blinker-left')),
          );
          final right = t.widget<Icon>(
            find.byKey(const ValueKey('blinker-right')),
          );
          expect(left.color, const Color(0xFF98A8A0));
          expect(right.color, const Color(0xFF4ADE80));
          expect(t.takeException(), isNull);
        },
      );
    }
  }
  testWidgets('old and unavailable frame have no fabricated status', (t) async {
    for (final s in [fixture.scene(), RoadScene.unavailable]) {
      await t.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 300,
            height: 44,
            child: SignalPill(scene: s, compact: true),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('lane-change-system-status')),
        findsNothing,
      );
    }
  });
}
