import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/lane_guidance_strip.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'shot_support.dart';

void main() {
  testWidgets('sender fixture states and immediate disappearance', (t) async {
    await loadReviewFonts();
    t.view.physicalSize = const Size(600, 360);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final frames =
        jsonDecode(
              File(
                'test/fixtures/lane_guidance_frames.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final key = GlobalKey();
    for (final name in ['picture', 'hidden', 'arrows', 'no_picture']) {
      final scene = RoadScene.fromJson(frames[name] as Map<String, dynamic>);
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(
            key: key,
            child: Scaffold(
              backgroundColor: const Color(0xffd8e4f0),
              body: Column(
                children: [
                  const SizedBox(height: 16),
                  Text(
                    'FIXTURE PREVIEW - NOT VEHICLE EVIDENCE: $name',
                    style: const TextStyle(fontSize: 14),
                  ),
                  const Text(
                    'Blue + underline = recommended; no ego/current lane',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: 360,
                    child: LaneGuidanceStrip(lanes: scene.laneGuidance),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await saveBoundary(t, key, 'state-$name');
      expect(
        find.byKey(const ValueKey('lane-guidance-strip')),
        scene.laneGuidance.isEmpty ? findsNothing : findsOneWidget,
      );
      expect(t.takeException(), isNull);
    }
  });
}
