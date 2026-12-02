import "dart:math" as math;
import "dart:ui";
import "package:kovalink/src/features/road_view/scene3d/scene_director.dart";
import "package:kovalink/src/models/ego_vehicle_profile.dart";
import "package:kovalink/src/vehicle_mesh/vehicle_mesh.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_camera.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_palette.dart";
import "package:kovalink/src/features/road_view/scene3d/vehicle_mesh_painter.dart";
import "package:kovalink/src/models/road_scene.dart";
import "package:kovalink/src/vehicle_mesh/builtin_vehicles.dart";
import "package:kovalink/src/vehicle_mesh/mesh_builder.dart";

void main() {
  for (final angle in [0.0, -1.17, -1.57]) {
    test("built-in front plate remains complete at orbit=$angle", () async {
      const size = Size(824, 1830);
      final mesh = BuiltinVehicles.suv;
      final d = EgoVehicleProfile.builtIn.dimensions;
      final camera = SceneDirector.showroomCamera(
        size,
        EgoVehicleProfile.builtIn,
        orbitRadians: angle,
      );
      final rec = PictureRecorder();
      VehicleMeshPainter.paint(
        canvas: Canvas(rec),
        camera: camera,
        palette: ScenePalette.resolve(SceneTheme.clear, RoadType.city),
        mesh: mesh,
        pose: VehiclePose(
          rearX: -d.length,
          leftY: 0,
          length: d.length,
          width: d.width,
          height: d.height,
        ),
        shadow: false,
        options: SoftwareRenderOptions.off,
      );
      final im = await rec.endRecording().toImage(824, 1830);
      final px = (await im.toByteData(format: ImageByteFormat.rawRgba))!;
      final plate = <int>{};
      for (var t = 0; t < mesh.triangleCount; t++) {
        if (mesh.materials[mesh.triangleMaterials[t]].role != MeshRole.plate) {
          continue;
        }
        for (var k = 0; k < 3; k++) {
          final v = mesh.indices[t * 3 + k];
          if (mesh.positions[v * 3] > 4) plate.add(v);
        }
      }
      final x = mesh.positions[plate.first * 3];
      final zs = plate.map((v) => mesh.positions[v * 3 + 2]);
      final lo = zs.reduce(math.min), hi = zs.reduce(math.max);
      final (nl, nw, nh) = mesh.size;
      for (final y in [-.19, -.09, 0.0, .09, .19]) {
        for (final f in [.25, .5, .75]) {
          final pt = camera
              .project(
                V3(
                  x * d.length / nl - d.length,
                  y * d.width / nw,
                  (lo + (hi - lo) * f) * d.height / nh,
                ),
              )!
              .offset;
          final r = px.getUint8((pt.dy.round() * 824 + pt.dx.round()) * 4);
          expect(r, greaterThan(160), reason: "plate interior $y/$f at $pt");
        }
      }
      im.dispose();
    });
  }

  for (final side in [-1.0, 1.0]) {
    for (final occluder in [false, true]) {
      test(
        "separated plate over grille side=$side occluder=$occluder",
        () async {
          final b = MeshBuilder();
          void rect(
            double x,
            double half,
            double bottom,
            double top,
            material,
          ) => b.poly(
            [
              P3(x, -half, bottom),
              P3(x, half, bottom),
              P3(x, half, top),
              P3(x, -half, top),
            ],
            material,
            const P3(1, 0, 0),
          );
          rect(1, .46, .03, .20, BuiltinVehicles.grille);
          rect(1.004, .26, .06, .17, BuiltinVehicles.plate);
          // An unrelated opaque face between camera and both decal layers must
          // remain in front, rather than a global plate-last render pass.
          if (occluder) rect(1.4, 1, -.5, 1, BuiltinVehicles.pillar);
          final camera = PerspectiveCamera(
            eye: V3(4, side * 3, 1.0),
            pitchRadians: .15,
            yawRadians: side < 0 ? math.pi * .75 : -math.pi * .75,
            focalPixels: 1200,
            center: const Offset(400, 400),
          );
          final rec = PictureRecorder();
          final canvas = Canvas(rec);
          canvas.drawColor(const Color(0xff000000), BlendMode.src);
          VehicleMeshPainter.paint(
            canvas: canvas,
            camera: camera,
            palette: ScenePalette.resolve(SceneTheme.clear, RoadType.city),
            mesh: b.build(nominalSize: (1, 1, 1)),
            pose: const VehiclePose(
              rearX: 0,
              leftY: 0,
              length: 1,
              width: 1,
              height: 1,
            ),
            shadow: false,
            options: SoftwareRenderOptions.off,
          );
          final im = await rec.endRecording().toImage(800, 800);
          final pixels = (await im.toByteData(
            format: ImageByteFormat.rawRgba,
          ))!;
          for (final y in [-.20, -.1, 0.0, .1, .20]) {
            for (final z in [.08, .11, .15]) {
              final pt = camera.project(V3(1.004, y, z))!.offset;
              final at = (pt.dy.round() * 800 + pt.dx.round()) * 4;
              final r = pixels.getUint8(at);
              expect(
                r,
                occluder ? lessThan(130) : greaterThan(160),
                reason: "plate point $y/$z at $pt",
              );
            }
          }
          im.dispose();
        },
      );
    }
  }
}
