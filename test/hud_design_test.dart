import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/hud/drive_hud.dart";
import "package:kovalink/src/features/road_view/hud/nav_cards.dart";
import "package:kovalink/src/models/road_scene.dart";
import "../tool/screenshots/shot_support.dart";
import "nav_cards_test.dart" as fixture;

void main() {
  for (final size in [
    const Size(412, 915),
    const Size(320, 640),
    const Size(915, 412),
  ]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets("HUD targets and geometry $size $scale", (t) async {
        await t.runAsync(loadReviewFonts);
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        var tapped = 0;
        final scene = RoadScene.fromJson({
          ...fixture.frame(navigation: fixture.v2, tbt: fixture.turn),
          "engaged": true,
          "objects": <Object>[],
          "setSpeedMps": 16.67,
          "speedLimitKph": 120,
        });
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: DriveHud(
                  scene: scene,
                  compact: size.width < 680,
                  onSupportPressed: () => tapped++,
                ),
              ),
            ),
          ),
        );
        await t.pump();
        final support = find.byKey(
          const ValueKey("drive-vehicle-support-chip"),
        );
        expect(t.getSize(support).height, greaterThanOrEqualTo(48));
        await t.tap(support);
        expect(tapped, 1);
        final sign = t.getRect(find.byType(SpeedLimitSign));
        final digits = t.getRect(find.byKey(const ValueKey("speed-number")));
        final gear = t.getRect(find.byType(GearRow));
        expect(sign.width, 64);
        expect(sign.right, closeTo(size.width - HudLayout.margin, .01));
        expect(sign.overlaps(digits), isFalse);
        expect(sign.overlaps(gear), isFalse);
        expect(sign.overlaps(t.getRect(support)), isFalse);
        expect(sign.overlaps(t.getRect(find.text("60"))), isFalse);
        final viewport = find.byKey(const ValueKey("navigation-card-scroll"));
        final rect = t.getRect(viewport);
        expect(rect.right, closeTo(size.width - HudLayout.margin, .01));
        expect(
          rect.bottom,
          lessThanOrEqualTo(size.height - HudLayout.buttonsClear),
        );
        expect(rect.overlaps(t.getRect(find.byType(SignalPill))), isFalse);
        final scroll = t.state<ScrollableState>(
          find.descendant(of: viewport, matching: find.byType(Scrollable)),
        );
        scroll.position.jumpTo(scroll.position.maxScrollExtent);
        await t.pump();
        final freshness = t.getRect(find.text("TMAP 연결 · 0.3초 전 받음"));
        expect(freshness.bottom, lessThanOrEqualTo(rect.bottom + .1));
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    }
  }
  testWidgets("uncertain steering and off-route warning keep exact meanings", (
    t,
  ) async {
    final scene = RoadScene.fromJson(
      fixture.frame(
        navigation: {...fixture.v2, "offRoute": true},
        tbt: fixture.turn,
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DriveHud(scene: scene, compact: false)),
      ),
    );
    expect(find.text("조향 상태 확인 중"), findsOneWidget);
    expect(find.text("조향 보조 작동 중"), findsNothing);
    expect(find.textContaining("경로 이탈"), findsOneWidget);
    expect(find.byType(TbtCard), findsOneWidget);
  });
}
