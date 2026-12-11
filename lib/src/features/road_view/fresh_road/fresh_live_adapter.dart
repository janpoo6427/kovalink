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

  /// Exact same fixed ego envelope and projection as FreshRoadPainter.
  static Rect? egoBounds(Size size, {Rect? viewport}) {
    final camera = FreshProjection(size, viewport: viewport);
    final points = <Offset>[];
    for (final x in [-4.6, 0.0]) {
      for (final y in [-.925, .925]) {
        for (final z in [0.0, 1.45]) {
          final p = camera.project(
            ScenePoint(forwardMeters: x, leftMeters: y, upMeters: z),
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
    this.viewport,
  });
  final RoadScene scene;
  final DirectorFrame frame;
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
    final camera = FreshMarkerCamera(size, viewport: viewport);
    final raw = warningScene;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    SceneMarkers.paintBlindSpots(
      canvas,
      camera,
      raw,
      frame.blindSpots,
      egoLength: 4.6,
      egoWidth: 1.85,
      timeSeconds: scene.monotonicTimeNanos / 1e9,
    );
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
      viewport != old.viewport;
}
