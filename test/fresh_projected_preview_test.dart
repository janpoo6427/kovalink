import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_presentation_catalog.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projected_asset.dart';
import 'package:kovalink/src/models/road_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  RoadScene sample() => RoadScene(
    monotonicTimeNanos: 1,
    speedMps: 0,
    setSpeedMps: 0,
    steeringAngleDegrees: 0,
    engaged: true,
    plannedPath: List.generate(
      51,
      (i) => ScenePoint(forwardMeters: i * 2.0, leftMeters: 0),
    ),
    leftLane: List.generate(
      51,
      (i) => ScenePoint(forwardMeters: i * 2.0, leftMeters: 2),
    ),
    rightLane: List.generate(
      51,
      (i) => ScenePoint(forwardMeters: i * 2.0, leftMeters: -2),
    ),
    objects: [
      for (final e in FreshPresentationStyle.values.indexed)
        TrackedObject(
          distanceMeters: const [14.0, 14.0, 28.0, 8.0, 32.0, 9.0][e.$1],
          leftMeters: const [-4.0, 0.0, 4.2, -4.8, -6.5, 4.7][e.$1],
          motionHeadingRadians: e.$1 == 3
              ? .55
              : e.$1 == 4
              ? -.18
              : 0,
          relativeSpeedMps: 0,
          id: e.$1,
          kind: TrackedObjectKind.unknown,
          lengthMeters: FreshProjectedAsset(e.$2).dimensions.$1,
          widthMeters: FreshProjectedAsset(e.$2).dimensions.$2,
          heightMeters: FreshProjectedAsset(e.$2).dimensions.$3,
        ),
    ],
  );
  Future<List<int>> render(RoadScene scene, bool preview, {String? out}) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final painter = preview
        ? FreshRoadPainter.syntheticPreview(
            scene: scene,
            night: false,
            styles: {
              for (final e in FreshPresentationStyle.values.indexed) e.$1: e.$2,
            },
          )
        : FreshRoadPainter(scene: scene, night: false);
    painter.paint(c, const Size(1280, 800));
    final p = rec.endRecording(), image = await p.toImage(1280, 800);
    final b = (await image.toByteData())!.buffer.asUint8List().toList();
    if (out != null) {
      File(out).writeAsBytesSync(
        (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List(),
      );
    }
    image.dispose();
    p.dispose();
    return b;
  }

  test(
    'explicit preview styles do not reclassify raw unknown objects',
    () async {
      final s = sample();
      final original = s.objects
          .map((o) => (o.id, o.kind, o.distanceMeters, o.leftMeters))
          .toList();
      final baseline = await render(s, false);
      final preview = await render(
        s,
        true,
        out: Platform.environment['FRESH_PROJECTED_OUT'],
      );
      expect(preview, isNot(equals(baseline)));
      expect(await render(s, false), equals(baseline));
      expect(
        s.objects
            .map((o) => (o.id, o.kind, o.distanceMeters, o.leftMeters))
            .toList(),
        original,
      );
      expect(
        s.objects.every((o) => o.kind == TrackedObjectKind.unknown),
        isTrue,
      );
    },
  );
}
