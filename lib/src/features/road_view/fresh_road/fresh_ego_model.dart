import 'dart:ui';

import '../../../models/road_scene.dart';
import '../../../services/vehicle_model_repository.dart';
import '../../../vehicle_mesh/builtin_vehicles.dart';
import '../../../vehicle_mesh/vehicle_mesh.dart';
import '../scene3d/scene_camera.dart';
import '../scene3d/scene_palette.dart';
import '../scene3d/vehicle_mesh_painter.dart';
import 'fresh_projection.dart';

/// Selected ego only. This never constructs or paints an old road/background.
/// The trusted bundled basic selection retains the approved procedural ego;
/// an imported pack with the same manifest ID must still draw its own mesh.
class FreshEgoModel {
  const FreshEgoModel(this.model);
  final VehicleModelLoadResult? model;

  bool get approvedDefault =>
      model == null ||
      (model!.manifest.id ==
              VehicleModelLoadResult.bundledDefault.manifest.id &&
          model!.glbAssetPath ==
              VehicleModelLoadResult.bundledDefault.glbAssetPath);
  double get length => approvedDefault ? 4.6 : model!.profile.dimensions.length;
  double get width => approvedDefault ? 1.85 : model!.profile.dimensions.width;
  double get height =>
      approvedDefault ? 1.45 : model!.profile.dimensions.height;

  /// Existing loader contract: null mesh means the built-in SUV, including
  /// asynchronous loading and failed GLB imports. Warnings remain on the load
  /// result for the existing UI; a valid imported mesh is never substituted.
  VehicleMesh get mesh => (model?.mesh ?? BuiltinVehicles.suvSet).lod0;

  ScenePoint worldPoint(double x, double y, double z) {
    final (l, w, h) = mesh.size;
    return ScenePoint(
      forwardMeters: x * length / l - length,
      leftMeters: y * width / w,
      upMeters: z * height / h,
    );
  }

  Rect? bounds(FreshProjection projection) {
    final points = <Offset>[];
    // Include real mirrors/decals beyond nominal body dimensions. The box is
    // conservative for nav collision avoidance, not a displaced ego model.
    final b = approvedDefault ? null : mesh.bounds;
    for (final x in b == null ? [0.0, length] : [b.minX, b.maxX]) {
      for (final y in b == null ? [-width / 2, width / 2] : [b.minY, b.maxY]) {
        for (final z in b == null ? [0.0, height] : [b.minZ, b.maxZ]) {
          final p = projection.project(
            b == null
                ? ScenePoint(
                    forwardMeters: x - length,
                    leftMeters: y,
                    upMeters: z,
                  )
                : worldPoint(x, y, z),
          );
          if (p == null) return null;
          points.add(p);
        }
      }
    }
    return Rect.fromLTRB(
      points.map((p) => p.dx).reduce((a, b) => a < b ? a : b),
      points.map((p) => p.dy).reduce((a, b) => a < b ? a : b),
      points.map((p) => p.dx).reduce((a, b) => a > b ? a : b),
      points.map((p) => p.dy).reduce((a, b) => a > b ? a : b),
    );
  }

  // A fixed-camera ego does not need transform, lighting and triangle ordering
  // every telemetry frame. Keep at most four state pictures (including lamps),
  // disposing evictions. Full loader-budget LOD0 preserves uploaded details.
  // Shared across ephemeral CustomPainter instances for telemetry repainting.
  // Retaining at most four immutable ego states for app lifetime avoids model
  // reload churn; clearCache is available at memory-pressure/session teardown.
  // EgoVehicleProfile has value equality/hashCode, not allocation identity.
  static final _pictures = <Object, Picture>{};
  static int _buildCount = 0;
  static int get debugBuildCount => _buildCount;
  static int get debugCachedPictures => _pictures.length;
  static void clearCache() {
    for (final picture in _pictures.values) {
      picture.dispose();
    }
    _pictures.clear();
  }

  void paint(
    Canvas canvas,
    FreshProjection p, {
    required bool night,
    required RoadScene scene,
  }) {
    final profile = model!.profile;
    final blink = (scene.monotonicTimeNanos ~/ 500000000).isEven;
    final left = scene.leftBlinker && blink,
        right = scene.rightBlinker && blink;
    final key = (
      mesh,
      profile,
      p.size,
      p.viewport,
      p.topDown != null,
      night,
      scene.brakeActive,
      left,
      right,
    );
    var picture = _pictures.remove(key);
    if (picture == null) {
      final recorder = PictureRecorder();
      VehicleMeshPainter.paint(
        canvas: Canvas(recorder),
        camera:
            p.topDown ??
            PerspectiveCamera(
              eye: const V3(
                -FreshProjection.cameraBack,
                0,
                FreshProjection.cameraHeight,
              ),
              pitchRadians: .28,
              focalPixels: p.focal,
              center: p.center,
              nearDepth: FreshProjection.near,
              viewportSize: p.size,
            ),
        palette: ScenePalette.resolve(
          night ? SceneTheme.night : SceneTheme.clear,
          RoadType.highway,
        ),
        mesh: mesh,
        pose: VehiclePose(
          rearX: -length,
          leftY: 0,
          length: length,
          width: width,
          height: height,
        ),
        paintArgb: profile.appearance.paintArgb,
        lamps: VehicleLamps(
          brake: scene.brakeActive,
          tail: night,
          leftTurn: left,
          rightTurn: right,
        ),
        // Mesh-only reuse. No old surfaces, expensive supersample pass or
        // blurred vehicle shadow is needed on the clean fresh canvas.
        shadow: false,
        options: const SoftwareRenderOptions(
          smoothNormals: false,
          supersample: false,
          horizonReflection: true,
          nightLights: false,
        ),
      );
      picture = recorder.endRecording();
      _buildCount++;
    }
    _pictures[key] = picture;
    if (_pictures.length > 4) {
      _pictures.remove(_pictures.keys.first)!.dispose();
    }
    canvas.drawPicture(picture);
  }
}
