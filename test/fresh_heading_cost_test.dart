import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projected_asset.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_presentation_catalog.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/models/road_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('four headings shared metric contact sheet', () async {
    final output = Platform.environment['FRESH_HEADING_OUT'];
    if (output == null) return;
    final font = FontLoader('HeadingFont')
      ..addFont(
        File(
          '/usr/share/fonts/google-noto-vf/NotoSans[wght].ttf',
        ).readAsBytes().then((b) => ByteData.sublistView(b)),
      );
    await font.load();
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(
      const Rect.fromLTWH(0, 0, 1440, 1040),
      Paint()..color = const Color(0xfff4f5f6),
    );
    void label(String s, Offset at) {
      final p = TextPainter(
        text: TextSpan(
          text: s,
          style: const TextStyle(
            fontFamily: 'HeadingFont',
            fontSize: 15,
            color: Color(0xff26313b),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(c, at);
    }

    for (var row = 0; row < 4; row++) {
      final yaw = [0.0, math.pi / 2, -math.pi / 2, math.pi][row];
      for (final e in FreshPresentationStyle.values.indexed) {
        final x = e.$1 * 240.0, y = row * 260.0;
        c.save();
        c.translate(x, y);
        c.clipRect(const Rect.fromLTWH(0, 0, 240, 260));
        final asset = FreshProjectedAsset(e.$2);
        final (l, w, h) = asset.dimensions;
        final camera = FreshProjection(const Size(240, 210));
        ScenePoint v(double a, double b, double z) => ScenePoint(
          forwardMeters: 4 + (a - l / 2) * math.cos(yaw) - b * math.sin(yaw),
          leftMeters: (a - l / 2) * math.sin(yaw) + b * math.cos(yaw),
          upMeters: z,
        );
        final center = camera.project(v(l / 2, 0, h / 2))!;
        final zoom = math.min(3.8, 150 / (math.max(l, w) * 10));
        c.save();
        c.translate(120, 105);
        c.scale(zoom);
        c.translate(-center.dx, -center.dy);
        asset.paint(
          c,
          (a, b, z) => camera.project(v(a, b, z)),
          depth: (a, b, z) => camera.depth(v(a, b, z)),
        );
        c.restore();
        label(
          '${e.$2.name} / ${row == 0
              ? '0'
              : row == 1
              ? '+90'
              : row == 2
              ? '-90'
              : '180'}',
          const Offset(10, 225),
        );
        c.restore();
      }
    }
    final pic = rec.endRecording(), im = await pic.toImage(1440, 1040);
    File(output).writeAsBytesSync(
      (await im.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List(),
    );
    im.dispose();
    pic.dispose();
  });
  test('synthetic API day night CPU recording percentiles only', () {
    for (final night in [false, true]) {
      final times = <double>[];
      for (var frame = 0; frame < 220; frame++) {
        final s = RoadScene(
          monotonicTimeNanos: frame,
          speedMps: 0,
          setSpeedMps: 0,
          steeringAngleDegrees: 0,
          engaged: true,
          plannedPath: const [],
          leftLane: const [],
          rightLane: const [],
          objects: [
            for (final e in FreshPresentationStyle.values.indexed)
              TrackedObject(
                distanceMeters: 12 + (e.$1 ~/ 3) * 16,
                leftMeters: (e.$1 % 3 - 1) * 4.0,
                relativeSpeedMps: 0,
                kind: TrackedObjectKind.unknown,
                motionHeadingRadians: frame / 220 * math.pi * 2,
                lengthMeters: FreshProjectedAsset(e.$2).dimensions.$1,
                widthMeters: FreshProjectedAsset(e.$2).dimensions.$2,
                heightMeters: FreshProjectedAsset(e.$2).dimensions.$3,
              ),
          ],
        );
        final rec = ui.PictureRecorder(), sw = Stopwatch()..start();
        FreshRoadPainter.syntheticPreview(
          scene: s,
          night: night,
          styles: {
            for (final e in FreshPresentationStyle.values.indexed) e.$1: e.$2,
          },
        ).paint(Canvas(rec), const Size(960, 640));
        final p = rec.endRecording();
        sw.stop();
        p.dispose();
        if (frame >= 20) times.add(sw.elapsedMicroseconds / 1000);
      }
      times.sort(); // ignore: avoid_print
      // ignore: avoid_print
      print(
        'SYNTHETIC_CPU night=$night frames=${times.length} p50=${times[times.length ~/ 2]} p95=${times[(times.length * .95).floor()]} mean=${times.reduce((a, b) => a + b) / times.length} ms; worker JIT Canvas recording, NOT raster/device FPS',
      );
    }
  });
}
