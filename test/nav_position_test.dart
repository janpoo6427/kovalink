import "dart:math" as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'nav_cards_test.dart' as fixture;
import '../tool/screenshots/shot_support.dart';

void main() {
  test(
    "navigation lifts 20px when sky permits without sacrificing safe bounds",
    () {
      var fullLifts = 0;
      var constrained = 0;
      for (final size in const [
        Size(320, 640),
        Size(412, 891),
        Size(640, 336),
        Size(915, 388),
        Size(1200, 876),
      ]) {
        for (final scale in [1.0, 1.5, 2.0]) {
          for (final numbers in [true, false]) {
            final layout = HudLayout(
              size,
              compact: size.width < 680,
              showNumbers: numbers,
              bottomInset: 34,
              roadHorizonY: size.height * .44,
              textScale: scale,
            );
            // Explicit pre-change anchor: comparing only with the current
            // getter would silently allow the requested lift to disappear.
            final top = math.max(
              layout.signalRow.bottom + HudLayout.gap,
              numbers
                  ? math.max(
                          HudLayout.speedTop + 64 + 5 + 18 * scale,
                          layout.limitTop + 69 + 28 * scale,
                        ) +
                        HudLayout.gap
                  : HudLayout.margin,
            );
            final floor = size.height - 34 - HudLayout.buttonsClear;
            final horizonBottom = size.height * .44 - HudLayout.gap;
            final minimumBottom = top + 152 * scale;
            final before = math.min(
              floor,
              math.max(minimumBottom, horizonBottom),
            );
            final expected = math.min(
              floor,
              math.max(minimumBottom, horizonBottom - 20),
            );
            final area = layout.navigationArea;
            expect(area.bottom, closeTo(expected, .001));
            expect(before - area.bottom, inInclusiveRange(0.0, 20.0001));
            expect(area.bottom, lessThanOrEqualTo(floor));
            expect(
              area.top,
              greaterThanOrEqualTo(layout.signalRow.bottom + HudLayout.gap),
            );
            expect(area.width, greaterThan(0));
            expect(area.height, greaterThanOrEqualTo(0));
            if (horizonBottom - 20 >= minimumBottom && horizonBottom <= floor) {
              fullLifts++;
              expect(before - area.bottom, closeTo(20, .001));
            } else {
              constrained++;
            }
          }
        }
      }
      expect(fullLifts, greaterThan(0));
      expect(constrained, greaterThan(0));
    },
  );

  for (final size in [
    const Size(320, 640),
    const Size(412, 891),
    const Size(640, 336),
    const Size(915, 388),
    const Size(1200, 876),
  ]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      for (final numbers in [true, false]) {
        testWidgets('navigation upper-right $size scale $scale HUD $numbers', (
          t,
        ) async {
          await loadReviewFonts();
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final scene = RoadScene.fromJson(
            fixture.frame(navigation: fixture.v2, tbt: fixture.turn),
          );
          Future<void> pump(RoadScene value) async {
            await t.pumpWidget(
              MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(scale),
                    padding: const EdgeInsets.only(bottom: 34),
                  ),
                  child: Scaffold(
                    body: DriveHud(
                      scene: value,
                      compact: size.width < 680,
                      showNumbers: numbers,
                      roadHorizonY: size.height * .44,
                    ),
                  ),
                ),
              ),
            );
            await t.pump();
          }

          await pump(scene);
          final viewport = find.byKey(const ValueKey('navigation-card-scroll'));
          final rect = t.getRect(viewport);
          final layout = HudLayout(
            size,
            compact: size.width < 680,
            showNumbers: numbers,
            bottomInset: 34,
            roadHorizonY: size.height * .44,
            textScale: scale,
          );
          expect(rect.right, closeTo(size.width - HudLayout.margin, .01));
          expect(
            rect.top,
            greaterThanOrEqualTo(layout.signalRow.bottom + HudLayout.gap),
          );
          expect(
            rect.bottom,
            lessThanOrEqualTo(size.height - 34 - HudLayout.buttonsClear),
          );
          expect(
            rect.bottom,
            lessThanOrEqualTo(layout.navigationArea.bottom + .01),
          );
          // Align.bottomRight must use the lifted lower edge in the widget
          // too, not merely expose the corrected arithmetic in HudLayout.
          expect(rect.bottom, closeTo(layout.navigationArea.bottom, .01));
          expect(t.takeException(), isNull);
          await pump(RoadScene.fromJson(fixture.frame()));
          expect(find.byKey(const ValueKey('tbt-unavailable')), findsOneWidget);
          expect(t.takeException(), isNull);
          await t.pump(const Duration(milliseconds: 501));
          expect(find.byKey(const ValueKey('tbt-unavailable')), findsNothing);
          await pump(scene);
          expect(find.byKey(const ValueKey('tbt-card')), findsOneWidget);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
