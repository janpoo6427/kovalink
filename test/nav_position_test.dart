import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'nav_cards_test.dart' as fixture;
import '../tool/screenshots/shot_support.dart';

void main() {
  test('navigation reserves measured content instead of a 44px viewport', () {
    final layout = HudLayout(
      const Size(320, 640),
      compact: true,
      showNumbers: true,
      navigationSize: const Size(284, 160),
    );
    expect(layout.navigationArea.height, 160);
    expect(
      layout.navigationArea.top,
      greaterThanOrEqualTo(layout.signalRow.bottom + HudLayout.gap),
    );
    expect(layout.navigationArea.right, 304);
  });

  for (final size in [
    const Size(320, 640),
    const Size(412, 891),
    const Size(640, 336),
    const Size(915, 388),
    const Size(1200, 876),
  ]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      for (final numbers in [true, false]) {
        testWidgets(
          'navigation below indicators $size scale $scale HUD $numbers',
          (t) async {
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
            final viewport = find.byKey(const ValueKey('tbt-card'));
            final rect = t.getRect(viewport);
            expect(rect.right, closeTo(size.width - HudLayout.margin, .01));
            expect(rect.top, greaterThanOrEqualTo(0));
            expect(rect.overlaps(t.getRect(find.byType(SignalPill))), isFalse);
            if (size.width <= size.height) {
              expect(
                rect.top,
                closeTo(
                  t.getRect(find.byType(SignalPill)).bottom + HudLayout.gap,
                  .01,
                ),
              );
              expect(
                rect.width,
                closeTo(size.width - 2 * HudLayout.margin, .01),
              );
            } else if (HudLayout.isShort(size)) {
              final signal = t.getRect(find.byType(SignalPill));
              expect(
                rect.left,
                greaterThanOrEqualTo(signal.right + HudLayout.gap),
              );
              expect(rect.top, signal.top);
            } else {
              expect(rect.left, greaterThan(size.width * .45));
            }
            expect(
              rect.bottom,
              lessThanOrEqualTo(
                size.height -
                    34 -
                    (size.width > size.height
                        ? HudLayout.gap
                        : HudLayout.buttonsClear),
              ),
            );
            expect(
              find.descendant(of: viewport, matching: find.byType(Scrollable)),
              findsNothing,
            );
            for (final text in ['역삼역 좌회전', 'TMAP 연결 · 0.3초 전 받음']) {
              final bounds = t.getRect(find.text(text));
              expect(bounds.top, greaterThanOrEqualTo(rect.top));
              expect(bounds.bottom, lessThanOrEqualTo(rect.bottom));
            }
            expect(t.takeException(), isNull);
            await pump(RoadScene.fromJson(fixture.frame()));
            expect(
              find.byKey(const ValueKey('tbt-unavailable')),
              findsOneWidget,
            );
            expect(t.takeException(), isNull);
            await t.pump(const Duration(milliseconds: 501));
            expect(find.byKey(const ValueKey('tbt-unavailable')), findsNothing);
            await pump(scene);
            expect(find.byKey(const ValueKey('tbt-card')), findsOneWidget);
            expect(t.takeException(), isNull);
            await t.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }
}
