import "dart:io";
import "dart:ui";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_director.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_palette.dart";
import "package:kovalink/src/features/road_view/scene3d/vehicle_mesh_painter.dart";
import "package:kovalink/src/models/ego_vehicle_profile.dart";
import "package:kovalink/src/models/road_scene.dart";
import "package:kovalink/src/vehicle_mesh/builtin_vehicles.dart";

void main() {
  test(
    "CPU occlusion angle captures",
    () async {
      final out = Platform.environment["KOVA_CPU_OCCLUSION_SHOTS"]!;
      Directory(out).createSync(recursive: true);
      const size = Size(824, 1830);
      final d = EgoVehicleProfile.builtIn.dimensions;
      for (final angle in [0.0, 1.57, 3.14, -1.57, -1.17]) {
        final rec = PictureRecorder();
        final canvas = Canvas(rec);
        canvas.drawColor(const Color(0xff111820), BlendMode.src);
        VehicleMeshPainter.paint(
          canvas: canvas,
          camera: SceneDirector.showroomCamera(
            size,
            EgoVehicleProfile.builtIn,
            orbitRadians: angle,
          ),
          palette: ScenePalette.resolve(SceneTheme.clear, RoadType.city),
          mesh: BuiltinVehicles.suv,
          pose: VehiclePose(
            rearX: -d.length,
            leftY: 0,
            length: d.length,
            width: d.width,
            height: d.height,
          ),
          shadow: false,
        );
        final image = await rec.endRecording().toImage(824, 1830);
        File("$out/cpu-$angle.png").writeAsBytesSync(
          (await image.toByteData(
            format: ImageByteFormat.png,
          ))!.buffer.asUint8List(),
        );
        image.dispose();
      }
    },
    skip: Platform.environment["KOVA_CPU_OCCLUSION_SHOTS"] == null,
  );
}
