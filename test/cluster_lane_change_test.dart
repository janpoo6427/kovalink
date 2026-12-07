import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/target_lane_floor.dart';
import 'package:kovalink/src/models/road_lane_color.dart';
import 'package:kovalink/src/models/road_geometry_smoother.dart';
import 'package:kovalink/src/gpu_scene/road_world_glb.dart';
import 'package:kovalink/src/gpu_scene/scene_look.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_theme.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';
import 'telemetry_freshness_test.dart' as live;

Map<String, dynamic> state({bool left = false, bool right = false}) => {
  'leftArrow': left,
  'rightArrow': right,
  'leftTargetLane': left,
  'rightTargetLane': right,
};
Map<String, dynamic> frame({
  Object? cluster,
  int ms = 100,
  bool indexed = true,
}) => {
  'schemaVersion': 2,
  'monotonicTimeNanos': ms * 1000000,
  'modelFrameId': 10,
  'speedMps': 20,
  'engaged': true,
  'leftBlinker': false,
  'rightBlinker': true,
  'clusterLaneChange': ?cluster,
  'plannedPath': [
    for (final x in [0, 30, 100]) {'x': x, 'y': 0},
  ],
  'laneLines': [
    for (var i = 0; i < 4; i++)
      {
        if (indexed) 'index': i,
        'probability': 1,
        'color': 'white',
        'style': 'dashed',
        'points': [
          for (final x in [0, 30, 100])
            {
              'x': x,
              'y': [5.4, 1.8, -1.8, -5.4][i],
            },
        ],
      },
  ],
  'objects': [],
};
RoadScene scene({Object? cluster, bool indexed = true}) =>
    RoadScene.fromJson(frame(cluster: cluster, indexed: indexed));
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'malformed present fields neutralize whole object including valid opposite eligibility',
    () {
      for (final key in [
        'leftArrow',
        'rightArrow',
        'leftTargetLane',
        'rightTargetLane',
        'leftAvailable',
        'rightAvailable',
      ]) {
        for (final value in [null, 'true', 1, [], {}]) {
          final s = scene(
            cluster: {
              ...state(left: true),
              'leftAvailable': true,
              'rightAvailable': true,
              key: value,
            },
          );
          expect(s.clusterLaneChange, isNull, reason: '$key=$value');
          expect(s.targetLaneSide, isNull);
          expect(TargetLaneFloor.forScene(s), isEmpty);
        }
      }
      final s = scene(
        cluster: {
          ...state(left: true, right: true),
          'leftAvailable': true,
          'rightAvailable': true,
        },
      );
      expect(s.clusterLaneChange, isNull);
      expect(TargetLaneFloor.forScene(s), isEmpty);
    },
  );
  test(
    'explicit false generates no floor and has identical GPU output to unknown',
    () {
      final neutral = scene();
      final off = scene(
        cluster: {...state(), 'leftAvailable': false, 'rightAvailable': false},
      );
      final look = SceneLook.resolve(SceneTheme.clear, RoadType.unknown);
      expect(TargetLaneFloor.forScene(off), isEmpty);
      expect(
        RoadWorldGlb.build(off, look).glb,
        RoadWorldGlb.build(neutral, look).glb,
      );
      final progress = scene(
        cluster: {
          ...state(left: true),
          'leftAvailable': false,
          'rightAvailable': false,
        },
      );
      expect(TargetLaneFloor.forScene(progress).single.changing, true);
    },
  );

  test(
    'progress clears independently while opposite eligibility survives, then stale clears all',
    () {
      final smoother = RoadGeometrySmoother();
      for (final left in [true, false]) {
        final progress = smoother.apply(
          scene(
            cluster: {
              ...state(left: left, right: !left),
              'leftAvailable': true,
              'rightAvailable': true,
            },
          ),
        );
        expect(
          TargetLaneFloor.forScene(
            progress,
          ).where((f) => f.changing).single.side,
          left ? LaneChangeSide.left : LaneChangeSide.right,
        );
        final availableOnly = smoother.apply(
          scene(
            cluster: {
              ...state(),
              'leftAvailable': true,
              'rightAvailable': true,
            },
          ),
        );
        expect(
          TargetLaneFloor.forScene(
            availableOnly,
          ).every((f) => !f.changing && f.opacity == .14),
          true,
        );
        final partial = smoother.apply(
          scene(
            cluster: {
              ...state(),
              if (left) 'rightAvailable': true else 'leftAvailable': true,
            },
          ),
        );
        expect(
          TargetLaneFloor.forScene(partial).single.side,
          left ? LaneChangeSide.right : LaneChangeSide.left,
        );
        expect(
          TargetLaneFloor.forScene(smoother.apply(RoadScene.unavailable)),
          isEmpty,
        );
      }
    },
  );

  test(
    'independent availability combinations, legacy four fields and malformed sides',
    () {
      for (final left in [true, false]) {
        for (final right in [true, false]) {
          final s = scene(
            cluster: {
              ...state(),
              'leftAvailable': left,
              'rightAvailable': right,
            },
          );
          expect(s.laneChangeAvailable(LaneChangeSide.left), left);
          expect(s.laneChangeAvailable(LaneChangeSide.right), right);
          final floors = TargetLaneFloor.forScene(s).toList();
          expect(floors.map((f) => f.side), [
            if (left) LaneChangeSide.left,
            if (right) LaneChangeSide.right,
          ]);
          expect(floors.every((f) => f.available == true), true);
          expect(floors.every((f) => !f.changing), true);
        }
      }
      final malformed = scene(
        cluster: {...state(), 'leftAvailable': 'true', 'rightAvailable': true},
      );
      expect(malformed.laneChangeAvailable(LaneChangeSide.left), isNull);
      expect(malformed.laneChangeAvailable(LaneChangeSide.right), isNull);
      expect(TargetLaneFloor.forScene(malformed), isEmpty);
      final legacy = scene(cluster: state(left: true));
      expect(legacy.laneChangeAvailable(LaneChangeSide.left), isNull);
      expect(legacy.targetLaneSide, LaneChangeSide.left);
      final contradiction = scene(
        cluster: {...state(left: true, right: true), 'leftAvailable': true},
      );
      expect(contradiction.targetLaneSide, isNull);
      expect(contradiction.laneChangeAvailable(LaneChangeSide.left), isNull);
    },
  );
  test(
    'progress overrides availability intensity and state-only material updates',
    () {
      final look = SceneLook.resolve(SceneTheme.clear, RoadType.unknown);
      final eligible = scene(
        cluster: {...state(), 'leftAvailable': true, 'rightAvailable': false},
      );
      final changing = scene(
        cluster: {
          ...state(left: true),
          'leftAvailable': true,
          'rightAvailable': false,
        },
      );
      final a = TargetLaneFloor.forScene(eligible).first;
      final b = TargetLaneFloor.forScene(changing).first;
      expect(b.opacity, greaterThan(a.opacity));
      expect(b.changing, true);
      final key = RoadWorldGeometryKey.capture(eligible, look);
      for (final s in [
        scene(),
        changing,
        scene(
          cluster: {...state(), 'leftAvailable': false, 'rightAvailable': true},
        ),
      ]) {
        expect(RoadWorldGeometryKey.capture(s, look), isNot(key));
      }
      final smooth = RoadGeometrySmoother();
      smooth.apply(eligible);
      final absent = smooth.apply(scene());
      expect(absent.laneLines, isNotEmpty);
      expect(TargetLaneFloor.forScene(absent), isEmpty);
    },
  );
  test(
    'strict optional wire contract fails closed without changing raw blinkers',
    () {
      for (final value in [
        null,
        false,
        [],
        {},
        {'leftTargetLane': true},
        {...state(left: true), 'rightArrow': 1},
        {...state(left: true), 'leftArrow': 'true'},
        state(left: true, right: true),
      ]) {
        final s = scene(cluster: value);
        expect(s.clusterLaneChange, isNull, reason: '$value');
        expect(s.targetLaneSide, isNull);
        expect(s.leftBlinker, false);
        expect(s.rightBlinker, true);
        expect(s.speedMps, 20);
        expect(s.laneLines.every((l) => l.color == LaneLineColor.white), true);
      }
      final hazards = scene(
        cluster: {...state(), 'leftArrow': true, 'rightArrow': true},
      );
      expect(hazards.clusterLaneChange!.leftArrow, true);
      expect(hazards.clusterLaneChange!.rightArrow, true);
      expect(hazards.targetLaneSide, isNull);
    },
  );
  test('no target inferred from autoLaneChange or blinkers', () {
    final s = RoadScene.fromJson({
      ...frame(),
      'autoLaneChange': {'phase': 'laneChangeStarting', 'direction': 'left'},
    });
    expect(s.targetLaneSide, isNull);
    expect(TargetLaneFloor.fromScene(s), isNull);
  });
  test(
    'adjacent floor uses left-positive bounds and excludes ego/boundaries',
    () {
      for (final indexed in [true, false]) {
        final left = TargetLaneFloor.fromScene(
          scene(cluster: state(left: true), indexed: indexed),
        )!;
        final right = TargetLaneFloor.fromScene(
          scene(cluster: state(right: true), indexed: indexed),
        )!;
        expect(left.leftAt(10), closeTo(5.24, .001));
        expect(left.rightAt(10), closeTo(1.96, .001));
        expect(right.leftAt(10), closeTo(-1.96, .001));
        expect(right.rightAt(10), closeTo(-5.24, .001));
      }
      final f = frame(cluster: state(left: true));
      (f['laneLines'] as List).removeAt(0);
      expect(TargetLaneFloor.fromScene(RoadScene.fromJson(f)), isNull);
    },
  );
  test('current metadata clears while repeated model frame keeps geometry', () {
    final smoother = RoadGeometrySmoother();
    final a = smoother.apply(
      RoadScene.fromJson(frame(cluster: state(left: true))),
    );
    expect(a.targetLaneSide, LaneChangeSide.left);
    final b = smoother.apply(RoadScene.fromJson(frame(ms: 150)));
    expect(b.laneLines, isNotEmpty);
    expect(b.targetLaneSide, isNull);
    expect(TargetLaneFloor.fromScene(b), isNull);
    final unavailable = smoother.apply(RoadScene.unavailable);
    expect(unavailable.targetLaneSide, isNull);
  });
  test('state-only GPU key and boundary paint changes; no floor', () {
    final look = SceneLook.resolve(SceneTheme.clear, RoadType.unknown);
    final neutral = scene();
    for (final side in [state(left: true), state(right: true)]) {
      final active = scene(cluster: side);
      expect(
        RoadWorldGeometryKey.capture(active, look),
        isNot(RoadWorldGeometryKey.capture(neutral, look)),
      );
      final world = RoadWorldGlb.build(active, look).geometry;
      expect(
        world.meshes.where((m) => m.name.startsWith('TargetLaneFloor_')),
        isEmpty,
      );
      final material = world.materials.indexWhere(
        (m) => m['name'] == 'KL_LaneChanging',
      );
      final mesh = world.meshes.singleWhere(
        (m) => m.primitives.single.material == material,
      );
      final positions = mesh.primitives.single.positions;
      final xs = [for (var i = 0; i < positions.length; i += 3) positions[i]];
      final expected = side['leftTargetLane'] == true ? -1.8 : 1.8;
      expect(xs.every((x) => (x - expected).abs() < .08), true);
      expect(
        active.laneLines.map((l) => RoadLaneColor.overrideArgb(active, l)),
        [
          null,
          if (side['leftTargetLane'] == true)
            RoadLaneColor.changingArgb
          else
            null,
          if (side['rightTargetLane'] == true)
            RoadLaneColor.changingArgb
          else
            null,
          null,
        ],
      );
    }
    expect(
      RoadWorldGlb.build(
        neutral,
        look,
      ).geometry.meshes.where((m) => m.name.startsWith('TargetLaneFloor_')),
      isEmpty,
    );
  });
  test('live missing, timeout and disconnect clear confirmed state', () async {
    final (c, ws) = await live.connect();
    await live.send(c, ws, frame(cluster: state(left: true)));
    expect(c.scene.targetLaneSide, LaneChangeSide.left);
    await live.send(c, ws, frame(ms: 150));
    expect(c.scene.targetLaneSide, isNull);
    await live.send(c, ws, frame(cluster: state(right: true), ms: 200));
    final expired = Completer<void>();
    c.addListener(() {
      if (c.telemetryStale && !expired.isCompleted) expired.complete();
    });
    await expired.future.timeout(const Duration(seconds: 3));
    expect(c.scene.targetLaneSide, isNull);
    await live.send(c, ws, frame(cluster: state(left: true), ms: 1500));
    c.disconnect();
    expect(c.scene.targetLaneSide, isNull);
  });
  test('demo has explicit short starting stage, off before and after', () {
    final demo = DemoDriveScenario();
    expect(demo.sceneAt(const Duration(seconds: 52)).targetLaneSide, isNull);
    expect(
      demo.sceneAt(const Duration(seconds: 54)).targetLaneSide,
      LaneChangeSide.left,
    );
    expect(demo.sceneAt(const Duration(seconds: 56)).targetLaneSide, isNull);
    expect(
      TargetLaneFloor.fromScene(demo.sceneAt(const Duration(seconds: 54))),
      isNotNull,
    );
  });
}
