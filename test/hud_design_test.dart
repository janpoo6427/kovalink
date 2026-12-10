import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/hud/drive_hud.dart";
import "package:kovalink/src/features/road_view/hud/nav_cards.dart";
import "package:kovalink/src/models/road_scene.dart";
import "../tool/screenshots/shot_support.dart";
import "nav_cards_test.dart" as fixture;

// Inspect painted boxes, not private implementation widget names.
Finder _paintedBoxes(Finder root) => find.descendant(
  of: root,
  matching: find.byWidgetPredicate(
    (widget) => widget is DecoratedBox && widget.decoration is BoxDecoration,
  ),
);

Finder _paintedAncestors(Finder child) => find.ancestor(
  of: child,
  matching: find.byWidgetPredicate(
    (widget) => widget is DecoratedBox && widget.decoration is BoxDecoration,
  ),
);

BoxDecoration _decoration(WidgetTester t, Finder finder) =>
    t.widget<DecoratedBox>(finder).decoration as BoxDecoration;

double _contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return ((a > b ? a : b) + .05) / ((a > b ? b : a) + .05);
}

Future<void> _pumpDesign(
  WidgetTester t,
  RoadScene scene, {
  Size size = const Size(412, 915),
  VoidCallback? onSupportPressed,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DriveHud(
          scene: scene,
          compact: size.width < 680,
          onSupportPressed: onSupportPressed,
        ),
      ),
    ),
  );
  await t.pump();
}

void main() {
  testWidgets("hidden numbers do not restore a full HUD card", (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DriveHud(
            scene: RoadScene.unavailable,
            compact: true,
            showNumbers: false,
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey("drive-cockpit-plate")), findsNothing);
    expect(find.byType(SpeedCluster), findsNothing);
    expect(find.byType(SignalPill), findsOneWidget);
    expect(find.text("주행 정보 수신 지연"), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    "floating HUD has no shared painted panel and retains text halo",
    (t) async {
      await t.runAsync(loadReviewFonts);
      addTearDown(t.view.reset);
      for (final size in [
        const Size(320, 640),
        const Size(412, 915),
        const Size(915, 412),
      ]) {
        for (final fresh in [true, false]) {
          await _pumpDesign(
            t,
            fresh
                ? RoadScene.fromJson({
                    ...fixture.frame(),
                    "objects": <Object>[],
                  })
                : RoadScene.unavailable,
            size: size,
          );
          expect(
            find.byKey(const ValueKey("drive-cockpit-plate")),
            findsNothing,
          );
          final reservation = find.byKey(
            const ValueKey("drive-instrument-area"),
          );
          expect(t.widget(reservation), isA<SizedBox>());
          expect(_paintedBoxes(reservation), findsNothing);
          // No replacement panel may span the separate instruments.
          for (final box in _paintedBoxes(find.byType(DriveHud)).evaluate()) {
            final rect = t.getRect(find.byWidget(box.widget));
            expect(rect.width > size.width * .8 && rect.height > 100, isFalse);
          }
          final digits = find.descendant(
            of: find.byKey(const ValueKey("speed-number")),
            matching: find.byType(Text),
          );
          expect(t.widget<Text>(digits).style!.shadows, HudColors.textHalo);
          final speed = t.getRect(find.byKey(const ValueKey("speed-number")));
          final signs = t.getRect(
            find.byKey(const ValueKey("drive-speed-pair")),
          );
          expect(speed.left, greaterThanOrEqualTo(HudLayout.margin));
          expect(speed.top, greaterThanOrEqualTo(HudLayout.speedTop));
          expect(signs.right, lessThanOrEqualTo(size.width - HudLayout.margin));
          expect(t.takeException(), isNull);
        }
      }
    },
  );
  testWidgets(
    "small portrait preserves full-scale status and cannot share signal row",
    (t) async {
      await t.runAsync(loadReviewFonts);
      addTearDown(t.view.reset);
      const size = Size(320, 640);
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      Rect? stablePlate;
      Rect? stableSignal;
      for (final state in [
        "engaged",
        "standby",
        "preparing",
        "unknown",
        "stale",
      ]) {
        final scene = state == "stale"
            ? RoadScene.unavailable
            : RoadScene.fromJson({
                ...fixture.frame(),
                if (state != "unknown") "engaged": state == "engaged",
                "preparing": state == "preparing",
                "objects": <Object>[],
              });
        var taps = 0;
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(2),
              ),
              child: Scaffold(
                body: DriveHud(
                  scene: scene,
                  compact: true,
                  onSupportPressed: () => taps++,
                ),
              ),
            ),
          ),
        );
        await t.pump();
        final support = t.getRect(
          find.byKey(const ValueKey("drive-vehicle-support-chip")),
        );
        final signal = t.getRect(find.byType(SignalPill));
        final plate = t.getRect(
          find.byKey(const ValueKey("drive-instrument-area")),
        );
        final signs = t.getRect(find.byKey(const ValueKey("drive-speed-pair")));
        final visual = find.byKey(const ValueKey("drive-support-visual"));
        final label = find.descendant(of: visual, matching: find.byType(Text));
        final textContext = t.element(label);
        final labelBox = t.renderObject<RenderBox>(label);
        expect(labelBox.getTransformTo(null).getMaxScaleOnAxis(), 1);
        if (stablePlate != null) expect(plate, stablePlate);
        if (stableSignal != null) expect(signal, stableSignal);
        stablePlate = plate;
        stableSignal = signal;
        expect(MediaQuery.textScalerOf(textContext).scale(13), 26);
        expect(support.height, greaterThanOrEqualTo(48));
        expect(support.overlaps(signal), isFalse);
        expect(support.overlaps(signs), isFalse);
        // Even the minimum supported signal row cannot share this status row
        // at the requested text scale. Keep this constraint explicit rather
        // than shrinking status text or removing a traffic-light field.
        expect(
          support.width + HudLayout.gap + HudLayout.minSignalWidth,
          greaterThan(size.width - 2 * HudLayout.margin),
        );
        final expected = switch (state) {
          "engaged" => "조향 보조 작동 중",
          "standby" => "조향 보조 대기",
          "preparing" => "콤마 준비 중",
          "unknown" => "조향 상태 확인 중",
          _ => "주행 정보 수신 지연",
        };
        expect(find.text(expected), findsOneWidget);
        await t.tapAt(Offset(support.center.dx, support.top + 1));
        expect(taps, 1);
        expect(t.takeException(), isNull);
        expect(signs.bottom, closeTo(108.3, .1));
        expect(support.top - signs.bottom, inInclusiveRange(3, 4));
        expect(signal.top - support.bottom, HudLayout.gap);
        expect(plate.bottom - signal.bottom, HudLayout.gap);
      }
    },
  );

  testWidgets("floating instrument reservation preserves road corridor", (
    t,
  ) async {
    await t.runAsync(loadReviewFonts);
    addTearDown(t.view.reset);
    for (final size in [
      const Size(320, 640),
      const Size(412, 915),
      const Size(1200, 852),
    ]) {
      await _pumpDesign(
        t,
        RoadScene.fromJson({...fixture.frame(), "objects": <Object>[]}),
        size: size,
      );
      final plate = t.getRect(
        find.byKey(const ValueKey("drive-instrument-area")),
      );
      final support = t.getRect(
        find.byKey(const ValueKey("drive-vehicle-support-chip")),
      );
      final signal = t.getRect(find.byType(SignalPill));
      if (size.width < size.height) {
        expect(signal.top - support.bottom, inInclusiveRange(1, 16));
        expect(plate.bottom - signal.bottom, 8);
      } else {
        expect(plate.bottom - support.bottom, inInclusiveRange(1, 16));
      }
      expect(t.takeException(), isNull);
    }
  });

  testWidgets(
    "portrait signals clear support target and missing-object warning",
    (t) async {
      await t.runAsync(loadReviewFonts);
      addTearDown(t.view.reset);
      for (final size in [const Size(320, 640), const Size(412, 915)]) {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        for (final scale in [1.0, 1.3, 1.5, 2.0]) {
          Rect? stableSignal;
          for (final reported in [false, true]) {
            final scene = RoadScene.fromJson({
              ...fixture.frame(),
              "engaged": true,
              if (reported) "objects": <Object>[],
            });
            await t.pumpWidget(
              MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Scaffold(body: DriveHud(scene: scene, compact: true)),
                ),
              ),
            );
            await t.pump();
            final signal = t.getRect(find.byType(SignalPill));
            final support = t.getRect(
              find.byKey(const ValueKey("drive-vehicle-support-chip")),
            );
            expect(support.height, greaterThanOrEqualTo(48));
            expect(
              signal.overlaps(support),
              isFalse,
              reason: "$size $scale support $support signal $signal",
            );
            if (!reported) {
              final warning = t.getRect(
                find.byKey(const ValueKey("objects-unavailable")),
              );
              expect(
                signal.overlaps(warning),
                isFalse,
                reason: "$size $scale warning $warning signal $signal",
              );
            }
            if (stableSignal != null) expect(signal, stableSignal);
            stableSignal = signal;
            expect(t.takeException(), isNull);
          }
        }
      }
    },
  );

  testWidgets("low-height rail keeps signals clear of support and signs", (
    t,
  ) async {
    await t.runAsync(loadReviewFonts);
    addTearDown(t.view.reset);
    const size = Size(640, 336);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    for (final scale in [1.0, 1.3, 1.5]) {
      for (final reported in [false, true]) {
        final scene = RoadScene.fromJson({
          ...fixture.frame(),
          "engaged": true,
          if (reported) "objects": <Object>[],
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
                  compact: true,
                  lowHeightRail: true,
                ),
              ),
            ),
          ),
        );
        await t.pump();
        final signal = t.getRect(find.byType(SignalPill));
        for (final target in [
          find.byKey(const ValueKey("drive-vehicle-support-chip")),
          find.byType(SetSpeedSign),
          find.byType(SpeedLimitSign),
          find.byKey(const ValueKey("speed-number")),
          if (!reported) find.byKey(const ValueKey("objects-unavailable")),
        ]) {
          expect(
            signal.overlaps(t.getRect(target)),
            isFalse,
            reason: "$scale $target",
          );
        }
        expect(signal.left, greaterThanOrEqualTo(0));
        expect(signal.right, lessThanOrEqualTo(size.width - HudLayout.margin));
        expect(signal.height, SignalPill.height);
        expect(t.takeException(), isNull);
      }
    }
  });

  testWidgets("assist visual shrinks independently of its 48px touch target", (
    t,
  ) async {
    await t.runAsync(loadReviewFonts);
    addTearDown(t.view.reset);
    for (final size in [const Size(412, 915), const Size(915, 412)]) {
      for (final engaged in [false, true]) {
        var taps = 0;
        await _pumpDesign(
          t,
          RoadScene.fromJson({
            ...fixture.frame(),
            "engaged": engaged,
            "objects": <Object>[],
          }),
          size: size,
          onSupportPressed: () => taps++,
        );
        final target = find.byKey(const ValueKey("drive-vehicle-support-chip"));
        final plate = _paintedBoxes(target).first;
        final touch = t.getRect(target);
        final visual = t.getRect(plate);
        expect(touch.height, greaterThanOrEqualTo(48));
        expect(touch.width, greaterThanOrEqualTo(48));
        expect(
          visual.height,
          lessThanOrEqualTo(36),
          reason: "painted assist chip, not just its text, must be smaller",
        );
        expect(visual.height, lessThan(touch.height));
        expect(touch.contains(visual.topLeft), isTrue);
        expect(
          touch.contains(visual.bottomRight - const Offset(.01, .01)),
          isTrue,
        );
        final text = find.text(engaged ? "조향 보조 작동 중" : "조향 보조 대기");
        expect(t.getRect(text).height, lessThanOrEqualTo(visual.height));
        // The invisible padding must remain tappable, not only the paint.
        final edge = Offset(touch.center.dx, touch.top + 1);
        expect(visual.contains(edge), isFalse);
        await t.tapAt(edge);
        await t.tapAt(visual.center);
        expect(taps, 2);
        expect(t.takeException(), isNull);
      }
    }
  });

  testWidgets("set speed has a strong plate and larger high-contrast digits", (
    t,
  ) async {
    await t.runAsync(loadReviewFonts);
    addTearDown(t.view.reset);
    await _pumpDesign(
      t,
      RoadScene.fromJson({
        ...fixture.frame(),
        "engaged": true,
        "setSpeedMps": 16.67,
        "objects": <Object>[],
      }),
    );
    final number = find.text("60");
    final label = find.text("설정");
    final plates = _paintedAncestors(number);
    expect(
      plates,
      findsWidgets,
      reason: "set speed must have its own painted backing",
    );
    final plate = plates.first;
    final decoration = _decoration(t, plate);
    final background = decoration.color!;
    expect(background.a, greaterThanOrEqualTo(.9));
    expect(
      background.computeLuminance(),
      greaterThan(.9),
      reason: "strong light backing separates dark digits from the road",
    );
    final digits = t.widget<Text>(number).style!;
    final caption = t.widget<Text>(label).style!;
    expect(digits.fontSize, greaterThanOrEqualTo(18));
    expect(digits.fontSize!, greaterThan(caption.fontSize!));
    expect(
      digits.fontWeight!.value,
      greaterThanOrEqualTo(FontWeight.w800.value),
    );
    for (final sceneBackground in [Colors.white, Colors.black]) {
      final painted = Color.alphaBlend(background, sceneBackground);
      expect(
        _contrast(Color.alphaBlend(digits.color!, painted), painted),
        greaterThanOrEqualTo(4.5),
      );
    }
    final rect = t.getRect(plate);
    expect(rect.contains(t.getRect(number).center), isTrue);
    final limit = t.getRect(find.byType(SpeedLimitSign));
    final setSign = t.getRect(find.byType(SetSpeedSign));
    expect(setSign.width, 64);
    expect(limit.left - setSign.right, 8);
    expect(setSign.top, limit.top);
    expect(t.getRect(label).center.dx, setSign.center.dx);
    expect(
      rect.overlaps(
        t.getRect(find.byKey(const ValueKey("drive-vehicle-support-chip"))),
      ),
      isFalse,
    );
    expect(rect.overlaps(t.getRect(find.byType(SpeedLimitSign))), isFalse);
    await _pumpDesign(t, RoadScene.unavailable);
    expect(
      find.descendant(of: find.byType(SetSpeedSign), matching: find.text('—')),
      findsOneWidget,
    );
    expect(find.text("60"), findsNothing);
    expect(
      find.descendant(of: find.byType(SpeedCluster), matching: find.text("—")),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets("both blinkers keep flat dark tiles in on and off phases", (
    t,
  ) async {
    addTearDown(t.view.reset);
    for (final active in [false, true]) {
      for (final nanos in [1000000000, 1500000000]) {
        await _pumpDesign(
          t,
          RoadScene.fromJson({
            ...fixture.frame(),
            "leftBlinker": active,
            "rightBlinker": active,
            "monotonicTimeNanos": nanos,
            "objects": <Object>[],
          }),
        );
        for (final side in ["left", "right"]) {
          final arrow = find.byKey(ValueKey("blinker-$side"));
          final plates = _paintedAncestors(arrow);
          expect(
            plates,
            findsWidgets,
            reason: "$side arrow requires a backdrop even while inactive",
          );
          final plate = plates.first;
          final decoration = _decoration(t, plate);
          expect(decoration.shape, BoxShape.rectangle);
          expect(decoration.borderRadius, BorderRadius.circular(8));
          expect(decoration.color!.a, greaterThanOrEqualTo(.75));
          expect(decoration.color!.computeLuminance(), lessThan(.12));
          expect(
            t.getSize(plate),
            const Size(SignalPill.height, SignalPill.height),
          );
          expect(t.getRect(plate).center, t.getRect(arrow).center);
          expect(
            t.widget<Icon>(arrow).color == const Color(0xFF4ADE80),
            active && nanos == 1000000000,
          );
        }
        expect(t.takeException(), isNull);
      }
    }
  });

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
        final set = t.getRect(find.byType(SetSpeedSign));
        expect(set.width, 64);
        expect(sign.left - set.right, 8);
        expect(set.top, sign.top);
        expect(set.overlaps(digits), isFalse);
        expect(set.overlaps(gear), isFalse);
        expect(set.overlaps(t.getRect(support)), isFalse);
        if (scale == 1 && size.width < size.height) {
          expect(set.top, HudLayout.speedTop);
          expect(set.top, digits.top);
          // The fixed sign pair must not reduce current speed to tiny type.
          expect(digits.height, greaterThanOrEqualTo(36));
          expect(gear.right, lessThanOrEqualTo(set.left - HudLayout.gap));
        }
        expect(sign.width, 64);
        expect(
          sign.right,
          closeTo(
            HudLayout.isShort(size) ? 272 : size.width - HudLayout.margin,
            .01,
          ),
        );
        expect(sign.overlaps(digits), isFalse);
        expect(sign.overlaps(gear), isFalse);
        expect(sign.overlaps(t.getRect(support)), isFalse);
        expect(sign.overlaps(t.getRect(find.text("60"))), isFalse);
        final viewport = find.byKey(const ValueKey("tbt-card"));
        final rect = t.getRect(viewport);
        expect(rect.right, closeTo(size.width - HudLayout.margin, .01));
        expect(
          rect.bottom,
          lessThanOrEqualTo(
            size.height -
                (size.width > size.height
                    ? HudLayout.gap
                    : HudLayout.buttonsClear),
          ),
        );
        expect(rect.overlaps(t.getRect(find.byType(SignalPill))), isFalse);
        if (scale == 1 && size.width < size.height) {
          final instruction = t.getRect(find.text('역삼역 좌회전'));
          expect(instruction.top, greaterThanOrEqualTo(rect.top));
          expect(instruction.bottom, lessThanOrEqualTo(rect.bottom));
        }
        expect(
          find.descendant(of: viewport, matching: find.byType(Scrollable)),
          findsNothing,
        );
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
