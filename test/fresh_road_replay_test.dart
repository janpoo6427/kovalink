import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/services/fresh_road_demo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'fresh independent road replay and bounded CPU cost',
    () async {
      final output = Platform.environment['FRESH_ROAD_OUT'];
      final results = <Map<String, Object>>[];
      for (final night in [false, true]) {
        final theme = night ? 'night' : 'day';
        final dir = output == null ? null : Directory('$output/$theme');
        dir?.createSync(recursive: true);
        final times = <double>[];
        for (var i = 0; i < 300; i++) {
          final scene = freshRoadDemo(i / 10);
          final original = scene.objects
              .map((o) => (o.id, o.distanceMeters, o.leftMeters))
              .toList();
          final recorder = PictureRecorder();
          final sw = Stopwatch()..start();
          FreshRoadPainter(
            scene: scene,
            night: night,
          ).paint(Canvas(recorder), const Size(960, 640));
          final picture = recorder.endRecording();
          sw.stop();
          if (i >= 10) times.add(sw.elapsedMicroseconds / 1000);
          if (dir != null) {
            final image = await picture.toImage(960, 640);
            final png = await image.toByteData(format: ImageByteFormat.png);
            File(
              '${dir.path}/frame_${i.toString().padLeft(5, '0')}.png',
            ).writeAsBytesSync(png!.buffer.asUint8List());
            image.dispose();
          }
          picture.dispose();
          expect(
            scene.objects
                .map((o) => (o.id, o.distanceMeters, o.leftMeters))
                .toList(),
            original,
          );
        }
        times.sort();
        results.add({
          'theme': theme,
          'frames': 300,
          'recordMeanMs': times.reduce((a, b) => a + b) / times.length,
          'recordP95Ms': times[(times.length * .95).floor()],
          'scope':
              'worker JIT Canvas recording only; synthetic 10Hz replay; NOT device FPS',
        });
      }
      for (final count in [0, 16, 48]) {
        final scene = freshRoadDemo(8, count: count);
        final rec = PictureRecorder();
        FreshRoadPainter(
          scene: scene,
          night: false,
        ).paint(Canvas(rec), const Size(360, 640));
        rec.endRecording().dispose();
        expect(scene.objects.length, count);
      }
      if (output != null) {
        File('$output/record-cost.json').writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(results),
        );
      }
      // ignore: avoid_print
      print(jsonEncode(results));
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
