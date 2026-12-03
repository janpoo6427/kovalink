import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';

/// Camera position choices for the road view (설정 → 시점).
enum SceneViewpoint {
  /// Third-person, behind and above the ego vehicle (default).
  chase,

  /// Bird's-eye, orthographic, north-up = vehicle-forward.
  topDown,

  /// Near the driver's eye point; only the hood of the ego is visible.
  driver,
}

/// A point in the road-scene frame: `x` forward, `y` left, `z` up, meters.
/// Origin: ground level at the ego front bumper center.
class V3 {
  const V3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  V3 operator +(V3 other) => V3(x + other.x, y + other.y, z + other.z);
  V3 operator -(V3 other) => V3(x - other.x, y - other.y, z - other.z);
  V3 scale(double factor) => V3(x * factor, y * factor, z * factor);

  static V3 lerp(V3 a, V3 b, double t) =>
      V3(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t);
}

class ProjectedPoint {
  const ProjectedPoint(this.offset, this.depth);

  final Offset offset;

  /// Distance along the camera's viewing axis, meters (used for fog and
  /// painter's-algorithm ordering).
  final double depth;
}

/// Projects scene-frame points to screen pixels for one viewpoint.
abstract class SceneCamera {
  const SceneCamera();

  factory SceneCamera.forViewpoint(
    SceneViewpoint viewpoint,
    Size size,
    EgoVehicleProfile vehicle,
  ) => switch (viewpoint) {
    SceneViewpoint.chase => PerspectiveCamera.chase(size),
    SceneViewpoint.driver => PerspectiveCamera.driver(size, vehicle),
    SceneViewpoint.topDown => TopDownCamera(size),
  };

  double get nearDepth;

  /// Camera-axis depth of a scene point (may be negative = behind).
  double depthOf(V3 point);

  /// Screen position, or null when the point is behind the near plane.
  ProjectedPoint? project(V3 point);

  /// Screen y of the horizon, or null when there is none (top-down).
  double? get horizonY;

  /// Screen pixels per meter at [depth] (lateral scale).
  double pixelsPerMeter(double depth);

  /// Back-face test for a face with outward [normal] at [center].
  bool faceVisible(V3 center, V3 normal);

  /// Eye position for view vectors, or null for orthographic views (the
  /// view direction is then straight down).
  V3? get eyePoint;

  /// Batch projection for meshes: [xyz] holds points, [screen] receives
  /// x/y pixels and [depth] the camera-axis depth (points with depth below
  /// [nearDepth] get undefined screen values).
  void projectAll(Float64List xyz, Float32List screen, Float64List depth);

  /// Clips a planar polygon against the near plane and projects it.
  /// Returns null when nothing is in front of the camera.
  List<Offset>? projectPolygon(List<V3> points) {
    final near = nearDepth;
    final clipped = <V3>[];
    for (var index = 0; index < points.length; index++) {
      final a = points[index];
      final b = points[(index + 1) % points.length];
      final da = depthOf(a) - near;
      final db = depthOf(b) - near;
      if (da >= 0) clipped.add(a);
      if ((da >= 0) != (db >= 0)) {
        clipped.add(V3.lerp(a, b, da / (da - db)));
      }
    }
    if (clipped.length < 3) return null;
    final out = <Offset>[];
    for (final point in clipped) {
      final projected = project(point);
      if (projected == null) return null;
      out.add(projected.offset);
    }
    return out;
  }
}

/// Pinhole camera; zero yaw looks along +x, positive yaw turns left.
class PerspectiveCamera extends SceneCamera {
  const PerspectiveCamera({
    required this.eye,
    required this.pitchRadians,
    this.yawRadians = 0,
    required this.focalPixels,
    required this.center,
    this.viewportSize,
    this.nearDepth = 0.5,
  });

  /// Third-person camera solved from screen-space targets so the ego keeps
  /// a similar on-screen size and the horizon a similar height on phones
  /// (portrait) and tablets/landscape mounts.
  factory PerspectiveCamera.chase(Size size) {
    final aspect = (size.width / size.height).clamp(0.45, 1.8);
    final t = ((aspect - 0.5) / 1.0).clamp(0.0, 1.0);
    return PerspectiveCamera.framed(
      size,
      egoWidthFraction: _lerp(0.24, 0.17, t) * chaseFramingScale,
      horizonFraction: _lerp(0.42, 0.46, t),
      contactFraction: _lerp(0.80, 0.85, t),
    );
  }

  /// Chase camera solved from where the ego should sit on screen: its
  /// width as a fraction of the screen width, the horizon height and the
  /// height of the ego's rear contact line (fractions of the screen
  /// height), at [distance] meters behind a reference-length car. A
  /// lateral [offset] (m, left positive) shifts the eye sideways.
  factory PerspectiveCamera.framed(
    Size size, {
    required double egoWidthFraction,
    required double horizonFraction,
    required double contactFraction,
    double distance = chaseDistance,
    double offset = 0,
  }) {
    final focal = egoWidthFraction * size.width * distance / 1.86;
    final centerY = size.height * 0.5;
    final tanPitch = (centerY - horizonFraction * size.height) / focal;
    final g = (contactFraction * size.height - centerY) / focal;
    final height = distance * (g + tanPitch) / (1 - g * tanPitch);
    return PerspectiveCamera(
      // Behind the rear bumper of a reference-length (4.5 m) car.
      eye: V3(-4.5 - distance, offset, height),
      pitchRadians: math.atan(tanPitch),
      focalPixels: focal,
      center: Offset(size.width / 2, centerY),
      viewportSize: size,
    );
  }

  /// Keep portrait perspective as the reference. Wider viewports reveal
  /// more sideways road, rather than changing eye height, pitch or vertical FOV.
  static Size portraitReference(Size size) =>
      Size(math.min(size.width, size.height * 0.5), size.height);

  /// Translate the principal point down by half the projected body height.
  /// This is a display-only lens shift, not a world/vehicle translation or
  /// camera tilt. Leave an 8 logical-pixel edge margin for unusually tall packs.
  PerspectiveCamera placeInViewport(Size size, EgoVehicleProfile vehicle) {
    final d = vehicle.dimensions;
    // Use the rendered body silhouette, not the enclosing cuboid (which
    // includes empty air above the hood). Scale to the selected profile.
    final mesh = BuiltinVehicles.suvSet.lod1;
    final (length, width, height) = mesh.size;
    final p = mesh.positions;
    final ys = <double>[
      for (var i = 0; i < p.length; i += 3)
        project(
          V3(
            p[i] * d.length / length - d.length,
            p[i + 1] * d.width / width,
            p[i + 2] * d.height / height,
          ),
        )!.offset.dy,
    ];
    final top = ys.reduce(math.min), bottom = ys.reduce(math.max);
    final shift = math.min(
      (bottom - top) * 0.5,
      math.max(0.0, size.height - 8 - bottom),
    );
    return PerspectiveCamera(
      eye: eye,
      pitchRadians: pitchRadians,
      yawRadians: yawRadians,
      focalPixels: focalPixels,
      nearDepth: nearDepth,
      center: Offset(size.width / 2, center.dy + shift),
      viewportSize: size,
    );
  }

  /// Asymmetric near-plane extents shared with the native renderer.
  /// Camera coordinates use right/up while Flutter pixels use right/down.
  ({double left, double right, double bottom, double top}) frustum(
    double near,
  ) {
    final size = viewportSize ?? Size(center.dx * 2, center.dy * 2);
    final k = near / focalPixels;
    return (
      left: -center.dx * k,
      right: (size.width - center.dx) * k,
      bottom: -(size.height - center.dy) * k,
      top: center.dy * k,
    );
  }

  /// Vertical field of view, radians, for a screen [height].
  double verticalFov(double height) => 2 * math.atan(height / 2 / focalPixels);

  /// Driver eye point: about 42 % of the body length behind the front
  /// bumper, 0.37 m left of center, 1.3 m above ground.
  factory PerspectiveCamera.driver(Size size, EgoVehicleProfile vehicle) {
    final focal = size.width * 0.78;
    return PerspectiveCamera(
      eye: V3(-vehicle.dimensions.length * 0.42, 0.37, 1.3),
      pitchRadians: 0.02,
      focalPixels: focal,
      center: Offset(size.width / 2, size.height * 0.5),
      nearDepth: 0.3,
    );
  }

  /// Show the ego about 30% smaller to leave room for neighboring objects.
  /// Pair the width reduction with the inverse distance increase: this
  /// preserves focal length, pitch and the rear contact line rather than
  /// adding wide-angle distortion or moving the car under the HUD.
  static const chaseFramingScale = 0.70;
  static const chaseDistance = 9.0 / chaseFramingScale;

  final V3 eye;
  final double pitchRadians;
  final double yawRadians;

  V3 get forward =>
      V3(math.cos(yawRadians) * _cos, math.sin(yawRadians) * _cos, -_sin);
  V3 get up =>
      V3(math.cos(yawRadians) * _sin, math.sin(yawRadians) * _sin, _cos);
  V3 get left => V3(-math.sin(yawRadians), math.cos(yawRadians), 0);
  final double focalPixels;
  final Offset center;

  /// Logical projection viewport, independent of an off-axis principal point.
  final Size? viewportSize;
  @override
  final double nearDepth;

  double get _sin => math.sin(pitchRadians);
  double get _cos => math.cos(pitchRadians);

  @override
  double depthOf(V3 point) {
    final d = point - eye;
    return (d.x * math.cos(yawRadians) + d.y * math.sin(yawRadians)) * _cos -
        d.z * _sin;
  }

  @override
  ProjectedPoint? project(V3 point) {
    final d = point - eye;
    final along = d.x * math.cos(yawRadians) + d.y * math.sin(yawRadians);
    final lateral = -d.x * math.sin(yawRadians) + d.y * math.cos(yawRadians);
    final depth = along * _cos - d.z * _sin;
    if (depth < nearDepth - 1e-9) return null;
    final up = along * _sin + d.z * _cos;
    return ProjectedPoint(
      Offset(
        center.dx - focalPixels * lateral / depth,
        center.dy - focalPixels * up / depth,
      ),
      depth,
    );
  }

  @override
  double get horizonY => center.dy - focalPixels * math.tan(pitchRadians);

  @override
  double pixelsPerMeter(double depth) =>
      focalPixels / math.max(depth, nearDepth);

  @override
  bool faceVisible(V3 center, V3 normal) {
    final view = center - eye;
    return view.x * normal.x + view.y * normal.y + view.z * normal.z < 0;
  }

  @override
  V3? get eyePoint => eye;

  /// Horizontal field of view, radians, for a screen [width].
  double horizontalFov(double width) => 2 * math.atan(width / 2 / focalPixels);

  @override
  void projectAll(Float64List xyz, Float32List screen, Float64List depth) {
    final s = _sin, c = _cos;
    final sy = math.sin(yawRadians), cosYaw = math.cos(yawRadians);
    final ex = eye.x, ey = eye.y, ez = eye.z;
    final f = focalPixels, cx = center.dx, cy = center.dy;
    for (var v = 0; v < depth.length; v++) {
      final dx = xyz[v * 3] - ex;
      final dy = xyz[v * 3 + 1] - ey;
      final dz = xyz[v * 3 + 2] - ez;
      final along = dx * cosYaw + dy * sy;
      final lateral = -dx * sy + dy * cosYaw;
      final d = along * c - dz * s;
      depth[v] = d;
      if (d > 1e-6) {
        final up = along * s + dz * c;
        screen[v * 2] = cx - f * lateral / d;
        screen[v * 2 + 1] = cy - f * up / d;
      }
    }
  }
}

/// Orthographic bird's-eye camera. Ego front bumper sits at 70 % height.
class TopDownCamera extends SceneCamera {
  TopDownCamera(Size size)
    : scale = math.min(size.width / 14, size.height / 55),
      origin = Offset(size.width / 2, size.height * 0.70);

  final double scale;
  final Offset origin;

  @override
  double get nearDepth => -1e9;

  /// Pseudo depth so far-forward points are "farther" for ordering/fog.
  @override
  double depthOf(V3 point) => 40 + point.x - point.z * 0.01;

  @override
  ProjectedPoint? project(V3 point) => ProjectedPoint(
    Offset(origin.dx - point.y * scale, origin.dy - point.x * scale),
    depthOf(point),
  );

  @override
  double? get horizonY => null;

  @override
  double pixelsPerMeter(double depth) => scale;

  @override
  bool faceVisible(V3 center, V3 normal) => normal.z > 1e-6;

  @override
  V3? get eyePoint => null;

  @override
  void projectAll(Float64List xyz, Float32List screen, Float64List depth) {
    for (var v = 0; v < depth.length; v++) {
      final x = xyz[v * 3], y = xyz[v * 3 + 1], z = xyz[v * 3 + 2];
      screen[v * 2] = origin.dx - y * scale;
      screen[v * 2 + 1] = origin.dy - x * scale;
      depth[v] = 40 + x - z * 0.01;
    }
  }
}

double _lerp(double a, double b, double t) => a + (b - a) * t;
