import 'dart:math' as math;
import 'dart:ui';

import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/gpu_scene/road_world_glb.dart' show PathStyle;
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';

/// A vehicle in a blind spot beside the ego (display only).
class BlindSpotMark {
  const BlindSpotMark({
    required this.left,
    required this.strength,
    this.object,
  });

  /// True for the left side.
  final bool left;

  /// 0..1 (fades in and out smoothly).
  final double strength;
  final TrackedObject? object;
}

/// Everything the renderers need for one frame of "camera work": the
/// camera, its roll, the path-ribbon styling and overlay marks.
class DirectorFrame {
  const DirectorFrame({
    required this.camera,
    this.rollRadians = 0,
    this.path = const PathStyle(),
    this.blindSpots = const [],
    this.leadTone = 0,
    this.showroom = 0,
  });

  final SceneCamera camera;

  /// Studio composition weight: 0 road, 1 stationary showroom.
  final double showroom;

  /// Screen roll (positive = horizon tilts counter-clockwise), radians.
  final double rollRadians;
  final PathStyle path;
  final List<BlindSpotMark> blindSpots;

  /// 0 = lead far/none (calm blue), 1 = close (red).
  final double leadTone;
}

/// Stateful "camera operator" shared by the GPU and software renderers.
///
/// It turns plain [RoadScene] frames into smooth motion: the chase camera
/// rises and widens with speed, leans a little into announced turns, the
/// path ribbon gets a light sweep when steering assist engages and shifts
/// color as the lead closes in, and vehicles beside the ego raise blind
/// spot marks. All values are filtered with frame-rate independent
/// exponential smoothing on the scene's own clock, so captures replaying
/// the same frames are deterministic. Display only.
class SceneDirector {
  SceneDirector();

  int? _lastNanos;
  double _speed = 0;
  double _roll = 0;
  double _tone = 0;
  bool? _engaged;
  double _sweepStart = -1;
  double _clock = 0;
  final _blind = <bool, double>{true: 0, false: 0};
  final _blindObject = <bool, TrackedObject?>{};

  /// Forget history (next frame snaps to its steady state).
  void reset() {
    _lastNanos = null;
    _engaged = null;
    _sweepStart = -1;
  }

  static const sweepSeconds = 1.4;

  DirectorFrame update(
    RoadScene scene,
    Size size, {
    SceneViewpoint viewpoint = SceneViewpoint.chase,
    EgoVehicleProfile vehicle = EgoVehicleProfile.builtIn,
  }) {
    final nanos = scene.monotonicTimeNanos;
    final last = _lastNanos;
    final dt = last == null
        ? double.infinity
        : ((nanos - last) / 1e9).clamp(0.0, 0.5);
    _lastNanos = nanos;
    final snap = dt.isInfinite;
    if (!snap) _clock += dt;
    double follow(double current, double target, double tau) => snap
        ? target
        : current + (target - current) * (1 - math.exp(-dt / tau));

    _speed = follow(_speed, scene.speedMps, 1.2);
    _roll = follow(_roll, _targetRoll(scene), 0.7);
    _tone = follow(_tone, leadToneFor(scene), 0.45);

    // Engage sweep: starts when steering assist turns on.
    if (scene.engagementKnown && _engaged == false && scene.engaged) {
      _sweepStart = _clock;
    }
    if (!scene.engagementKnown || !scene.engaged) _sweepStart = -1;
    _engaged = scene.engagementKnown ? scene.engaged : null;
    var sweep = -1.0;
    if (_sweepStart >= 0) {
      final u = (_clock - _sweepStart) / sweepSeconds;
      if (u <= 1) {
        sweep = u;
      } else {
        _sweepStart = -1;
      }
    }

    final marks = <BlindSpotMark>[];
    for (final left in const [true, false]) {
      final hit = blindSpotObject(scene, left: left, vehicle: vehicle);
      if (hit != null) _blindObject[left] = hit;
      _blind[left] = follow(_blind[left]!, hit == null ? 0 : 1, 0.25);
      if (_blind[left]! > 0.02) {
        marks.add(
          BlindSpotMark(
            left: left,
            strength: _blind[left]!,
            object: hit ?? _blindObject[left],
          ),
        );
      }
    }

    final camera = switch (viewpoint) {
      SceneViewpoint.chase => chaseCamera(size, _speed, vehicle: vehicle),
      _ => SceneCamera.forViewpoint(viewpoint, size, vehicle),
    };
    return DirectorFrame(
      camera: camera,
      rollRadians: viewpoint == SceneViewpoint.chase ? _roll : 0,
      path: PathStyle(leadTone: _tone, sweep: sweep, engaged: scene.engaged),
      blindSpots: marks,
      leadTone: _tone,
    );
  }

  /// Hero chase framing: the ego is the subject, a little lower and
  /// Close elevated rear framing. Preserve physical geometry and viewing
  /// angle across orientations; fit the body to the available road panel,
  /// not a fixed vertical FOV that makes a wide panel's ego disappear.
  static PerspectiveCamera chaseCamera(
    Size size,
    double speedMps, {
    EgoVehicleProfile vehicle = EgoVehicleProfile.builtIn,
  }) {
    final s = (speedMps / 30).clamp(0.0, 1.0);
    final d = vehicle.dimensions;
    final distance = 7.8 + 1.2 * s;
    final pitch = 0.80;
    final eye = V3(-d.length - distance, 0, 9.0 + s);
    final seed = PerspectiveCamera(
      eye: eye,
      pitchRadians: pitch,
      focalPixels: 1,
      center: Offset.zero,
      viewportSize: size,
    );
    // Fit the built-in rendered silhouette at the selected physical dimensions.
    // This changes the camera projection only, never the vehicle mesh scale.
    final mesh = BuiltinVehicles.suvSet.lod1;
    final (length, width, height) = mesh.size;
    final vertices = mesh.positions;
    final points = [
      for (var i = 0; i < vertices.length; i += 3)
        seed
            .project(
              V3(
                vertices[i] * d.length / length - d.length,
                vertices[i + 1] * d.width / width,
                vertices[i + 2] * d.height / height,
              ),
            )!
            .offset,
    ];
    final left = points.map((p) => p.dx).reduce(math.min);
    final right = points.map((p) => p.dx).reduce(math.max);
    final top = points.map((p) => p.dy).reduce(math.min);
    final bottom = points.map((p) => p.dy).reduce(math.max);
    final focal = math.min(
      size.height * (0.28 - 0.02 * s) / (bottom - top),
      size.width * 0.23 / (right - left),
    );
    return PerspectiveCamera(
      eye: eye,
      pitchRadians: pitch,
      focalPixels: focal,
      center: Offset(size.width / 2, size.height * 0.86 - bottom * focal),
      viewportSize: size,
    );
  }

  /// Front three-quarter studio framing fitted to all eight body corners.
  /// Portrait fills the width; landscape reserves a left caption column.
  static Rect showroomBounds(Size size) => size.width > size.height
      ? Rect.fromLTRB(
          size.width * .32,
          size.height * .08,
          size.width * .97,
          size.height * .90,
        )
      : Rect.fromLTRB(
          size.width * .06,
          size.height * .21,
          size.width * .94,
          size.height * .65,
        );

  static (Size, double, double, double, double)? _showroomKey;
  static PerspectiveCamera? _showroomCached;

  static PerspectiveCamera showroomCamera(
    Size size,
    EgoVehicleProfile vehicle, {
    double orbitRadians = 0,
  }) {
    final d = vehicle.dimensions;
    final orbit = orbitRadians.isFinite
        ? math.atan2(math.sin(orbitRadians), math.cos(orbitRadians))
        : 0.0;
    final key = (size, d.length, d.width, d.height, orbit);
    if (_showroomKey == key && _showroomCached != null) return _showroomCached!;
    final yaw = -2.30 + orbit;
    const pitch = .17;
    final forward = V3(
      math.cos(yaw) * math.cos(pitch),
      math.sin(yaw) * math.cos(pitch),
      -math.sin(pitch),
    );
    final left = V3(-math.sin(yaw), math.cos(yaw), 0);
    final up = V3(
      math.cos(yaw) * math.sin(pitch),
      math.sin(yaw) * math.sin(pitch),
      math.cos(pitch),
    );
    final target = V3(-d.length / 2, 0, d.height / 2);
    final focal = math.max(size.width, size.height) * .95;
    final bounds = showroomBounds(size);
    final center = Offset(size.width / 2, size.height / 2);
    final corners = [
      for (final x in [-d.length, 0.0])
        for (final y in [-d.width / 2, d.width / 2])
          for (final z in [0.0, d.height]) V3(x, y, z),
    ];
    PerspectiveCamera camera(double distance) {
      var eye = target - forward.scale(distance);
      // Recenter the projected bounding box without changing the physical
      // model or relying on an off-axis projection unsupported by the GPU.
      late PerspectiveCamera c;
      for (var i = 0; i < 16; i++) {
        c = PerspectiveCamera(
          eye: eye,
          pitchRadians: pitch,
          yawRadians: yaw,
          focalPixels: focal,
          center: center,
        );
        final points = corners.map(c.project).toList();
        if (points.any((p) => p == null)) return c;
        final xs = points.map((p) => p!.offset.dx);
        final ys = points.map((p) => p!.offset.dy);
        final actual = Offset(
          (xs.reduce(math.min) + xs.reduce(math.max)) / 2,
          (ys.reduce(math.min) + ys.reduce(math.max)) / 2,
        );
        final delta = bounds.center - actual;
        eye =
            eye +
            left.scale(delta.dx * distance / focal) +
            up.scale(delta.dy * distance / focal);
      }
      return PerspectiveCamera(
        eye: eye,
        pitchRadians: pitch,
        yawRadians: yaw,
        focalPixels: focal,
        center: center,
      );
    }

    bool fits(PerspectiveCamera c) => corners.every((p) {
      final projected = c.project(p);
      return projected != null && bounds.contains(projected.offset);
    });
    var lo = .5;
    var hi = 100.0;
    for (var i = 0; i < 32; i++) {
      final mid = (lo + hi) / 2;
      if (fits(camera(mid))) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    _showroomKey = key;
    return _showroomCached = camera(hi * 1.025);
  }

  /// Composition only; the caller owns gear trust and wall-clock animation.
  static DirectorFrame showroomFrame(
    DirectorFrame road,
    Size size,
    EgoVehicleProfile vehicle,
    double blend, {
    double orbitRadians = 0,
  }) {
    final t = blend.isFinite ? blend.clamp(0.0, 1.0) : 0.0;
    final from = road.camera;
    if (t == 0 || size.isEmpty) return road;
    final to = showroomCamera(size, vehicle, orbitRadians: orbitRadians);
    // Orthographic road preferences must not bypass non-D showroom selection.
    if (from is! PerspectiveCamera) {
      return DirectorFrame(
        camera: to,
        rollRadians: 0,
        path: road.path,
        blindSpots: road.blindSpots,
        leadTone: road.leadTone,
        showroom: t,
      );
    }
    double mix(double a, double b) => a + (b - a) * t;
    final yawDelta = math.atan2(
      math.sin(to.yawRadians - from.yawRadians),
      math.cos(to.yawRadians - from.yawRadians),
    );
    return DirectorFrame(
      camera: PerspectiveCamera(
        eye: _orbitEye(from, to, vehicle, t),
        yawRadians: from.yawRadians + yawDelta * t,
        pitchRadians: mix(from.pitchRadians, to.pitchRadians),
        focalPixels: mix(from.focalPixels, to.focalPixels),
        center: Offset.lerp(from.center, to.center, t)!,
        viewportSize: size,
        nearDepth: mix(from.nearDepth, to.nearDepth),
      ),
      rollRadians: road.rollRadians * (1 - t),
      path: road.path,
      blindSpots: road.blindSpots,
      leadTone: road.leadTone,
      showroom: t,
    );
  }

  static V3 _orbitEye(
    PerspectiveCamera from,
    PerspectiveCamera to,
    EgoVehicleProfile vehicle,
    double t,
  ) {
    final pivot = V3(-vehicle.dimensions.length / 2, 0, 0);
    final a = from.eye - pivot;
    final b = to.eye - pivot;
    final angleA = math.atan2(a.y, a.x);
    final delta = math.atan2(
      math.sin(math.atan2(b.y, b.x) - angleA),
      math.cos(math.atan2(b.y, b.x) - angleA),
    );
    final radiusA = math.sqrt(a.x * a.x + a.y * a.y);
    final radiusB = math.sqrt(b.x * b.x + b.y * b.y);
    final radius = radiusA + (radiusB - radiusA) * t;
    final angle = angleA + delta * t;
    return pivot +
        V3(
          math.cos(angle) * radius,
          math.sin(angle) * radius,
          from.eye.z + (to.eye.z - from.eye.z) * t,
        );
  }

  /// Lead closeness tone from time-gap and distance.
  static double leadToneFor(RoadScene scene) {
    final lead = scene.leadObject;
    if (lead == null || lead.distanceMeters <= 0) return 0;
    final v = math.max(scene.speedMps, 0.0);
    // Calm beyond ~1.3 s time gap, red at ~0.6 s (and within 5–14 m in
    // slow traffic).
    final safe = math.max(14.0, v * 1.3);
    final danger = math.max(5.0, v * 0.6);
    return ((safe - lead.distanceMeters) / (safe - danger)).clamp(0.0, 1.0);
  }

  /// A vehicle (or cyclist) in the adjacent lane beside or just behind the
  /// ego on the given side, if any.
  static TrackedObject? blindSpotObject(
    RoadScene scene, {
    required bool left,
    EgoVehicleProfile vehicle = EgoVehicleProfile.builtIn,
  }) {
    final egoLength = vehicle.dimensions.length;
    TrackedObject? best;
    for (final o in scene.objects) {
      if (o.kind != TrackedObjectKind.vehicle &&
          o.kind != TrackedObjectKind.truck &&
          o.kind != TrackedObjectKind.cyclist) {
        continue;
      }
      final lateral = o.leftMeters - scene.pathLeftAt(0);
      if (left
          ? (lateral < 1.9 || lateral > 5.6)
          : (lateral > -1.9 || lateral < -5.6)) {
        continue;
      }
      final front = o.distanceMeters + o.length;
      // Overlaps the zone from 7 m behind the ego's rear bumper to its
      // front bumper.
      if (front < -egoLength - 7 || o.distanceMeters > 0.5) continue;
      if (best == null || o.distanceMeters > best.distanceMeters) best = o;
    }
    return best;
  }

  double _targetRoll(RoadScene scene) {
    const maxRoll = 2.6 * math.pi / 180;
    var roll = 0.0;
    final tbt = scene.tbt;
    if (tbt != null && tbt.distanceMeters < 140) {
      final dir = switch (tbt.maneuver) {
        TbtManeuver.turnLeft ||
        TbtManeuver.slightLeft ||
        TbtManeuver.uTurn => 1.0,
        TbtManeuver.turnRight || TbtManeuver.slightRight => -1.0,
        _ => 0.0,
      };
      final d = tbt.distanceMeters;
      // Builds up approaching the turn, eases off right at it.
      final k = d > 25 ? (140 - d) / 115 : d / 25;
      roll +=
          dir *
          maxRoll *
          k.clamp(0.0, 1.0) *
          (tbt.maneuver == TbtManeuver.slightLeft ||
                  tbt.maneuver == TbtManeuver.slightRight
              ? 0.5
              : 1);
    }
    // Lean slightly with the road curvature (steering), like a camera car.
    roll += (scene.steeringAngleDegrees / 90).clamp(-1.0, 1.0) * maxRoll * 0.35;
    return roll.clamp(-maxRoll, maxRoll);
  }
}
