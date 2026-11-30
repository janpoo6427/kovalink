import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'shot_support.dart';

void main() {
  testWidgets('dropout HUD healthy missing stale captures', (t) async {
    await loadReviewFonts();
    t.view.physicalSize = const Size(540, 960);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    final base = <String, dynamic>{
      'schemaVersion': 2,
      'monotonicTimeNanos': 0,
      'speedMps': 20,
      'gear': 'drive',
    };
    final frames = [
      RoadScene.fromJson({
        ...base,
        'engaged': true,
        'setSpeedMps': 25,
        'navigation': {
          'source': 'carrotV2',
          'guidanceActive': true,
          'lastReceivedAgeMs': 50,
        },
        'tbt': {'distanceMeters': 120, 'maneuver': 'turnLeft'},
      }),
      RoadScene.fromJson(base),
      RoadScene.unavailable,
    ];
    for (var i = 0; i < frames.length; i++) {
      await t.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: key,
            child: Scaffold(
              backgroundColor: const Color(0xffc5d1dc),
              body: DriveHud(scene: frames[i], compact: true),
            ),
          ),
        ),
      );
      await t.pump();
      await saveBoundary(t, key, 'dropout-hud-$i');
    }
    await t.pumpWidget(const SizedBox());
  });
}
