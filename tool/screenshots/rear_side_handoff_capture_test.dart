import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/object_continuity.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import '../../test/object_orientation_test.dart' show frame;
import '../../test/side_object_handoff_test.dart' show sideCar;
import 'shot_support.dart';

void main() {
  testWidgets('rear-side sequence left and right at 20Hz', (tester) async {
    await tester.runAsync(loadReviewFonts);
    final report = <String, Object>{};
    for (final left in [true, false]) {
      final c = ObjectContinuity();
      final rows = <Object>[];
      final frames = <RoadScene>[];
      for (var i = 0; i < 36; i++) {
        final input = <TrackedObject>[
          if (i < 4)
            sideCar(0, -14 + i.toDouble(), left: left)
          else if (i == 4 || i == 5 || i == 19)
            ...[]
          else if (i < 19)
            sideCar(1, -5.6, left: left)
          else
            sideCar(2, (i - 20) * .25, left: left),
        ];
        final raw = frame(input, ms: 1000 + i * 50);
        final scene = c.apply(raw);
        frames.add(scene);
        rows.add({
          'ms': i * 50,
          'raw': input.map((o) => {'id': o.id, 'x': o.distanceMeters}).toList(),
          'display': scene.renderedObjects
              .map(
                (o) => {
                  'id': o.id,
                  'x': o.distanceMeters,
                  'estimate': o.displayEstimated,
                },
              )
              .toList(),
        });
        for (final view in [SceneViewpoint.chase, SceneViewpoint.topDown]) {
          await tester.runAsync(
            () => savePainter(
              RoadWorldPainter(
                scene: scene,
                viewpoint: view,
                labelFontFamily: 'Roboto',
                layers: const SceneLayers(scenery: false),
              ),
              const Size(412, 700),
              '${left ? "left" : "right"}_${view.name}/${i.toString().padLeft(2, "0")}',
            ),
          );
        }
      }
      report[left ? 'left' : 'right'] = rows;
      final key = GlobalKey();
      tester.view.physicalSize = const Size(1236, 1460);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: key,
            child: Material(
              child: Column(
                children: [
                  for (final indices in [
                    [3, 5, 8],
                    [18, 20, 27],
                  ])
                    Row(
                      children: [
                        for (final i in indices)
                          SizedBox(
                            width: 412,
                            height: 730,
                            child: Column(
                              children: [
                                Text(
                                  '${left ? "좌" : "우"}측 · ${i * 50}ms · ${frames[i].renderedObjects.single.displayEstimated ? "추정" : "감지"}',
                                ),
                                SizedBox(
                                  width: 412,
                                  height: 700,
                                  child: CustomPaint(
                                    painter: RoadWorldPainter(
                                      scene: frames[i],
                                      viewpoint: SceneViewpoint.topDown,
                                      labelFontFamily: 'Roboto',
                                      layers: const SceneLayers(scenery: false),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await saveBoundary(tester, key, '${left ? "left" : "right"}_sheet');
      expect(tester.takeException(), isNull);
      tester.view.reset();
    }
    await tester.runAsync(() async {
      File(
        '$shotDirectory/sequence.json',
      ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
    });
  });
}
