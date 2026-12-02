// HUD-only deterministic capture; no transport or devices.
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/hud/drive_hud.dart";
import "package:kovalink/src/models/road_scene.dart";
import "../../test/nav_cards_test.dart" as fixture;
import "shot_support.dart";

void main() {
  for (final size in [
    const Size(412, 915),
    const Size(320, 640),
    const Size(915, 412),
  ]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets("HUD design $size scale $scale", (t) async {
        await t.runAsync(loadReviewFonts);
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        final scene = RoadScene.fromJson({
          ...fixture.frame(navigation: fixture.v2, tbt: fixture.turn),
          "objects": <Object>[],
          "engaged": true,
          "setSpeedMps": 16.67,
        });
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(scale),
              ),
              child: RepaintBoundary(
                key: key,
                child: Material(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0xFFC9E2F8),
                          Color(0xFFF3F8FD),
                          Color(0xFF727D85),
                        ],
                      ),
                    ),
                    child: DriveHud(
                      scene: scene,
                      compact: size.width < 680,
                      onSupportPressed: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await saveBoundary(
          t,
          key,
          "hud-${size.width.toInt()}-${size.height.toInt()}-$scale",
        );
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
