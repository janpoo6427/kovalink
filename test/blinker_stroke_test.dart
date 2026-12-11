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
    'night inactive contrast preserves exact blink phases and active color',
    (t) async {
      for (final night in [false, true]) {
        for (final timestamp in [
          0,
          499999999,
          500000000,
          999999999,
          1000000000,
        ]) {
          final scene = RoadScene.fromJson({
            ...fixture.frame(),
            'monotonicTimeNanos': timestamp,
            'leftBlinker': true,
            'rightBlinker': false,
          });
          await t.pumpWidget(
            MaterialApp(
              home: Center(
                child: SizedBox(
                  width: 300,
                  height: 44,
                  child: SignalPill(scene: scene, compact: true, night: night),
                ),
              ),
            ),
          );
          final left = t.widget<BlinkerArrow>(
            find.byKey(const ValueKey('blinker-left')),
          );
          final right = t.widget<BlinkerArrow>(
            find.byKey(const ValueKey('blinker-right')),
          );
          final idle = night
              ? const Color(0xFFADBAB4)
              : const Color(0xFF98A8A0);
          expect(right.color, idle);
          expect(
            left.color,
            (timestamp ~/ 500000000).isEven ? const Color(0xFF4ADE80) : idle,
          );
          expect(t.getSize(find.byType(SignalPill)), const Size(300, 44));
        }
      }
      expect(t.takeException(), isNull);
    },
  );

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
