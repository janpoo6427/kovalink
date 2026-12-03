import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/lane_guidance_strip.dart';
import 'package:kovalink/src/features/road_view/hud/vehicle_lane_guidance.dart';
import 'package:kovalink/src/models/road_scene.dart';

Map<String, dynamic> get frames =>
    jsonDecode(
          File('test/fixtures/lane_guidance_frames.json').readAsStringSync(),
        )
        as Map<String, dynamic>;
RoadScene scene(String name) =>
    RoadScene.fromJson(frames[name] as Map<String, dynamic>);
void main() {
  testWidgets("unknown-only lane draws dash, not invented straight", (t) async {
    final lane = LaneGuide.fromJson({
      "directions": ["future"],
      "recommended": true,
    });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 260, child: LaneGuidanceStrip(lanes: [lane])),
        ),
      ),
    );
    expect(find.byIcon(Icons.remove_rounded), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);
    expect(find.byKey(const ValueKey("guidance-lane-0")), findsOneWidget);
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LaneGuidanceStrip(lanes: [])),
      ),
    );
    expect(find.byKey(const ValueKey("lane-guidance-strip")), findsNothing);
    expect(t.takeException(), isNull);
  });

  test(
    'sender four frames preserve ordering, multi-turn and recommendation',
    () {
      final picture = scene('picture');
      expect(picture.laneGuidance.map((l) => l.directions), [
        [LaneDirection.left],
        [LaneDirection.straight],
        [LaneDirection.straight, LaneDirection.right],
        [LaneDirection.right],
      ]);
      expect(picture.laneGuidance.map((l) => l.recommended), [
        false,
        false,
        true,
        true,
      ]);
      expect(scene('arrows').laneGuidance.map((l) => l.directions), [
        [LaneDirection.uTurn],
        [LaneDirection.left],
        [LaneDirection.right],
        [],
      ]);
      for (final name in ['hidden', 'no_picture']) {
        expect(scene(name).laneGuidance, isEmpty);
      }
    },
  );
  test('unknown directions never invent straight; preserve lane positions', () {
    final input = {
      'directions': ['future', 'left', 'straight', 'right', 'uTurn', 1],
      'recommended': true,
    };
    final lane = LaneGuide.fromJson(input);
    expect(lane.directions, [
      LaneDirection.left,
      LaneDirection.straight,
      LaneDirection.right,
      LaneDirection.uTurn,
    ]);
    expect(lane.recommended, isTrue);
    expect(input['directions'], [
      'future',
      'left',
      'straight',
      'right',
      'uTurn',
      1,
    ]);
    expect(
      LaneGuide.fromJson({
        'directions': ['future'],
      }).directions,
      isEmpty,
    );
  });
  testWidgets(
    'successive disappearance clears immediately, not after TBT grace',
    (t) async {
      Future<void> pump(RoadScene value) => t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DriveHud(
              scene: value,
              compact: false,
              projectedEgo: const Rect.fromLTWH(350, 260, 100, 100),
            ),
          ),
        ),
      );
      for (final name in ['picture', 'hidden', 'arrows', 'no_picture']) {
        await pump(scene(name));
        expect(
          find.byKey(const ValueKey('lane-guidance-strip')),
          scene(name).laneGuidance.isEmpty ? findsNothing : findsOneWidget,
        );
        expect(t.takeException(), isNull);
      }
      await pump(scene('picture'));
      await pump(
        RoadScene.fromJson({
          ...frames['picture'] as Map<String, dynamic>,
          'laneGuidance': [],
        }),
      );
      expect(find.byType(LaneGuidanceStrip), findsNothing);
      await pump(scene('picture'));
      final missing = {...frames['picture'] as Map<String, dynamic>}
        ..remove('laneGuidance')
        ..remove('navigation')
        ..remove('tbt');
      await pump(RoadScene.fromJson(missing));
      expect(find.byKey(const ValueKey('tbt-unavailable')), findsOneWidget);
      expect(find.byType(LaneGuidanceStrip), findsNothing);
      await t.pump(const Duration(milliseconds: 501));
    },
  );
  testWidgets('lane-only guidance works without TBT or guidanceActive', (
    t,
  ) async {
    final data = {...frames['picture'] as Map<String, dynamic>}..remove('tbt');
    final value = RoadScene.fromJson(data);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DriveHud(
            scene: value,
            compact: false,
            projectedEgo: const Rect.fromLTWH(350, 260, 100, 100),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('lane-guidance-strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('tbt-card')), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('recommendation styling and RTL retain source left-to-right', (
    t,
  ) async {
    final semantics = t.ensureSemantics();

    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: SizedBox(
              width: 260,
              child: LaneGuidanceStrip(lanes: scene('picture').laneGuidance),
            ),
          ),
        ),
      ),
    );
    double last = -1;
    for (var i = 0; i < 4; i++) {
      final f = find.byKey(ValueKey('guidance-lane-$i'));
      expect(t.getRect(f).left, greaterThan(last));
      last = t.getRect(f).left;
      final decoration = t.widget<Container>(f).decoration! as BoxDecoration;
      expect(
        decoration.color,
        i >= 2 ? HudColors.blue : const Color(0x1F15191E),
      );
    }
    expect(
      find.bySemanticsLabel('왼쪽부터 3번째 차로, 직진, 우회전, 권장 차로'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('lane-recommendation-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('lane-recommendation-3')), findsOneWidget);
    semantics.dispose();
    expect(t.takeException(), isNull);
  });
  for (final count in [1, 4, 16]) {
    for (final width in [244.0, 284.0, 380.0]) {
      testWidgets('bounded $count lanes width $width textscale 2', (t) async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: SizedBox(
                  width: width,
                  child: LaneGuidanceStrip(
                    lanes: List.generate(
                      count,
                      (i) => const LaneGuide(
                        directions: LaneDirection.values,
                        recommended: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(Scrollable), findsNothing);
        final bounds = t.getRect(
          find.byKey(const ValueKey('lane-guidance-strip')),
        );
        for (var i = 0; i < count; i++) {
          final rect = t.getRect(find.byKey(ValueKey('guidance-lane-$i')));
          expect(rect.left, greaterThanOrEqualTo(bounds.left));
          expect(rect.right, lessThanOrEqualTo(bounds.right));
        }
        expect(t.takeException(), isNull);
      });
    }
  }
  test('empty list has no added navigation height predicate', () {
    expect(VehicleLaneGuidance.visible(scene('hidden')), isFalse);
    expect(VehicleLaneGuidance.visible(scene('picture')), isTrue);
  });
}
