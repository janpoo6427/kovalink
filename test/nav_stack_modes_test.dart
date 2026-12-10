import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/models/road_scene.dart';
import '../tool/screenshots/shot_support.dart';
import 'nav_cards_test.dart' as fixture;

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(412, 891),
    const Size(640, 336),
    const Size(915, 388),
    const Size(1200, 876),
  ]) {
    for (final numbers in [true, false]) {
      for (final lanes in [true, false]) {
        testWidgets('upper nav $size requested 3 HUD=$numbers lanes=$lanes', (
          t,
        ) async {
          await loadReviewFonts();
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final scene = RoadScene.fromJson({
            ...fixture.frame(navigation: fixture.v2, tbt: fixture.turn),
            'laneGuidance': [
              {
                'directions': ['left'],
                'recommended': true,
              },
              {
                'directions': ['straight'],
                'recommended': false,
              },
            ],
          });
          await t.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(
                    3,
                  ).clamp(maxScaleFactor: homeTextScaleCap(size)),
                ),
                child: Scaffold(
                  body: DriveHud(
                    scene: scene,
                    compact: size.width < 680,
                    lowHeightRail: size == const Size(640, 336),
                    bottomControlsReserved: true,
                    showNumbers: numbers,
                    projectedEgo: lanes
                        ? const Rect.fromLTWH(100, 500, 30, 40)
                        : null,
                  ),
                ),
              ),
            ),
          );
          final nav = t.getRect(find.byKey(const ValueKey('tbt-card')));
          final signal = t.getRect(find.byType(SignalPill));
          if (HudLayout.isShort(size)) {
            expect(
              nav.left,
              greaterThanOrEqualTo(signal.right + HudLayout.gap),
            );
            expect(nav.top, signal.top);
          } else {
            expect(
              nav.top,
              greaterThanOrEqualTo(
                t.getRect(find.byType(SignalPill)).bottom + 8,
              ),
            );
          }
          final lane = find.byKey(const ValueKey('vehicle-lane-guidance'));
          if (lanes) {
            expect(t.getRect(lane).top, nav.bottom);
            expect(t.getRect(lane).bottom, lessThanOrEqualTo(size.height));
          } else {
            expect(lane, findsNothing);
          }
          expect(find.text('차로 안내'), findsNothing);
          for (final text in [
            '역삼역 좌회전',
            '다음 1.2 km',
            '목적지까지 12.3 km · 14분',
            'TMAP 연결 · 0.3초 전 받음',
          ]) {
            final bounds = t.getRect(find.text(text));
            expect(nav.contains(bounds.topLeft), isTrue);
            expect(bounds.bottom, lessThanOrEqualTo(nav.bottom));
            expect(bounds.right, lessThanOrEqualTo(nav.right));
          }
          for (final key in [
            'drive-vehicle-support-chip',
            'objects-unavailable',
            'drive-speed-pair',
          ]) {
            final found = find.byKey(ValueKey(key));
            if (found.evaluate().isNotEmpty) {
              expect(t.getRect(found).overlaps(nav), isFalse, reason: key);
              if (lanes) {
                expect(
                  t.getRect(found).overlaps(t.getRect(lane)),
                  isFalse,
                  reason: key,
                );
              }
            }
          }
          expect(
            find.descendant(
              of: find.byType(NavCards),
              matching: find.byType(Scrollable),
            ),
            findsNothing,
          );
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
