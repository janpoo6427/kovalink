import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const size = Size(412, 915);
  const vehicle = EgoVehicleProfile.builtIn;

  test('CPU driver draws ego throughout showroom and hides it on return', () {
    final road = SceneDirector().update(
      RoadScene.idle,
      size,
      viewpoint: SceneViewpoint.driver,
    );
    for (final blend in [0.0, .001, .25, .5, .75, 1.0, 1.0, .5, .001, 0.0]) {
      var egoDraws = 0;
      final recorder = PictureRecorder();
      RoadWorldPainter(
        scene: RoadScene.idle,
        viewpoint: SceneViewpoint.driver,
        director: SceneDirector.showroomFrame(road, size, vehicle, blend),
        onVehicleDrawn: (object, pose, stats) {
          if (object != null) return;
          egoDraws++;
          expect(pose.rearX, -vehicle.dimensions.length);
          expect(pose.length, vehicle.dimensions.length);
          if (blend == 1) {
            expect(stats.trianglesDrawn, greaterThan(0));
            expect(stats.bounds.overlaps(Offset.zero & size), isTrue);
          }
        },
      ).paint(Canvas(recorder), size);
      recorder.endRecording().dispose();
      expect(egoDraws, blend > 0 ? 1 : 0, reason: 'showroom=$blend');
    }
  });

  test(
    'CPU full showroom pixels ignore stored driver/chase preference',
    () async {
      final frame = SceneDirector.showroomFrame(
        SceneDirector().update(RoadScene.idle, size),
        size,
        vehicle,
        1,
      );
      Future<List<int>> raster(SceneViewpoint viewpoint) async {
        final recorder = PictureRecorder();
        RoadWorldPainter(
          scene: RoadScene.idle,
          viewpoint: viewpoint,
          director: frame,
        ).paint(Canvas(recorder), size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(
          size.width.toInt(),
          size.height.toInt(),
        );
        final bytes = (await image.toByteData())!.buffer.asUint8List().toList();
        image.dispose();
        picture.dispose();
        return bytes;
      }

      expect(
        await raster(SceneViewpoint.driver),
        await raster(SceneViewpoint.chase),
      );
    },
  );

  test('CPU driver without director still uses hood only', () {
    var egoDraws = 0;
    final recorder = PictureRecorder();
    RoadWorldPainter(
      scene: RoadScene.idle,
      viewpoint: SceneViewpoint.driver,
      onVehicleDrawn: (object, pose, stats) {
        if (object == null) egoDraws++;
      },
    ).paint(Canvas(recorder), size);
    recorder.endRecording().dispose();
    expect(egoDraws, 0);
  });
}
