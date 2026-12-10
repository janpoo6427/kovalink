import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road_frame.dart';
import 'package:kovalink/src/models/road_scene.dart';

RoadScene input({bool fresh = true, bool reported = true}) => RoadScene(
  monotonicTimeNanos: 1,
  speedMps: 20,
  setSpeedMps: 25,
  steeringAngleDegrees: 0,
  engaged: true,
  plannedPath: [],
  leftLane: [],
  rightLane: [],
  objects: [],
  telemetryFresh: fresh,
  navigationReported: reported,
  tbt: const TbtInstruction(
    maneuver: TbtManeuver.turnLeft,
    distanceMeters: 300,
    roadName: '테스트로',
  ),
  roadAlerts: const [
    RoadAlert(kind: RoadAlertKind.schoolZone, distanceMeters: 150),
  ],
);
void main() {
  testWidgets(
    'navigation and road alerts expire without retaining cached truth',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> show(RoadScene s) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: FreshRoadFrame(scene: s, night: false)),
        ),
      );
      await show(input());
      expect(find.text('좌회전'), findsOneWidget);
      expect(find.text('300 m'), findsOneWidget);
      expect(find.text('테스트로'), findsOneWidget);
      expect(find.text('어린이 보호구역 · 150 m'), findsOneWidget);
      for (final s in [input(fresh: false), input(reported: false)]) {
        await show(s);
        expect(find.text('좌회전'), findsNothing);
        expect(find.text('테스트로'), findsNothing);
        expect(find.text('어린이 보호구역 · 150 m'), findsNothing);
      }
    },
  );
}
