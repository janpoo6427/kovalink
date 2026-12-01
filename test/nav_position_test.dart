import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'nav_cards_test.dart' as fixture;
import '../tool/screenshots/shot_support.dart';

void main() {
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
