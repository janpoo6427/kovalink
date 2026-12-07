import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/models/road_scene.dart';

/// Which road users a viewpoint draws; shared by the software
/// (`RoadWorldPainter`) and GPU (`GpuRoadRenderer`) renderers.
///
/// The chase and driver views used to skip every object more than
/// [behindLimitMeters] behind the ego front bumper, so a car right behind
/// would not fill the chase camera's near field. That also hid the cars in
/// the next lanes behind the ego: the kovapilot rear cell cars always sit
/// 9.6 m or more behind (janpoo 2026-11-30, kova_linkrear_1130).
///
/// Now only ego-lane objects keep that limit: they sit between the chase
/// camera and the ego and would hide it. Side-lane objects behind it are
/// drawn while part of their box is on screen; the ones behind the camera
/// or outside its field of view are left out. Top-down draws everything.
///
/// KOVA: 뒤따라 보기는 우리 차로 뒤 6 m 넘는 차만 숨기고(우리 차를 가림),
/// 옆 차로 뒤 차는 화면에 보이면 그림.
abstract final class SceneObjectFilter {
  /// Ego-lane objects farther behind the ego front bumper are not drawn in
  /// the perspective views (meters, negative = behind).
  static const behindLimitMeters = -6.0;

  /// An object closer than this to the ego center line is in the ego lane
  /// for [behindLimitMeters] (half of a 3.5 m lane).
  static const egoLaneHalfWidthMeters = 1.75;

  /// Whether [object] is in the ego lane: reported so, or near the ego
  /// center line whatever lane it reports.
  static bool inEgoLane(TrackedObject object) =>
      object.lane == TrackedObjectLane.ego ||
      object.leftMeters.abs() < egoLaneHalfWidthMeters;

  /// Whether [viewpoint] seen through [camera] draws [object]. The callers
  /// keep their own forward/backward range limits.
  static bool draws(
    TrackedObject object,
    SceneViewpoint viewpoint,
    SceneCamera camera,
  ) {
    if (object.displayAsSideZone) return false;
    if (viewpoint == SceneViewpoint.topDown) return true;
    if (object.distanceMeters >= behindLimitMeters) return true;
    if (inEgoLane(object)) return false;
    return onScreen(object, camera);
  }

  /// Whether part of the box of [object] (rear at its distance, its
  /// length, width and height) projects onto the screen of [camera]. Only
  /// perspective cameras can leave an object out.
  static bool onScreen(TrackedObject object, SceneCamera camera) {
    if (camera is! PerspectiveCamera) return true;
    final width = camera.viewportSize?.width ?? camera.center.dx * 2;
    final height = camera.viewportSize?.height ?? camera.center.dy * 2;
    double? minX, maxX, minY, maxY;
    final rear = object.distanceMeters;
    final halfWidth = object.width / 2;
    for (final x in [rear, rear + object.length]) {
      for (final y in [
        object.leftMeters - halfWidth,
        object.leftMeters + halfWidth,
      ]) {
        for (final z in [0.0, object.height]) {
          final p = camera.project(V3(x, y, z));
          if (p == null) continue;
          final o = p.offset;
          minX = minX == null || o.dx < minX ? o.dx : minX;
          maxX = maxX == null || o.dx > maxX ? o.dx : maxX;
          minY = minY == null || o.dy < minY ? o.dy : minY;
          maxY = maxY == null || o.dy > maxY ? o.dy : maxY;
        }
      }
    }
    if (minX == null || maxX == null || minY == null || maxY == null) {
      return false;
    }
    return maxX > 0 && minX < width && maxY > 0 && minY < height;
  }
}
