import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/road_geometry_smoother.dart';

List<Map<String, Object>> pts(double y) => [
  for (final x in [0, 10, 30, 60, 100]) {'x': x, 'y': y},
];
Map<String, dynamic> frame(
  int ms, {
  int? id,
  bool geometry = true,
  bool path = true,
}) => {
  'schemaVersion': 2,
  'monotonicTimeNanos': ms * 1000000,
  'speedMps': 20,
  'modelFrameId': ?id,
  if (geometry) ...{
    if (path) 'plannedPath': pts(1),
    'laneLines': [
      {'index': 1, 'probability': 0.9, 'points': pts(2.8)},
      {'index': 2, 'probability': 0.9, 'points': pts(-0.8)},
    ],
    'roadEdges': [pts(7), pts(-7)],
    'roadEdgeStds': [0.5, 0.5],
  },
};
RoadScene parse(Map<String, dynamic> f) => RoadScene.fromJson(f);
void main() {
  for (final allMissing in [true, false]) {
    test('expired partial path cannot revive from cached id: $allMissing', () {
      final s = RoadGeometrySmoother();
      s.apply(parse(frame(0, id: 4)));
      expect(
        s.apply(parse(frame(250, id: 4, path: false))).plannedPath,
        isEmpty,
      );
      expect(
        s.apply(parse(frame(300, id: 4, geometry: !allMissing))).plannedPath,
        isEmpty,
      );
      expect(s.apply(parse(frame(350, id: 5))).plannedPath, isNotEmpty);
    });
  }

  test('explicit path removal wins over repeated source id', () {
    final s = RoadGeometrySmoother();
    s.apply(parse(frame(0, id: 4)));
    expect(
      s.apply(parse({...frame(50, id: 4), 'plannedPath': []})).plannedPath,
      isEmpty,
    );
    expect(s.apply(parse(frame(100, id: 4, path: false))).plannedPath, isEmpty);
    expect(s.apply(parse(frame(150, id: 5))).plannedPath, isNotEmpty);
  });
  test('repeated source cannot renew partial omitted path hold', () {
    final s = RoadGeometrySmoother();
    s.apply(parse(frame(0, id: 4)));
    expect(
      s.apply(parse(frame(200, id: 4, path: false))).plannedPath,
      isNotEmpty,
    );
    expect(s.apply(parse(frame(250, id: 4, path: false))).plannedPath, isEmpty);
  });

  test('omitted partial path held200ms without extending deadline', () {
    final s = RoadGeometrySmoother();
    s.apply(parse(frame(0)));
    for (final t in [50, 100, 200]) {
      expect(s.apply(parse(frame(t, path: false))).plannedPath, isNotEmpty);
    }
    final out = s.apply(parse(frame(250, path: false)));
    expect(out.plannedPath, isEmpty);
    expect(out.laneLines, isNotEmpty);
    expect(s.apply(parse(frame(300))).plannedPath, isNotEmpty);
  });
  test('explicit empty path clears immediately and cannot resurrect', () {
    final s = RoadGeometrySmoother();
    s.apply(parse(frame(0)));
    expect(
      s.apply(parse({...frame(50), 'plannedPath': []})).plannedPath,
      isEmpty,
    );
    expect(s.apply(parse(frame(100, path: false))).plannedPath, isEmpty);
  });
  test('explicit empty whole model clears immediately', () {
    final s = RoadGeometrySmoother();
    s.apply(parse(frame(0)));
    final out = s.apply(
      parse({
        ...frame(50, geometry: false),
        'plannedPath': [],
        'laneLines': [],
        'roadEdges': [],
      }),
    );
    expect(out.plannedPath, isEmpty);
    expect(out.laneLines, isEmpty);
  });
  test('missing whole geometry holds500ms then clears', () {
    final s = RoadGeometrySmoother();
    s.apply(parse(frame(0)));
    expect(s.apply(parse(frame(500, geometry: false))).plannedPath, isNotEmpty);
    expect(s.apply(parse(frame(550, geometry: false))).plannedPath, isEmpty);
  });
  test('repeated frame expires and cannot resurrect until new source id', () {
    final s = RoadGeometrySmoother();
    s.apply(parse(frame(0, id: 8)));
    expect(s.apply(parse(frame(500, id: 8))).plannedPath, isNotEmpty);
    for (final t in [550, 600, 700, 2000]) {
      final out = s.apply(parse(frame(t, id: 8)));
      expect(out.plannedPath, isEmpty);
      expect(out.laneLines, isEmpty);
      expect(out.roadEdges, isEmpty);
    }
    expect(s.apply(parse(frame(2050, id: 9))).plannedPath, isNotEmpty);
  });
  test('reset cannot hold prior connection geometry', () {
    final s = RoadGeometrySmoother();
    s.apply(parse(frame(0)));
    s.reset();
    expect(s.apply(parse(frame(50, path: false))).plannedPath, isEmpty);
  });
  test(
    'display hold does not alter current object absence and disengagement',
    () {
      final s = RoadGeometrySmoother();
      s.apply(parse({...frame(0), 'engaged': true}));
      final out = s.apply(
        parse({...frame(50, path: false), 'engaged': false, 'objects': []}),
      );
      expect(out.plannedPath, isNotEmpty);
      expect(out.engaged, false);
      expect(out.objects, isEmpty);
    },
  );
}
