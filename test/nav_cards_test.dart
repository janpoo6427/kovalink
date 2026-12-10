import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';

/// A telemetry frame as the kovapilot gateway sends it with the carrot
/// modified TMAP connected (gateway/navigation_status.py).
Map<String, dynamic> frame({
  Map<String, dynamic>? navigation,
  Map<String, dynamic>? tbt,
  Map<String, dynamic>? autoLaneChange,
}) => {
  'schemaVersion': 1,
  'monotonicTimeNanos': 1000000000,
  'speedMps': 16.0,
  'gear': 'drive',
  'leftBlinker': false,
  'rightBlinker': false,
  'brakeActive': false,
  'speedLimitKph': 50.0,
  'navigation': ?navigation,
  'tbt': ?tbt,
  'autoLaneChange': ?autoLaneChange,
};

const v2 = {
  'source': 'carrotV2',
  'appVersion': '11.2.3.3740',
  'lastReceivedAgeMs': 250,
  'guidanceActive': true,
  'offRoute': false,
};

const turn = {
  'maneuver': 'turnLeft',
  'turnType': 12,
  'distanceMeters': 300.0,
  'roadName': '테헤란로',
  'mainText': '역삼역 좌회전',
  'nearDirection': null,
  'nextManeuver': 'slightRight',
  'nextTurnType': 101,
  'nextDistanceMeters': 1200.0,
  'nextRoadName': '강변북로',
  'remainingDistanceMeters': 12300.0,
  'remainingSeconds': 840,
};

Map<String, dynamic> laneChange({
  String setting = 'on',
  String phase = 'off',
  String direction = 'none',
  String auto = 'unknown',
  bool? fresh,
}) => {
  'setting': setting,
  'laneChange': phase,
  'direction': direction,
  'auto': auto,
  'blindSpotFresh': fresh,
  'blindSpotLeft': false,
  'blindSpotRight': true,
};

Future<HudLayout> pumpHud(
  WidgetTester tester,
  RoadScene scene, {
  Size size = const Size(1200, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DriveHud(scene: scene, compact: size.width < 680),
      ),
    ),
  );
  return HudLayout(size, compact: size.width < 680, showNumbers: true);
}

void main() {
  testWidgets(
    'landscape top ribbon clears complete left-bank signs and captions',
    (t) async {
      const size = Size(915, 308);
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final data = RoadScene.fromJson({
        ...frame(navigation: v2, tbt: turn),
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
          home: Scaffold(
            body: DriveHud(
              scene: data,
              compact: false,
              bottomControlsReserved: true,
              projectedEgo: const Rect.fromLTWH(430, 220, 50, 40),
            ),
          ),
        ),
      );
      final lane = t.getRect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
      );
      final route = t.getRect(find.byKey(const ValueKey('tbt-card')));
      for (final sign in [
        find.byType(SetSpeedSign),
        find.byType(SpeedLimitSign),
      ]) {
        // New position contract: beside the left bank, not below its captions.
        expect(lane.overlaps(t.getRect(sign)), isFalse);
        expect(
          lane.left,
          greaterThanOrEqualTo(t.getRect(sign).right + HudLayout.gap),
        );
        expect(route.overlaps(t.getRect(sign)), isFalse);
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('low-height rail retains full route and lane rows', (t) async {
    const size = Size(640, 288);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final data = RoadScene.fromJson({
      ...frame(navigation: v2, tbt: turn),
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
          data: const MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(1.5),
          ),
          child: Scaffold(
            body: DriveHud(
              scene: data,
              compact: true,
              lowHeightRail: true,
              bottomControlsReserved: true,
              projectedEgo: const Rect.fromLTWH(300, 170, 50, 40),
            ),
          ),
        ),
      ),
    );
    final route = t.getRect(find.byKey(const ValueKey('tbt-card')));
    final lanes = t.getRect(
      find.byKey(const ValueKey('vehicle-lane-guidance')),
    );
    expect(route.width, 344); // Wider shallow ribbon replaces the 250px dock.
    expect(lanes.top, route.bottom);
    expect(lanes.top, greaterThanOrEqualTo(0));
    expect(route.bottom, lessThanOrEqualTo(288));
    expect(find.text('목적지까지 12.3 km · 14분'), findsOneWidget);
    expect(find.text('TMAP 연결 · 0.3초 전 받음'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('route dock measures reported lane row and removes stale arrows', (
    t,
  ) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final scene = RoadScene.fromJson({
      ...frame(navigation: v2, tbt: turn),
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
    // Use parsed lanes exactly as supplied by telemetry, never current-lane inference.
    expect(scene.laneGuidance, isNotEmpty);
    Future<void> pump(RoadScene data, {bool canvas = true}) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DriveHud(
              scene: data,
              compact: true,
              projectedEgo: canvas
                  ? const Rect.fromLTWH(170, 650, 72, 60)
                  : null,
            ),
          ),
        ),
      );
      await t.pump();
    }

    await pump(scene);
    final lanes = find.byKey(const ValueKey('vehicle-lane-guidance'));
    expect(lanes, findsOneWidget);
    expect(find.byKey(const ValueKey('guidance-lane-0')), findsOneWidget);
    final route = t.getRect(find.byKey(const ValueKey('tbt-card')));
    expect(t.getRect(lanes).top, route.bottom);
    expect(find.text("차로 안내"), findsNothing);
    expect(t.getSize(lanes).height, 40);
    expect(find.text('TMAP 연결 · 0.3초 전 받음'), findsOneWidget);
    expect(t.takeException(), isNull);
    await pump(RoadScene.fromJson(frame(navigation: v2, tbt: turn)));
    expect(find.byKey(const ValueKey('guidance-lane-0')), findsNothing);
    await pump(scene, canvas: false);
    expect(find.byKey(const ValueKey('guidance-lane-0')), findsNothing);
    expect(find.byKey(const ValueKey('tbt-card')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('edge lane status is additive and keeps unknown fallback', () {
    for (final side in ['left', 'right']) {
      final status = RoadScene.fromJson(
        frame(
          autoLaneChange: laneChange(
            phase: 'preLaneChange',
            direction: side,
            auto: 'edgeLane',
          ),
        ),
      ).autoLaneChange!;
      expect(status.auto, AutoLaneChangeAuto.edgeLane);
      expect(
        laneChangeStateText(status),
        '${side == 'left' ? '왼쪽' : '오른쪽'} 끝 차선 · 자동 변경 제한',
      );
    }
    final unknown = RoadScene.fromJson(
      frame(
        autoLaneChange: laneChange(
          phase: 'preLaneChange',
          auto: 'future-state',
        ),
      ),
    ).autoLaneChange!;
    expect(unknown.auto, AutoLaneChangeAuto.unknown);
  });

  test('gateway frame parses navigation, guidance text and lane change', () {
    final scene = RoadScene.fromJson(
      frame(navigation: v2, tbt: turn, autoLaneChange: laneChange()),
    );
    expect(scene.navigation!.source, NavigationSource.carrotV2);
    expect(scene.navigation!.lastReceivedAgeMs, 250);
    expect(scene.tbt!.maneuver, TbtManeuver.turnLeft);
    expect(scene.tbt!.mainText, '역삼역 좌회전');
    expect(scene.autoLaneChange!.setting, AutoLaneChangeSetting.on);
    expect(scene.autoLaneChange!.direction, isNull);
    expect(scene.autoLaneChange!.blindSpotFresh, isNull);
    final old = RoadScene.fromJson(frame());
    expect(old.navigation, isNull);
    expect(old.autoLaneChange, isNull);
  });

  testWidgets('turn-by-turn card from the connected TMAP app', (tester) async {
    await pumpHud(tester, RoadScene.fromJson(frame(navigation: v2, tbt: turn)));
    expect(find.byKey(const ValueKey('tbt-card')), findsOneWidget);
    expect(find.text('300 m'), findsOneWidget);
    expect(find.text('역삼역 좌회전'), findsOneWidget);
    expect(find.text('다음 1.2 km'), findsOneWidget);
    expect(find.text('목적지까지 12.3 km · 14분'), findsOneWidget);
    expect(find.text('TMAP 연결 · 0.3초 전 받음'), findsOneWidget);
    expect(find.byIcon(Icons.turn_left_rounded), findsOneWidget);
    expect(find.byKey(const ValueKey('lane-change-card')), findsNothing);
  });

  testWidgets(
    'no turn-by-turn card from the demo, the old app or without guidance',
    (tester) async {
      await pumpHud(
        tester,
        DemoDriveScenario().sceneAt(const Duration(seconds: 85)),
      );
      expect(find.byKey(const ValueKey('tbt-card')), findsNothing);
      await pumpHud(
        tester,
        RoadScene.fromJson(
          frame(navigation: {'source': 'carrotLegacy'}, tbt: turn),
        ),
      );
      expect(find.byKey(const ValueKey('tbt-card')), findsNothing);
      await pumpHud(tester, RoadScene.fromJson(frame(navigation: v2)));
      expect(find.byKey(const ValueKey('tbt-card')), findsNothing);
      expect(
        navigationLinkText(
          const NavigationLink(
            source: NavigationSource.carrotV2,
            offRoute: true,
          ),
        ),
        'TMAP 연결 · 받은 시각 모름 · 경로 이탈',
      );
    },
  );

  testWidgets('lane change and BSM boxes are absent even during a change', (
    tester,
  ) async {
    for (final phase in ['off', 'preLaneChange', 'laneChangeStarting']) {
      await pumpHud(
        tester,
        RoadScene.fromJson(frame(autoLaneChange: laneChange(phase: phase))),
      );
      expect(find.byKey(const ValueKey('lane-change-card')), findsNothing);
      expect(find.textContaining('BSM'), findsNothing);
    }
  });

  test('lane change state labels', () {
    String label(String phase, String auto, [String direction = 'right']) =>
        laneChangeStateText(
          AutoLaneChangeStatus.fromJson(
            laneChange(phase: phase, auto: auto, direction: direction),
          ),
        );
    expect(label('off', 'none', 'none'), '대기');
    expect(label('preLaneChange', 'pending'), '오른쪽 깜빡이 대기 · 곧 자동 변경');
    expect(label('preLaneChange', 'waiting'), '오른쪽 옆 차선 확인 기다림');
    expect(label('preLaneChange', 'unknown'), '오른쪽 깜빡이 켜짐');
    expect(label('laneChangeStarting', 'none'), '오른쪽 차선 변경 중');
    expect(label('laneChangeFinishing', 'returning'), '원래 차선으로 되돌아감');
    expect(label('unknown', 'unknown'), '모름');
  });

  testWidgets('cards align right above the road and clear the signal row', (
    tester,
  ) async {
    final scene = RoadScene.fromJson(
      frame(
        navigation: v2,
        tbt: turn,
        autoLaneChange: laneChange(
          phase: 'preLaneChange',
          auto: 'pending',
          direction: 'left',
        ),
      ),
    );
    for (final size in const [
      Size(392, 850),
      Size(850, 392),
      Size(1200, 900),
      Size(1081, 1200),
    ]) {
      final layout = await pumpHud(tester, scene, size: size);
      expect(tester.takeException(), isNull, reason: '$size');
      final cards = [
        for (final key in const ['tbt-card', 'lane-change-card'])
          if (find.byKey(ValueKey(key)).evaluate().isNotEmpty)
            tester.getRect(find.byKey(const ValueKey('tbt-card'))),
      ];
      expect(cards, isNotEmpty, reason: '$size');
      for (final rect in cards) {
        expect(
          rect.right,
          closeTo(size.width - HudLayout.margin, 0.1),
          reason: '$size $rect',
        );
        expect(rect.overlaps(layout.signalRow), isFalse, reason: '$size $rect');
        expect(rect.bottom <= size.height, isTrue, reason: '$size $rect');
      }
      if (layout.short) {
        // one card at a time on a landscape phone: the lane change going on
        expect(find.byKey(const ValueKey('tbt-card')), findsOneWidget);
        expect(find.byKey(const ValueKey('lane-change-card')), findsNothing);
      }
    }
  });
}
