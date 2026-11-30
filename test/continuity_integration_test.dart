import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/object_continuity.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'object_continuity_test.dart' show obj;
import 'object_orientation_test.dart' show frame;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'CPU renderer consumes display positions, source position stays exact',
    () {
      final c = ObjectContinuity();
      c.apply(frame([obj(9, -5)]));
      final o = obj(9, -4);
      final s = c.apply(frame([o], ms: 1050));
      var drawn = false;
      final recorder = PictureRecorder();
      RoadWorldPainter(
        scene: s,
        onVehicleDrawn: (object, pose, stats) {
          if (object?.id != 9) return;
          drawn = true;
          expect(pose.rearX, s.renderedObjects.single.distanceMeters);
          expect(pose.rearX, lessThan(-4));
          expect(o.distanceMeters, -4);
        },
      ).paint(Canvas(recorder), const Size(1080, 1920));
      recorder.endRecording().dispose();
      expect(drawn, true);
    },
  );
}
