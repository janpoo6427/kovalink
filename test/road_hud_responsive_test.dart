import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/models/road_scene.dart';
import '../tool/screenshots/shot_support.dart';
import 'nav_cards_test.dart' as fixture;

void main() {
  for (final entry in <Size, double>{
    Size(640, 288): 1.5,
    Size(320, 592): 1.75,
    Size(915, 364): 1.75,
    Size(412, 867): 2,
    Size(1200, 852): 2,
  }.entries) {
    for (final requested in [1.0, 1.5, 2.0, 3.0]) {
      test('available-space cap ${entry.key} requested $requested', () {
        final cap = homeTextScaleCap(entry.key);
        expect(cap, entry.value);
        final actual =
            TextScaler.linear(requested).clamp(maxScaleFactor: cap).scale(14) /
            14;
        expect(actual, requested < cap ? requested : cap);
        expect(actual, greaterThanOrEqualTo(1));
      });
    }
  }

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('SET and LIMIT identical painted typography scale $scale', (
      t,
    ) async {
      await loadReviewFonts();
      final scene = RoadScene.fromJson({
        ...fixture.frame(),
        'setSpeedMps': 16.67,
        'speedLimitKph': 120,
      });
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Row(
                children: [
                  SetSpeedSign(scene: scene, unit: SpeedUnit.kph),
                  const SpeedLimitSign(limitKph: 120, unit: SpeedUnit.kph),
                ],
              ),
            ),
          ),
        ),
      );
      final setNumber = find.descendant(
        of: find.byType(SetSpeedSign),
        matching: find.text('60'),
      );
      final limitNumber = find.descendant(
        of: find.byType(SpeedLimitSign),
        matching: find.text('120'),
      );
      expect(
        t.widget<Text>(setNumber).style,
        t.widget<Text>(limitNumber).style,
      );
      expect(
        t.widget<Text>(find.text('설정')).style,
        t.widget<Text>(find.text('제한속도')).style,
      );
      final setBox = t.renderObject<RenderBox>(setNumber);
      final limitBox = t.renderObject<RenderBox>(limitNumber);
      expect(
        setBox.getTransformTo(null).getMaxScaleOnAxis(),
        closeTo(limitBox.getTransformTo(null).getMaxScaleOnAxis(), .001),
      );
      expect(setBox.size.height, limitBox.size.height);
      expect(t.takeException(), isNull);
    });
  }
  for (final width in [284.0, 390.0, 620.0]) {
    testWidgets(
      'all long guidance wraps at width $width without scroll or text reduction',
      (t) async {
        await loadReviewFonts();
        final scene = RoadScene.fromJson(
          fixture.frame(
            navigation: {...fixture.v2, 'offRoute': true},
            tbt: {...fixture.turn, 'mainText': '역삼역 사거리에서 테헤란로 방면으로 좌회전하세요'},
          ),
        );
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: TbtCard(tbt: scene.tbt!, link: scene.navigation!),
                  ),
                ),
              ),
            ),
          ),
        );
        final card = find.byKey(const ValueKey('tbt-card'));
        final rect = t.getRect(card);
        expect(
          find.descendant(of: card, matching: find.byType(Scrollable)),
          findsNothing,
        );
        expect(
          find.descendant(of: card, matching: find.byType(FittedBox)),
          findsNothing,
        );
        for (final element
            in find
                .descendant(of: card, matching: find.byType(Text))
                .evaluate()) {
          final text = element.widget as Text;
          expect(text.overflow, isNot(TextOverflow.ellipsis));
          final bounds = t.getRect(find.byWidget(text));
          expect(bounds.top, greaterThanOrEqualTo(rect.top));
          expect(bounds.bottom, lessThanOrEqualTo(rect.bottom));
          expect(bounds.right, lessThanOrEqualTo(rect.right));
        }
        expect(find.text('TMAP 연결 · 0.3초 전 받음 · 경로 이탈'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
}
