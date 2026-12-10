import 'dart:ui' as ui;
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/models/road_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const size = Size(800, 600);
  const point = ScenePoint(forwardMeters: 12, leftMeters: 0);
  test('camera preserves left-positive orientation and perspective depth', () {
    final p = FreshProjection(size);
    final center = p.project(point)!;
    final left = p.project(const ScenePoint(forwardMeters: 12, leftMeters: 2))!;
    final far = p.project(const ScenePoint(forwardMeters: 80, leftMeters: 0))!;
    expect(left.dx, lessThan(center.dx));
    expect(far.dy, lessThan(center.dy));
    expect(
      p.project(const ScenePoint(forwardMeters: -100, leftMeters: 0)),
      isNull,
    );
    expect(
      p.project(const ScenePoint(forwardMeters: double.nan, leftMeters: 0)),
      isNull,
    );
  });
  test('near plane clips fragments and polygons before projection', () {
    final p = FreshProjection(size);
    const hidden = ScenePoint(forwardMeters: -30, leftMeters: 1);
    expect(p.segment(hidden, hidden), isNull);
    final clipped = p.segment(hidden, point)!;
    final reversed = p.segment(point, hidden)!;
    expect((clipped.$1 - reversed.$2).distance, lessThan(1e-5));
    expect((clipped.$2 - reversed.$1).distance, lessThan(1e-5));
    final polygon = p.polygon([
      hidden,
      point,
      const ScenePoint(forwardMeters: 12, leftMeters: -1),
    ]);
    expect(polygon.length, greaterThanOrEqualTo(3));
    expect(polygon.every((v) => v.dx.isFinite && v.dy.isFinite), isTrue);
  });
  test(
    'bounded batches preserve EVERY source segment including sharp corners',
    () {
      final points = List.generate(
        10003,
        (i) => ScenePoint(
          forwardMeters: i * .1,
          leftMeters: i.isEven ? -5 : 5,
          upMeters: i % 13 * .1,
        ),
      );
      final pairs = <(ScenePoint, ScenePoint)>[];
      for (final batch in freshGeometryBatches(points)) {
        expect(batch.length, lessThanOrEqualTo(97));
        for (var i = 1; i < batch.length; i++) {
          pairs.add((batch[i - 1], batch[i]));
        }
      }
      expect(pairs.length, points.length - 1);
      for (var i = 0; i < pairs.length; i++) {
        expect(identical(pairs[i].$1, points[i]), isTrue);
        expect(identical(pairs[i].$2, points[i + 1]), isTrue);
      }
    },
  );
  RoadScene scene(
    List<TrackedObject> objects, {
    double steering = 0,
    List<TrackedObject>? displayObjects,
  }) => RoadScene(
    monotonicTimeNanos: 1,
    speedMps: 10,
    setSpeedMps: 10,
    steeringAngleDegrees: steering,
    engaged: true,
    plannedPath: const [
      ScenePoint(forwardMeters: 0, leftMeters: 0),
      ScenePoint(forwardMeters: 100, leftMeters: 6),
    ],
    leftLane: const [
      ScenePoint(forwardMeters: 0, leftMeters: 2),
      ScenePoint(forwardMeters: 100, leftMeters: 8),
    ],
    rightLane: const [
      ScenePoint(forwardMeters: 0, leftMeters: -2),
      ScenePoint(forwardMeters: 100, leftMeters: 4),
    ],
    objects: objects,
    displayObjects: displayObjects,
  );
  Future<List<int>> pixels(RoadScene scene, {bool night = false}) async {
    final recorder = ui.PictureRecorder();
    FreshRoadPainter(scene: scene, night: night).paint(Canvas(recorder), size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(800, 600);
    final bytes = (await image.toByteData())!.buffer.asUint8List().toList();
    image.dispose();
    picture.dispose();
    return bytes;
  }

  test(
    'raw inputs immutable; no object cap; explicit empty display respected; steering ignored',
    () async {
      final objects = List.generate(
        24,
        (i) => TrackedObject(
          distanceMeters: 20 + i * 3,
          leftMeters: 0,
          relativeSpeedMps: 0,
          id: i,
        ),
      );
      final before = await pixels(scene(objects));
      final added = [
        ...objects,
        const TrackedObject(
          distanceMeters: 13,
          leftMeters: 4,
          relativeSpeedMps: 0,
          id: 999,
          isLead: true,
          brakeLights: true,
        ),
      ];
      expect(await pixels(scene(added)), isNot(equals(before)));
      expect(await pixels(scene(objects, steering: 95)), equals(before));
      expect(
        await pixels(scene(objects, displayObjects: const [])),
        equals(await pixels(scene([]))),
      );
      expect(
        objects.map((o) => o.id),
        orderedEquals(List.generate(24, (i) => i)),
      );
      expect(objects.first.distanceMeters, 20);
    },
  );
  test('optional own visual inspection capture', () async {
    final output = Platform.environment['FRESH_INSPECT_OUT'];
    if (output == null) return;
    final objects = [
      for (var i = 0; i < TrackedObjectKind.values.length; i++)
        TrackedObject(
          distanceMeters: 12 + (i ~/ 3) * 16,
          leftMeters: (i % 3 - 1) * 4.0,
          relativeSpeedMps: 0,
          kind: TrackedObjectKind.values[i],
          id: i,
          isLead: i == 0,
          brakeLights: i == 0,
        ),
    ];
    for (final night in [false, true]) {
      final rec = ui.PictureRecorder();
      FreshRoadPainter(
        scene: scene(objects),
        night: night,
      ).paint(Canvas(rec), size);
      final picture = rec.endRecording();
      final image = await picture.toImage(800, 600);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File(
        '$output-${night ? 'night' : 'day'}.png',
      ).writeAsBytesSync(bytes.buffer.asUint8List());
      image.dispose();
      picture.dispose();
    }
  });
  test('all six raw kinds are distinct, day and night render', () async {
    final outputs = <List<int>>[];
    for (final kind in TrackedObjectKind.values) {
      outputs.add(
        await pixels(
          scene([
            TrackedObject(
              distanceMeters: 14,
              leftMeters: 0,
              relativeSpeedMps: 0,
              kind: kind,
            ),
          ]),
        ),
      );
    }
    for (var i = 0; i < outputs.length; i++) {
      for (var j = i + 1; j < outputs.length; j++) {
        expect(outputs[i], isNot(equals(outputs[j])));
      }
    }
    expect(
      await pixels(scene([]), night: true),
      isNot(equals(await pixels(scene([])))),
    );
  });
}
