import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/road_scene.dart';
import '../tool/screenshots/shot_support.dart';
import 'nav_cards_test.dart' as fixture;

void main() {
  testWidgets(
    'arrow shaft doubles measured Material glyph without enlarging tile',
    (t) async {
      await loadReviewFonts();
      final key = GlobalKey();
      Future<int> shaft(bool thick, bool right) async {
        await t.pumpWidget(
          MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox.square(
                  dimension: 24,
                  child: thick
                      ? BlinkerArrow(
                          right
                              ? Icons.arrow_forward_rounded
                              : Icons.arrow_back_rounded,
                          color: Colors.white,
                          size: 24,
                        )
                      : Icon(
                          right
                              ? Icons.arrow_forward_rounded
                              : Icons.arrow_back_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                ),
              ),
            ),
          ),
        );
        int count = 0;
        await t.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 4);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          // Shaft cross-section away from the head, alpha >= 50%.
          final x = (right ? 7 : 17) * 4;
          for (var y = 0; y < 96; y++) {
            if (bytes.getUint8((y * 96 + x) * 4 + 3) >= 128) count++;
          }
          image.dispose();
        });
        return count;
      }

      for (final right in [false, true]) {
        final before = await shaft(false, right);
        final after = await shaft(true, right);
        debugPrint(
          'ARROW_SHAFT right=$right baseline=${before / 4}px new=${after / 4}px',
        );
        expect(before, 8);
        expect(after, 16);
      }
      await t.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 300,
              height: 44,
              child: SignalPill(
                scene: RoadScene.fromJson(fixture.frame()),
                compact: false,
              ),
            ),
          ),
        ),
      );
      expect(t.getSize(find.byType(SignalPill)), const Size(300, 44));
      for (final side in ['left', 'right']) {
        final glyph = find.byKey(ValueKey('blinker-$side'));
        expect(t.getSize(glyph), const Size(24, 24));
        final plate = find
            .ancestor(of: glyph, matching: find.byType(DecoratedBox))
            .first;
        expect(t.getSize(plate), const Size(44, 44));
        expect(t.getRect(plate).center, t.getRect(glyph).center);
      }
      expect(t.takeException(), isNull);
    },
  );
}
