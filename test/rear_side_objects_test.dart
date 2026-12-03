import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_object_filter.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';

// kova_linkrear_1130 (janpoo 2026-11-30 08:19): the chase view hid every
// car more than 6 m behind the ego, so the kovapilot rear cell cars (front
// the cell distance behind a 5 m ego, 4.6 m long: 9.6 m to 34.6 m behind)
// never showed. Side-lane cars behind are drawn now while on screen.
// KOVA: 뒤따라 보기에서 옆 차로 뒤 차(측후방 칸 차)도 그림.

TrackedObject _car(
  double distance,
  double left, {
  TrackedObjectLane? lane,
  bool approximate = true,
}) => TrackedObject(
  distanceMeters: distance,
  leftMeters: left,
  relativeSpeedMps: 0,
  lengthMeters: 4.6,
  lane:
      lane ??
      (left > 1.75
          ? TrackedObjectLane.left
          : left < -1.75
          ? TrackedObjectLane.right
          : TrackedObjectLane.ego),
  approximate: approximate,
);

// The phone and tablet screens of the road view, at city and highway speed.
const _sizes = [Size(412, 915), Size(915, 412), Size(800, 1280)];
const _speeds = [8.0, 25.0];

List<Map<String, dynamic>> _points(double left) => [
  for (var x = 0.0; x <= 120; x += 10) {'x': x, 'y': left},
];

Map<String, dynamic> _json(double distance, double left) => {
  'id': -1,
  'kind': 'vehicle',
  'distanceMeters': distance,
  'leftMeters': left,
  'relativeSpeedMps': 0.0,
  'lengthMeters': 4.6,
  'lane': left > 1.75 ? 'left' : (left < -1.75 ? 'right' : 'ego'),
  'isLead': false,
  'approximate': true,
};

RoadScene _scene(List<Map<String, dynamic>> objects) => RoadScene.fromJson({
  'schemaVersion': 2,
  'monotonicTimeNanos': 0,
  'speedMps': 25,
  'gear': 'drive',
  'engaged': true,
  'plannedPath': _points(0),
  'laneLines': [
    {'index': 0, 'probability': 0.6, 'points': _points(5.4)},
    {'index': 1, 'probability': 0.9, 'points': _points(1.8)},
    {'index': 2, 'probability': 0.9, 'points': _points(-1.8)},
    {'index': 3, 'probability': 0.6, 'points': _points(-5.4)},
  ],
  'objects': objects,
});

Future<Uint8List> _paint(RoadScene scene, SceneViewpoint viewpoint) async {
  const size = Size(412, 915);
  final recorder = ui.PictureRecorder();
  RoadWorldPainter(
    scene: scene,
    layers: const SceneLayers(scenery: false),
    viewpoint: viewpoint,
  ).paint(Canvas(recorder), size);
  final image = await recorder.endRecording().toImage(412, 915);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return bytes!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SceneObjectFilter in the chase view', () {
    for (final size in _sizes) {
      for (final speed in _speeds) {
        final camera = SceneDirector.chaseCamera(size, speed);
        final label = '${size.width.toInt()}x${size.height.toInt()} $speed m/s';

        test('$label: nearest rear cell cars (9.6 m behind) are drawn', () {
          for (final left in [3.5, -3.5]) {
            expect(
              SceneObjectFilter.draws(
                _car(-9.6, left),
                SceneViewpoint.chase,
                camera,
              ),
              isTrue,
              reason: 'left $left',
            );
          }
        });

        test('$label: the blind-spot car and cars ahead stay drawn', () {
          for (final o in [
            _car(-5.6, 3.5),
            _car(-5.6, -3.5),
            _car(12, 0, approximate: false),
            _car(-6, 0),
          ]) {
            expect(
              SceneObjectFilter.draws(o, SceneViewpoint.chase, camera),
              isTrue,
            );
          }
        });

        test('$label: ego-lane cars more than 6 m behind stay hidden', () {
          for (final o in [
            _car(-9.6, 0),
            _car(-7, 1.2, lane: TrackedObjectLane.left),
            _car(-12, 0.4, approximate: false),
          ]) {
            expect(
              SceneObjectFilter.draws(o, SceneViewpoint.chase, camera),
              isFalse,
            );
          }
        });

        test('$label: side cars behind the chase camera are left out', () {
          // Close framing puts the eye 7.8–9 m behind the ego rear bumper.
          final eyeX = camera.eye.x;
          expect(eyeX, closeTo(-4.5 - (7.8 + 1.2 * (speed / 30)), 1e-9));
          for (final left in [3.5, -3.5]) {
            expect(
              SceneObjectFilter.draws(
                _car(-34.6, left),
                SceneViewpoint.chase,
                camera,
              ),
              isFalse,
            );
            expect(
              SceneObjectFilter.draws(
                _car(eyeX - 1, left),
                SceneViewpoint.chase,
                camera,
              ),
              isFalse,
            );
          }
        });
      }
    }

    test('a side car beside the camera is out of the field of view', () {
      final camera = SceneDirector.chaseCamera(const Size(412, 915), 25);
      // front 1 m ahead of the eye, 3.5 m to the side: not on screen
      expect(
        SceneObjectFilter.onScreen(_car(camera.eye.x - 3.6, 3.5), camera),
        isFalse,
      );
    });
  });

  test('driver view: cars behind the driver are not drawn', () {
    final camera = SceneCamera.forViewpoint(
      SceneViewpoint.driver,
      const Size(412, 915),
      EgoVehicleProfile.builtIn,
    );
    for (final left in [3.5, -3.5]) {
      expect(
        SceneObjectFilter.draws(
          _car(-9.6, left),
          SceneViewpoint.driver,
          camera,
        ),
        isFalse,
      );
    }
  });

  test('top-down draws every car', () {
    final camera = SceneCamera.forViewpoint(
      SceneViewpoint.topDown,
      const Size(412, 915),
      EgoVehicleProfile.builtIn,
    );
    for (final o in [_car(-9.6, 3.5), _car(-9.6, 0), _car(-34.6, -3.5)]) {
      expect(
        SceneObjectFilter.draws(o, SceneViewpoint.topDown, camera),
        isTrue,
      );
    }
  });

  test(
    'software chase view paints a rear cell car, not an ego-lane one',
    () async {
      final empty = await _paint(_scene(const []), SceneViewpoint.chase);
      final side = await _paint(
        _scene([_json(-9.6, 3.5)]),
        SceneViewpoint.chase,
      );
      final egoLane = await _paint(
        _scene([_json(-9.6, 0)]),
        SceneViewpoint.chase,
      );
      final far = await _paint(
        _scene([_json(-34.6, 3.5)]),
        SceneViewpoint.chase,
      );
      expect(listEquals(empty, side), isFalse);
      expect(listEquals(empty, egoLane), isTrue);
      expect(listEquals(empty, far), isTrue);
    },
  );
}
