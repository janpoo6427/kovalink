import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/services/fresh_road_demo.dart';
import 'package:kovalink/src/models/road_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'reference composition keeps ego below center and day canvas pale',
    () async {
      const size = Size(960, 640);
      final camera = FreshProjection(size);
      final ego = camera.project(
        const ScenePoint(forwardMeters: -2.3, leftMeters: 0),
      )!;
      expect(ego.dy, greaterThan(size.height * .70));
      expect(ego.dy, lessThan(size.height * .95));
      final scene = freshRoadDemo(8, count: 6);
      final rec = PictureRecorder();
      FreshRoadPainter(scene: scene, night: false).paint(Canvas(rec), size);
      final picture = rec.endRecording();
      final image = await picture.toImage(960, 640);
      final rgba = (await image.toByteData())!.buffer.asUint8List();
      final corner = (600 * 960 + 20) * 4;
      expect(rgba[corner], greaterThan(230));
      expect(rgba[corner + 1], greaterThan(230));
      expect(rgba[corner + 2], greaterThan(230));
      final output = Platform.environment['FRESH_DESIGN_OUT'];
      if (output != null) {
        final png = await image.toByteData(format: ImageByteFormat.png);
        File(output).writeAsBytesSync(png!.buffer.asUint8List());
      }
      image.dispose();
      picture.dispose();
    },
  );
}
