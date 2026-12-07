import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_theme.dart';
import 'package:kovalink/src/gpu_scene/gltf_scene_builder.dart';
import 'package:kovalink/src/gpu_scene/road_world_glb.dart';
import 'package:kovalink/src/gpu_scene/scene_look.dart';
import 'package:kovalink/src/models/road_lane_color.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'cluster_lane_change_test.dart' as fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final look = SceneLook.resolve(SceneTheme.clear, RoadType.unknown);
  RoadScene state({
    bool? left,
    bool? right,
    bool changingLeft = false,
    bool changingRight = false,
  }) => fixture.scene(
    cluster: {
      ...fixture.state(left: changingLeft, right: changingRight),
      'leftAvailable': ?left,
      'rightAvailable': ?right,
    },
  );
  List<int?> colors(RoadScene s) => [
    for (final l in s.laneLines) RoadLaneColor.overrideArgb(s, l),
  ];
  test('only unique indexed ego boundaries use independent cluster colors', () {
    for (final left in [true, false, null]) {
      for (final right in [true, false, null]) {
        final s = state(left: left, right: right);
        expect(colors(s), [
          null,
          left == true ? RoadLaneColor.availableArgb : null,
          right == true ? RoadLaneColor.availableArgb : null,
          null,
        ]);
        expect(s.laneLines.every((l) => l.color == LaneLineColor.white), true);
        expect(s.leftBlinker, false);
        expect(s.rightBlinker, true);
      }
    }
    expect(colors(state(left: false, right: true, changingLeft: true)), [
      null,
      RoadLaneColor.changingArgb,
      RoadLaneColor.availableArgb,
      null,
    ]);
    expect(colors(state(left: true, right: false, changingRight: true)), [
      null,
      RoadLaneColor.availableArgb,
      RoadLaneColor.changingArgb,
      null,
    ]);
    final legacy = fixture.scene(
      cluster: {...fixture.state(left: true), 'rightAvailable': true},
      indexed: false,
    );
    expect(colors(legacy).every((c) => c == null), true);
    final frame = fixture.frame(
      cluster: {...fixture.state(), 'leftAvailable': true},
    );
    final lines = frame['laneLines'] as List;
    lines.removeAt(0); // Missing adjacent outer line must not hide ego color.
    expect(
      colors(RoadScene.fromJson(frame)).first,
      RoadLaneColor.availableArgb,
    );
    lines.add(lines.first);
    expect(colors(RoadScene.fromJson(frame)).every((c) => c == null), true);
  });
  test(
    'stale, missing, weak or fading-out data restores original lane colors',
    () {
      final active = state(left: true, right: true);
      final stale = RoadScene.unavailable.withGeometry(
        plannedPath: active.plannedPath,
        laneLines: active.laneLines,
        roadEdges: active.roadEdges,
      );
      expect(colors(stale), [null, null, null, null]);
      expect(colors(fixture.scene()), [null, null, null, null]);
      for (final weak in [true, false]) {
        final frame = fixture.frame(
          cluster: {...fixture.state(), 'leftAvailable': true},
        );
        final l = (frame['laneLines'] as List)[1] as Map;
        if (weak) l['probability'] = .1;
        var s = RoadScene.fromJson(frame);
        if (!weak) {
          s = s.withGeometry(
            plannedPath: s.plannedPath,
            laneLines: [
              for (final line in s.laneLines)
                line.withGeometry(line.points, fade: 0),
            ],
            roadEdges: s.roadEdges,
          );
        }
        expect(colors(s).every((c) => c == null), true);
      }
    },
  );
  test(
    'GPU status material and persistent descriptor key change without geometry drift',
    () {
      final scenes = [
        fixture.scene(),
        state(left: true),
        state(left: false, changingLeft: true),
        fixture.scene(),
      ];
      final descriptorKeys = <String>[];
      for (final s in scenes) {
        final world = RoadWorldGlb.build(s, look).geometry;
        expect(
          world.meshes.any((m) => m.name.startsWith('TargetLaneFloor')),
          false,
        );
        final status = RoadLaneColor.overrideArgb(s, s.laneLines[1]);
        final name = status == RoadLaneColor.availableArgb
            ? 'KL_LaneAvailable'
            : status == RoadLaneColor.changingArgb
            ? 'KL_LaneChanging'
            : 'KL_LaneWhite';
        final mat = world.materials.indexWhere((m) => m['name'] == name);
        final p = world.meshes
            .singleWhere((m) => m.primitives.single.material == mat)
            .primitives
            .single;
        final d = world.materials[mat];
        // Exact descriptor + shader flags used by PersistentRoadGeometry.update.
        descriptorKeys.add(
          '${jsonEncode(d)}/${p.colors != null}/${p.uvs != null}',
        );
        if (status != null) {
          expect((d['pbrMetallicRoughness'] as Map)['baseColorFactor'], [
            ...GltfSceneBuilder.linear(status),
            1.0,
          ]);
          expect(
            (d['extensions'] as Map).containsKey('KHR_materials_unlit'),
            true,
          );
          for (var i = 0; i < p.positions.length; i += 3) {
            expect(p.positions[i], closeTo(-1.8, .076));
          }
        }
      }
      expect(descriptorKeys[0], descriptorKeys[3]);
      expect(descriptorKeys.take(3).toSet().length, 3);
      expect(
        RoadWorldGeometryKey.capture(scenes[0], look),
        isNot(RoadWorldGeometryKey.capture(scenes[1], look)),
      );
      expect(
        RoadWorldGeometryKey.capture(scenes[1], look),
        isNot(RoadWorldGeometryKey.capture(scenes[2], look)),
      );
      final faded = scenes[2].withGeometry(
        plannedPath: scenes[2].plannedPath,
        laneLines: [
          for (final l in scenes[2].laneLines)
            l.withGeometry(l.points, fade: .5),
        ],
        roadEdges: [],
      );
      final fw = RoadWorldGlb.build(faded, look).geometry;
      final colored = fw.materials
          .where(
            (m) =>
                (m['name'] as String).startsWith('KL_LaneFade') &&
                (m['extensions'] as Map?)?.containsKey('KHR_materials_unlit') ==
                    true,
          )
          .single;
      expect(colored['alphaMode'], 'BLEND');
      expect((colored['pbrMetallicRoughness'] as Map)['baseColorFactor'], [
        ...GltfSceneBuilder.linear(RoadLaneColor.changingArgb),
        1.0,
      ]);
    },
  );
  test(
    'model centerline preserves full observed extent behind lead, obeys layer and cache',
    () {
      RoadScene model(double end, {bool empty = false}) => RoadScene.fromJson({
        ...fixture.frame(),
        'plannedPath': empty
            ? []
            : [
                {'x': 4, 'y': 0},
                {'x': 20, 'y': 0},
                {'x': end, 'y': 0},
              ],
        'objects': [
          {
            'x': 12,
            'y': 0,
            'distanceMeters': 12,
            'leftMeters': 0,
            'isLead': true,
            'kind': 'vehicle',
          },
        ],
      });
      final s = model(80);
      for (final ribbonOnly in [false, true]) {
        final world = RoadWorldGlb.build(
          s,
          look,
          ribbonOnly: ribbonOnly,
        ).geometry;
        final p = world.meshes
            .singleWhere((m) => m.name == 'ModelPrediction')
            .primitives
            .single;
        final xs = [
          for (var i = 2; i < p.positions.length; i += 3) -p.positions[i],
        ];
        expect(xs.reduce((a, b) => a < b ? a : b), 4);
        expect(xs.reduce((a, b) => a > b ? a : b), 80);
        expect(world.meshes.any((m) => m.name == 'PathRibbon'), true);
        final next = model(90);
        expect(
          RoadWorldGeometryKey.capture(s, look, ribbonOnly: ribbonOnly),
          isNot(
            RoadWorldGeometryKey.capture(next, look, ribbonOnly: ribbonOnly),
          ),
        );
        expect(
          RoadWorldGlb.build(
            model(80, empty: true),
            look,
            ribbonOnly: ribbonOnly,
          ).geometry.meshes.any((m) => m.name == 'ModelPrediction'),
          false,
        );
      }
      expect(
        RoadWorldGlb.build(
          s,
          look,
          layers: const SceneLayers(path: false),
        ).geometry.meshes.any((m) => m.name == 'ModelPrediction'),
        false,
      );
    },
  );
  test(
    'CPU painter outputs actual green boundary pixels without floor fill',
    () async {
      Future<ui.Image> image(RoadScene s) async {
        final recorder = ui.PictureRecorder();
        RoadWorldPainter(
          scene: s,
          viewpoint: SceneViewpoint.topDown,
          lightweight: true,
          layers: const SceneLayers(
            path: false,
            objects: false,
            scenery: false,
          ),
        ).paint(Canvas(recorder), const Size(640, 480));
        final picture = recorder.endRecording();
        final image = await picture.toImage(640, 480);
        picture.dispose();
        return image;
      }

      final neutral = await image(fixture.scene());
      final active = await image(state(left: true, changingRight: true));
      final a = (await neutral.toByteData())!, b = (await active.toByteData())!;
      var changed = 0;
      for (var i = 0; i < a.lengthInBytes; i += 4) {
        if (a.getUint32(i) != b.getUint32(i)) changed++;
      }
      expect(changed, greaterThan(10));
      expect(
        changed,
        lessThan(640 * 480 * .04),
      ); // Thin boundaries, not adjacent floor.
      if (Platform.environment['KOVA_LANE_CAPTURE_DIR'] case final String out) {
        Directory(out).createSync(recursive: true);
        for (final e in {'neutral': neutral, 'active': active}.entries) {
          final data = await e.value.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$out/${e.key}.png',
          ).writeAsBytesSync(data!.buffer.asUint8List());
        }
      }
      neutral.dispose();
      active.dispose();
    },
  );
}
