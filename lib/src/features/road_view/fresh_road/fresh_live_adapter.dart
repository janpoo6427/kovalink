import '../../../services/vehicle_model_repository.dart';
import 'fresh_ego_model.dart';
import '../scene3d/scene_camera.dart';
import '../scene3d/scene_director.dart';
import '../scene3d/scene_markers.dart';
import 'package:flutter/rendering.dart';
import '../../../models/road_scene.dart';
import 'fresh_projection.dart';

/// Production adapter. Display geometry and raw warning policy stay separate.
abstract final class FreshLiveAdapter {
  static String? sceneExclusion(RoadScene scene) {
    if (!scene.telemetryFresh) return 'telemetry-unavailable';
    return null;
  }

  /// The same selected mesh envelope/projection used by the road painter.
  static Rect? egoBounds(
    Size size, {
    Rect? viewport,
    TopDownCamera? topDown,
    VehicleModelLoadResult? egoModel,
  }) => FreshEgoModel(
    egoModel,
  ).bounds(FreshProjection(size, viewport: viewport, topDown: topDown));
}

/// Existing marker camera interface, matched to FreshProjection exactly.
/// No legacy framing, roll or independent warning geometry.
class FreshMarkerCamera extends PerspectiveCamera {
  FreshMarkerCamera(Size size, {Rect? viewport})
    : super(
        eye: const V3(
          -FreshProjection.cameraBack,
          0,
          FreshProjection.cameraHeight,
        ),
        pitchRadians: .28,
        focalPixels: FreshProjection(size, viewport: viewport).focal,
        center: FreshProjection(size, viewport: viewport).center,
        nearDepth: FreshProjection.near,
        viewportSize: size,
      );
}

/// Reuses existing colors, text, bands, rings and director warning fade.
/// Only marker input is raw: display occupancies cannot raise warnings.
class FreshWarningPainter extends CustomPainter {
  const FreshWarningPainter({
    required this.scene,
    required this.frame,
    this.fontFamily,
    this.topDown,
    this.viewport,
    this.egoModel,
  });
  final VehicleModelLoadResult? egoModel;
  final RoadScene scene;
  final DirectorFrame frame;
  final TopDownCamera? topDown;
  final String? fontFamily;
  final Rect? viewport;

  RoadScene get warningScene => scene.withGeometry(
    plannedPath: scene.plannedPath,
    laneLines: scene.laneLines,
    roadEdges: scene.roadEdges,
    displayObjects: scene.objects,
    displayObjectHeadings: const {},
  );

  @override
  void paint(Canvas canvas, Size size) {
    if (!scene.telemetryFresh || size.isEmpty) return;
    final camera = topDown ?? FreshMarkerCamera(size, viewport: viewport);
    final raw = warningScene;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (topDown == null) {
      SceneMarkers.paintBlindSpots(
        canvas,
        camera,
        raw,
        frame.blindSpots,
        egoLength: FreshEgoModel(egoModel).length,
        egoWidth: FreshEgoModel(egoModel).width,
        timeSeconds: scene.monotonicTimeNanos / 1e9,
      );
    }
    SceneMarkers.paintLeadBubble(
      canvas,
      camera,
      raw,
      tone: frame.leadTone,
      fontFamily: fontFamily,
      minimal: true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant FreshWarningPainter old) =>
      !identical(scene, old.scene) ||
      !identical(frame, old.frame) ||
      fontFamily != old.fontFamily ||
      viewport != old.viewport ||
      topDown != old.topDown ||
      !identical(egoModel, old.egoModel);
}
