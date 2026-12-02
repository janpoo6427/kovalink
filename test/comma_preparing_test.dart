import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/models/road_scene.dart';

// kovapilot sends `preparing` while comma is getting ready after ignition and
// cannot engage yet (selfdriveState.kovaPreparing, janpoo 11/30 08:45).
RoadScene _scene({bool? preparing, bool engaged = false}) =>
    RoadScene.fromJson({
      'schemaVersion': 2,
      'monotonicTimeNanos': 1,
      'speedMps': 0,
      'gear': 'park',
      'engaged': engaged,
      'preparing': ?preparing,
    });

Future<void> _pump(WidgetTester tester, RoadScene scene) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DriveHud(
          scene: scene,
          compact: false,
          unit: SpeedUnit.kph,
          showNumbers: true,
        ),
      ),
    ),
  );
}

void main() {
  test('preparing is read, false when absent (older kovapilot)', () {
    expect(_scene(preparing: true).preparing, isTrue);
    expect(_scene(preparing: false).preparing, isFalse);
    expect(_scene().preparing, isFalse);
    final kept = _scene(preparing: true).withGeometry(
      plannedPath: const [],
      laneLines: const [],
      roadEdges: const [],
    );
    expect(kept.preparing, isTrue);
  });

  testWidgets('road view shows comma getting ready, then the standby', (
    tester,
  ) async {
    await _pump(tester, _scene(preparing: true));
    expect(find.text('콤마 준비 중'), findsOneWidget);
    expect(find.text('조향 보조 대기'), findsNothing);
    await _pump(tester, _scene(preparing: false));
    expect(find.text('콤마 준비 중'), findsNothing);
    expect(find.text('조향 보조 대기'), findsOneWidget);
    await _pump(tester, _scene(preparing: true, engaged: true));
    expect(find.text('조향 보조 작동 중'), findsOneWidget);
    expect(find.text('콤마 준비 중'), findsNothing);
  });
}
