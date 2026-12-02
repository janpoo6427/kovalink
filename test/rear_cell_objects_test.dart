import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';

// Stock rear cell cars as the kovapilot gateway sends them
// (kovapilot/gateway/radar_objects.py rear_cell_objects): approximate,
// negative ids, behind the ego in the next lane.
List<Map<String, dynamic>> _points(double left) => [
  for (var x = 0.0; x <= 120; x += 10) {'x': x, 'y': left},
];

Map<String, dynamic> _frame(List<Map<String, dynamic>> objects) => {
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
};

Map<String, dynamic> _rearCell(int id, double distance, double left) => {
  'id': id,
  'kind': 'vehicle',
  'distanceMeters': distance,
  'leftMeters': left,
  'relativeSpeedMps': 0.0,
  'lengthMeters': 4.6,
  'lane': left > 0 ? 'left' : 'right',
  'isLead': false,
  'approximate': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parses rear cell cars as approximate vehicles behind the ego', () {
    final scene = RoadScene.fromJson(
      _frame([
        _rearCell(-1, -11.6, 3.5),
        _rearCell(-2, -20.0, -3.5),
        {
          'id': 5,
          'kind': 'vehicle',
          'distanceMeters': 12.3,
          'leftMeters': 3.8,
          'lane': 'left',
        },
      ]),
    );
    final objects = scene.objects;
    expect(objects.map((o) => o.approximate), [true, true, false]);
    expect(objects.map((o) => o.id), [-1, -2, 5]);
    expect(objects.first.distanceMeters, -11.6);
    expect(objects.first.lane, TrackedObjectLane.left);
    expect(objects[1].lane, TrackedObjectLane.right);
    expect(objects.first.length, 4.6);
    expect(scene.leadObject, isNull);
  });

  test('approximate vehicles are the plain sedan whatever the id', () {
    for (final id in [-1, -2, 3, 11, 12]) {
      final object = TrackedObject(
        distanceMeters: -12,
        leftMeters: 3.5,
        relativeSpeedMps: 0,
        id: id,
        approximate: true,
      );
      expect(
        RoadWorldPainter.builtinBodyFor(object),
        same(BuiltinVehicles.sedanSet),
      );
    }
  });

  test('top-down road view paints rear cell cars', () async {
    const size = Size(400, 600);
    final scene = RoadScene.fromJson(
      _frame([_rearCell(-1, -11.6, 3.5), _rearCell(-2, -20.0, -3.5)]),
    );
    final recorder = ui.PictureRecorder();
    RoadWorldPainter(
      scene: scene,
      layers: const SceneLayers(scenery: false),
      viewpoint: SceneViewpoint.topDown,
    ).paint(Canvas(recorder), size);
    final image = await recorder.endRecording().toImage(400, 600);
    expect(image.width, 400);
  });
}
