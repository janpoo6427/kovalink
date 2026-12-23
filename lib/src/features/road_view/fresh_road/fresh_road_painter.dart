import 'fresh_lane_display.dart';
import '../../../services/vehicle_model_repository.dart';
import 'fresh_ego_model.dart';
import 'package:kovalink/src/models/road_lane_color.dart';
import 'package:kovalink/src/models/object_orientation.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/rendering.dart';

import '../../../models/road_scene.dart';
import 'fresh_projection.dart';
import '../scene3d/road_world_painter.dart' show SceneLayers;
import 'fresh_presentation_catalog.dart';
import 'fresh_projected_asset.dart';
import 'fresh_bev_style.dart';
import '../scene3d/scene_camera.dart' show TopDownCamera;
import '../scene3d/scene_director.dart' show BlindSpotMark;
import '../scene3d/scene_markers.dart' show SceneMarkers;

/// Clean-sheet Canvas-only road view. Pass the producer RoadScene, not a
/// manually display-filtered clone. HUD/warnings/navigation remain the parent's job.
class FreshRoadPainter extends CustomPainter {
  FreshRoadPainter({
    required this.scene,
    required this.night,
    this.layers = const SceneLayers(),
    this.viewport,
    this.egoModel,
    this.blindSpots = const [],
    this.bevCamera,
  }) : _rawPreview = false,
       syntheticStyles = const {},
       syntheticEgoStyle = FreshPresentationStyle.sedan;

  /// Explicit preview-only styles keyed by raw object LIST INDEX, not identity.
  /// Does not modify classification, flags, position or dimensions of scene.
  FreshRoadPainter.syntheticPreview({
    required this.scene,
    required this.night,
    required Map<int, FreshPresentationStyle> styles,
    this.syntheticEgoStyle = FreshPresentationStyle.sedan,
  }) : layers = const SceneLayers(),
       viewport = null,
       egoModel = null,
       blindSpots = const [],
       bevCamera = null,
       _rawPreview = true,
       syntheticStyles = Map.unmodifiable(styles);
  final bool _rawPreview;
  final Map<int, FreshPresentationStyle> syntheticStyles;
  final FreshPresentationStyle? syntheticEgoStyle;

  final VehicleModelLoadResult? egoModel;

  /// Director blind-spot marks (raw-scene policy with fade). Drawn the
  /// ID.4 BEV way: the car in the blind spot turns red and that side's lane
  /// line glows red, stronger while the blinker points there.
  final List<BlindSpotMark> blindSpots;
  final TopDownCamera? bevCamera;
  final RoadScene scene;
  final bool night;
  final SceneLayers layers;
  final Rect? viewport;
  final Paint _fill = Paint();
  final Paint _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  Color get _ground =>
      night ? const Color(0xff171d22) : const Color(0xfff4f5f6);
  Color get _road => night ? const Color(0xff252d33) : const Color(0xfff0f2f3);
  Color get _ink => night ? const Color(0xffe1eaeb) : const Color(0xff28363e);
  static const _cyan = Color(0xff25d5e5);
  static const _red = Color(0xffff534d);
  static const _amber = Color(0xffffbd58);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !size.width.isFinite || !size.height.isFinite) return;
    final camera = FreshProjection(
      size,
      viewport: viewport,
      topDown: bevCamera,
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, _fill..color = _ground);

    // A surface is inferred ONLY between two observed boundaries, never from
    // steering or an extrapolated endless road. Different sample grids are
    // merged at their original breakpoints, retaining every source corner.
    final lanes =
        scene.reportedLaneLines ??
        [
          if (scene.leftLane.isNotEmpty) LaneLine(points: scene.leftLane),
          if (scene.rightLane.isNotEmpty) LaneLine(points: scene.rightLane),
        ];
    final boundaries = scene.roadEdges.length >= 2
        ? scene.roadEdges
        : lanes.map((line) => line.points).toList(growable: false);
    if (boundaries.length >= 2) {
      _surface(canvas, camera, boundaries.first, boundaries.last);
    }

    if (bevCamera == null) {
      for (final edge
          in layers.lanes ? scene.roadEdges : <List<ScenePoint>>[]) {
        final color = night ? const Color(0xff69767b) : const Color(0xffbbc0c5);
        final extended = freshLaneDisplayPoints(edge);
        if (!identical(extended, edge)) {
          _line(canvas, camera, [extended.first, edge.first], color, 1.8);
        }
        // Preserve the observed boundary path and road-surface geometry.
        _line(canvas, camera, edge, color, 1.8);
      }
      if (layers.path && scene.plannedPathReported) _chasePath(canvas, camera);
      for (final lane in layers.lanes ? lanes : <LaneLine>[]) {
        final confidence = _unit(lane.probability) * _unit(lane.fade);
        final status = RoadLaneColor.overrideArgb(scene, lane);
        final color = status != null
            ? Color(status)
            : switch (lane.color) {
                LaneLineColor.yellow => const Color(0xffffd479),
                LaneLineColor.blue => const Color(0xff74bdff),
                _ => night ? const Color(0xffa1a7ae) : const Color(0xffa8afb7),
              };
        // Unknown is a distinct subdued line, not fabricated road semantics.
        final alpha = status != null
            ? (0.25 + 0.75 * lane.probability) * lane.fade.clamp(0.0, 1.0)
            : confidence * (lane.color == LaneLineColor.unknown ? .65 : 1);
        _lane(canvas, camera, lane, color.withValues(alpha: alpha));
      }
    } else {
      final edges = layers.lanes ? scene.roadEdges : <List<ScenePoint>>[];
      for (var i = 0; i < edges.length; i++) {
        final edge = edges[i];
        final color = night ? const Color(0xff9aa1b0) : const Color(0xffa9b0b8);
        final extended = freshLaneDisplayPoints(edge);
        if (!identical(extended, edge)) {
          _line(canvas, camera, [extended.first, edge.first], color, 1.8);
        }
        if (!FreshBevStyle.usable(edge)) {
          // Preserve the observed boundary path when it cannot be banded.
          _line(canvas, camera, edge, color, 1.8);
          continue;
        }
        // Curb: wide faint base plus a thin bright line (BEV app).
        final std = i < scene.roadEdgeStds.length ? scene.roadEdgeStds[i] : 0.0;
        final a = (std.isFinite ? .9 - std : .6).clamp(0.0, .6) / .6;
        for (final (half, alpha) in [(.275, .12), (.08, .85)]) {
          FreshBevStyle.ribbon(
            canvas,
            camera,
            edge,
            from: edge.first.forwardMeters,
            to: edge.last.forwardMeters,
            half: half,
            up: .004,
            color: (_) => color.withValues(alpha: alpha * a),
          );
        }
      }
      for (final lane in layers.lanes ? lanes : <LaneLine>[]) {
        final confidence = _unit(lane.probability) * _unit(lane.fade);
        final status = RoadLaneColor.overrideArgb(scene, lane);
        final color = status != null
            ? Color(status)
            : switch (lane.color) {
                LaneLineColor.yellow => const Color(0xffffd479),
                LaneLineColor.blue => const Color(0xff74bdff),
                _ => night ? const Color(0xffa1a7ae) : const Color(0xffa8afb7),
              };
        // Unknown is a distinct subdued line, not fabricated road semantics.
        final alpha = status != null
            ? (0.25 + 0.75 * lane.probability) * lane.fade.clamp(0.0, 1.0)
            : confidence * (lane.color == LaneLineColor.unknown ? .65 : 1);
        if (FreshBevStyle.usable(lane.points) && alpha > .02) {
          // Soft glow under the line (BEV app), same color, very faint.
          FreshBevStyle.ribbon(
            canvas,
            camera,
            lane.points,
            from: lane.points.first.forwardMeters,
            to: lane.points.last.forwardMeters,
            half: lane.style == LaneLineStyle.doubleSolid ? .375 : .275,
            up: .006,
            color: (_) => color.withValues(alpha: alpha * (night ? .08 : .10)),
          );
        }
        _lane(canvas, camera, lane, color.withValues(alpha: alpha));
      }
      if (layers.objects) _blindSpotLanes(canvas, camera, lanes);
      if (layers.path && scene.plannedPathReported) {
        _plannedPath(canvas, camera);
      }
      if (layers.lanes) _laneChangeArrow(canvas, camera, lanes);
      if (layers.objects && layers.path) _leadGlow(canvas, camera);
    }
    // Sort objects ONCE by center depth. No face/triangle sorting or mesh.
    // Live geometry uses the producer display list, including explicit empty.
    // Preview styles retain raw LIST INDEX semantics independently.
    final objects =
        (!layers.objects
                ? <TrackedObject>[]
                : _rawPreview
                ? scene.objects
                : scene.renderedObjects)
            .indexed
            .where(
              (entry) =>
                  entry.$2.distanceMeters.isFinite &&
                  entry.$2.leftMeters.isFinite &&
                  (_rawPreview ||
                      entry.$2.displayHoldUntilNanos == null ||
                      scene.monotonicTimeNanos <=
                          entry.$2.displayHoldUntilNanos!),
            )
            .toList(growable: false);
    objects.sort((a, b) {
      final d = (b.$2.distanceMeters + _dimensions(b.$2).$1 / 2).compareTo(
        a.$2.distanceMeters + _dimensions(a.$2).$1 / 2,
      );
      return d != 0 ? d : a.$1.compareTo(b.$1);
    });
    // Ego front bumper is x=0; tracked distances are measured from it.
    var egoPainted = false;
    for (final entry in objects) {
      if (!egoPainted &&
          entry.$2.distanceMeters + _dimensions(entry.$2).$1 / 2 <
              -FreshEgoModel(egoModel).length / 2) {
        _ego(canvas, camera);
        egoPainted = true;
      }
      _object(
        canvas,
        camera,
        entry.$2,
        syntheticStyle: syntheticStyles[entry.$1],
      );
    }
    if (!egoPainted) _ego(canvas, camera);
    // Screen-space aerial contrast only: no source geometry is clipped,
    // smoothed or erased. One simple gradient, no offscreen layer/blur.
    final fade = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [_ground.withValues(alpha: .94), _ground.withValues(alpha: 0)],
        stops: const [.12, 1],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height * .50));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height * .50), fade);
    canvas.restore();
  }

  static double _unit(double x) => x.isFinite ? x.clamp(0.0, 1.0) : 0;

  void _face(
    Canvas c,
    FreshProjection p,
    List<ScenePoint> points,
    Color color, {
    Color? outline,
    bool curved = false,
    Color? shade,
  }) {
    final projected = p.polygon(points);
    if (projected.length < 3) return;
    final path = Path();
    if (curved) {
      for (var i = 0; i < projected.length; i++) {
        final a = projected[i];
        final before = Offset.lerp(
          projected[(i + projected.length - 1) % projected.length],
          a,
          .80,
        )!;
        final after = Offset.lerp(
          a,
          projected[(i + 1) % projected.length],
          .20,
        )!;
        if (i == 0) {
          path.moveTo(before.dx, before.dy);
        } else {
          path.lineTo(before.dx, before.dy);
        }
        path.quadraticBezierTo(a.dx, a.dy, after.dx, after.dy);
      }
      path.close();
    } else {
      path.addPolygon(projected, true);
    }
    _fill
      ..shader = null
      ..color = color;
    if (shade != null) {
      _fill.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [color, shade],
      ).createShader(path.getBounds());
    }
    c.drawPath(path, _fill);
    _fill.shader = null;
    if (outline != null) {
      c.drawPath(
        path,
        _stroke
          ..color = outline
          ..strokeWidth = .65,
      );
    }
  }

  void _line(
    Canvas c,
    FreshProjection p,
    List<ScenePoint> points,
    Color color,
    double width,
  ) {
    _stroke
      ..color = color
      ..strokeWidth = width;
    for (final batch in freshGeometryBatches(points)) {
      final path = Path();
      for (var i = 1; i < batch.length; i++) {
        final segment = p.segment(batch[i - 1], batch[i]);
        if (segment == null) continue;
        path.moveTo(segment.$1.dx, segment.$1.dy);
        path.lineTo(segment.$2.dx, segment.$2.dy);
      }
      c.drawPath(path, _stroke);
    }
  }

  bool _ordered(List<ScenePoint> points) {
    if (points.length < 2) return false;
    for (var i = 0; i < points.length; i++) {
      if (!FreshProjection.valid(points[i]) ||
          (i > 0 && points[i].forwardMeters <= points[i - 1].forwardMeters)) {
        return false;
      }
    }
    return true;
  }

  void _surface(
    Canvas c,
    FreshProjection p,
    List<ScenePoint> a,
    List<ScenePoint> b,
  ) {
    if (!_ordered(a) || !_ordered(b)) return;
    var i = 0, j = 0;
    var x = math.max(a.first.forwardMeters, b.first.forwardMeters);
    final end = math.min(a.last.forwardMeters, b.last.forwardMeters);
    ScenePoint at(List<ScenePoint> line, int index, double forward) =>
        FreshProjection.mix(
          line[index],
          line[index + 1],
          (forward - line[index].forwardMeters) /
              (line[index + 1].forwardMeters - line[index].forwardMeters),
        );
    while (x < end) {
      while (i + 1 < a.length - 1 && a[i + 1].forwardMeters <= x) {
        i++;
      }
      while (j + 1 < b.length - 1 && b[j + 1].forwardMeters <= x) {
        j++;
      }
      final next = math.min(
        end,
        math.min(a[i + 1].forwardMeters, b[j + 1].forwardMeters),
      );
      if (next <= x) break;
      final al = at(a, i, x), ar = at(b, j, x);
      final bl = at(a, i, next), br = at(b, j, next);
      // Reject crossed source boundaries rather than invent a correction.
      if ((al.leftMeters - ar.leftMeters) * (bl.leftMeters - br.leftMeters) >
          0) {
        final ramp =
            ((x - math.max(a.first.forwardMeters, b.first.forwardMeters)) / 8)
                .clamp(0.0, 1.0);
        _face(c, p, [al, bl, br, ar], Color.lerp(_ground, _road, ramp)!);
      }
      x = next;
    }
  }

  void _chasePath(Canvas c, FreshProjection p) {
    // Narrow ribbon is a plan marker, NOT a claim of drivable road width.
    final points = scene.plannedPath;
    final tint = _cyan.withValues(alpha: scene.engaged ? 1 : .30);
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      if (!FreshProjection.valid(a) || !FreshProjection.valid(b)) continue;
      final dx = b.forwardMeters - a.forwardMeters,
          dy = b.leftMeters - a.leftMeters;
      final length = math.sqrt(dx * dx + dy * dy);
      if (!length.isFinite || length < .00001) continue;
      ScenePoint side(ScenePoint v, double sign) => ScenePoint(
        forwardMeters: v.forwardMeters - dy / length * .65 * sign,
        leftMeters: v.leftMeters + dx / length * .65 * sign,
        upMeters: v.upMeters,
      );
      _face(c, p, [side(a, 1), side(b, 1), side(b, -1), side(a, -1)], tint);
    }
  }

  double get _seconds => scene.monotonicTimeNanos / 1e9;

  /// Displayed lead car (same list the objects are drawn from), if any.
  TrackedObject? get _lead {
    for (final o in scene.renderedObjects) {
      if (o.isLead &&
          o.distanceMeters.isFinite &&
          o.leftMeters.isFinite &&
          !o.displayAsSideZone &&
          (o.displayHoldUntilNanos == null ||
              scene.monotonicTimeNanos <= o.displayHoldUntilNanos!)) {
        return o;
      }
    }
    return null;
  }

  void _plannedPath(Canvas c, FreshProjection p) {
    // Plan marker as in the BEV app: a 1.75 m ribbon fading with distance,
    // a flowing rainbow with bright edges while engaged, faint gray when not.
    // With a lead car it ends 1 m behind that car (Tesla-like); the fade is
    // measured on the whole plan so a lead change does not flash the color.
    final points = scene.plannedPath;
    if (!FreshBevStyle.usable(points)) return;
    final start = math.max(0.0, points.first.forwardMeters);
    final full = points.last.forwardMeters;
    if (!(full > start + 3)) return;
    final lead = layers.objects ? _lead : null;
    final cut = lead != null && lead.distanceMeters > 4
        ? lead.distanceMeters - 1
        : double.infinity;
    final end = math.min(full, cut);
    if (!(end > start + .5)) return;
    final taper = math.min(2.5, (end - start) * .5);
    double fade(double x) {
      final t = ((x - start) / (full - start)).clamp(0.0, 1.0);
      var f = (1 - t) * (1 - t);
      if (end < full) f *= ((end - x) / taper).clamp(0.0, 1.0);
      return f;
    }

    final engaged = scene.engaged;
    final seconds = _seconds;
    if (engaged) {
      FreshBevStyle.ribbon(
        c,
        p,
        points,
        from: start,
        to: end,
        half: FreshBevStyle.pathHalfWidth,
        up: .02,
        step: 1,
        color: (x) => FreshBevStyle.rainbowAt(
          x,
          seconds,
        ).withValues(alpha: .55 * fade(x)),
      );
      for (final side in [-1.0, 1.0]) {
        FreshBevStyle.ribbon(
          c,
          p,
          points,
          from: start,
          to: end,
          half: .06,
          offset: side * FreshBevStyle.pathEdgeOffset,
          up: .022,
          step: 1,
          color: (x) => FreshBevStyle.rainbowAt(
            x,
            seconds,
          ).withValues(alpha: .9 * fade(x)),
        );
      }
    } else {
      final gray = night ? FreshBevStyle.pathOff : FreshBevStyle.pathOffDay;
      FreshBevStyle.ribbon(
        c,
        p,
        points,
        from: start,
        to: end,
        half: FreshBevStyle.pathHalfWidth,
        up: .02,
        step: 1,
        color: (x) => gray.withValues(alpha: .24 * fade(x)),
      );
    }
  }

  /// Soft glow in the path color under the lead car while engaged.
  void _leadGlow(Canvas c, FreshProjection p) {
    final lead = _lead;
    if (lead == null || !scene.engaged || !scene.plannedPathReported) return;
    final (length, width, _) = _dimensions(lead);
    FreshBevStyle.glow(
      c,
      p,
      ScenePoint(
        forwardMeters: lead.distanceMeters + length / 2,
        leftMeters: lead.leftMeters,
        upMeters: .015,
      ),
      length * .95,
      width * 1.25,
      FreshBevStyle.rainbowAt(
        lead.distanceMeters,
        _seconds,
      ).withValues(alpha: .45),
    );
  }

  /// Inner lane line on one side (left: positive), if reported.
  List<ScenePoint> _innerLine(List<LaneLine> lanes, bool left) {
    List<ScenePoint>? best;
    var bestY = double.infinity;
    for (final lane in lanes) {
      if (!FreshBevStyle.usable(lane.points)) continue;
      final y = FreshBevStyle.leftAt(lane.points, 5);
      if (y == null || (left ? y <= .3 : y >= -.3) || y.abs() > 3.5) continue;
      if (y.abs() < bestY) {
        bestY = y.abs();
        best = lane.points;
      }
    }
    return best ?? const [];
  }

  /// Visible blind-spot marks (measured cars and side zones) per side.
  ///
  /// Like the warning overlay this reads the raw objects only, so a display
  /// hold can never create a blind-spot warning.
  @visibleForTesting
  Map<bool, double> get blindLaneStrength => _blindStrength;

  Map<bool, double> get _blindStrength {
    final out = <bool, double>{};
    if (!scene.telemetryFresh) return out;
    final raw = scene.withGeometry(
      plannedPath: scene.plannedPath,
      laneLines: scene.laneLines,
      roadEdges: scene.roadEdges,
      displayObjects: scene.objects,
      displayObjectHeadings: const {},
    );
    for (final mark in SceneMarkers.displayBlindSpots(raw, blindSpots)) {
      if (!_freshSide(mark.left)) continue;
      final k = _unit(mark.strength);
      if (k > (out[mark.left] ?? 0)) out[mark.left] = k;
    }
    return out;
  }

  /// Blind spot, BEV/Tesla style: a faint red wash on the adjacent lane
  /// beside/behind the ego and that side's lane line in red, bolder while
  /// the blinker points there. The car itself is tinted in [_object].
  void _blindSpotLanes(Canvas c, FreshProjection p, List<LaneLine> lanes) {
    for (final entry in _blindStrength.entries) {
      final left = entry.key, k = entry.value;
      if (k < .02) continue;
      final sign = left ? 1.0 : -1.0;
      final line = _innerLine(lanes, left);
      if (line.isEmpty) continue;
      double ends(double x) =>
          (math.min(x + 11, 2 - x) / 3).clamp(0.0, 1.0).toDouble();
      FreshBevStyle.ribbon(
        c,
        p,
        line,
        from: -11,
        to: 2,
        half: 1.65,
        offset: sign * 1.65,
        up: .012,
        step: 1,
        color: (x) => FreshBevStyle.bsdRed.withValues(alpha: k * .18 * ends(x)),
      );
      final toward = left ? scene.leftBlinker : scene.rightBlinker;
      final strength = k * (toward ? 1 : .55);
      double lineFade(double x) => x < -5
          ? ((x + 11) / 6).clamp(0.0, 1.0)
          : x > 12
          ? ((30 - x) / 18).clamp(0.0, 1.0)
          : 1.0;
      for (final (half, alpha) in [(.45, .25), (toward ? .15 : .10, .95)]) {
        FreshBevStyle.ribbon(
          c,
          p,
          line,
          from: -11,
          to: 30,
          half: half,
          up: .014,
          step: 1,
          color: (x) => FreshBevStyle.bsdRed.withValues(
            alpha: strength * alpha * lineFade(x),
          ),
        );
      }
    }
  }

  /// Red tint for a car in a blind-spot mark (matched by id, else position).
  bool _freshSide(bool left) {
    final bsd = scene.autoLaneChange;
    return bsd?.blindSpotFresh == true &&
        (left ? bsd?.blindSpotLeft : bsd?.blindSpotRight) == true;
  }

  double _danger(TrackedObject o) {
    if (!_freshSide(o.leftMeters > 0)) return 0;
    var k = 0.0;
    for (final mark in blindSpots) {
      final m = mark.object;
      if (m == null) continue;
      final same =
          identical(m, o) ||
          (m.id != null && m.id == o.id) ||
          (m.id == null &&
              (m.distanceMeters - o.distanceMeters).abs() < 1.5 &&
              (m.leftMeters - o.leftMeters).abs() < 1.2);
      if (same) k = math.max(k, _unit(mark.strength));
    }
    return k;
  }

  /// Amber lane-change arrow from the ego lane into the blinker side lane,
  /// with chevrons flowing forward (BEV app). Only above 30 km/h, where a
  /// blinker means a lane change rather than a turn.
  void _laneChangeArrow(Canvas c, FreshProjection p, List<LaneLine> lanes) {
    if (scene.leftBlinker == scene.rightBlinker) return;
    if (!(scene.speedKph >= 30)) return;
    final left = scene.leftBlinker;
    final sign = left ? 1.0 : -1.0;
    final inner = _innerLine(lanes, left);
    if (inner.isEmpty ||
        !scene.plannedPathReported ||
        !FreshBevStyle.usable(scene.plannedPath)) {
      return;
    }
    final path = scene.plannedPath;
    double center(double x) =>
        FreshBevStyle.usable(path) ? FreshBevStyle.leftAt(path, x) ?? 0 : 0;
    double target(double x) =>
        (FreshBevStyle.leftAt(inner, x) ?? sign * 1.8) + sign * 1.75;
    final arrow = <ScenePoint>[];
    for (var i = 0; i <= 28; i++) {
      final x = 4.0 + i;
      var t = ((x - 7) / 20).clamp(0.0, 1.0);
      t = t * t * (3 - 2 * t);
      final y = center(x) + (target(x) - center(x)) * t;
      arrow.add(ScenePoint(forwardMeters: x, leftMeters: y, upMeters: .024));
    }
    FreshBevStyle.ribbon(
      c,
      p,
      arrow,
      from: 4,
      to: 32,
      half: .55,
      up: .024,
      step: 1,
      color: (x) => FreshBevStyle.blinkAmber.withValues(
        alpha: .30 * ((x - 4) / 4).clamp(0.0, 1.0),
      ),
    );
    // Arc length along the arrow for evenly spaced flowing chevrons.
    final s = <double>[0];
    for (var i = 1; i < arrow.length; i++) {
      s.add(
        s.last +
            math.sqrt(
              math.pow(arrow[i].forwardMeters - arrow[i - 1].forwardMeters, 2) +
                  math.pow(arrow[i].leftMeters - arrow[i - 1].leftMeters, 2),
            ),
      );
    }
    (ScenePoint, double) at(double d) {
      var i = 1;
      while (i < arrow.length - 1 && s[i] < d) {
        i++;
      }
      final a = arrow[i - 1], b = arrow[i];
      final t = ((d - s[i - 1]) / math.max(1e-4, s[i] - s[i - 1])).clamp(
        0.0,
        1.0,
      );
      return (
        FreshProjection.mix(a, b, t),
        math.atan2(
          b.leftMeters - a.leftMeters,
          b.forwardMeters - a.forwardMeters,
        ),
      );
    }

    final total = s.last;
    final phase = (_seconds / .8) % 1;
    final count = (total / 9).round().clamp(2, 5);
    for (var k = 0; k < count; k++) {
      final u = (k + phase) / count;
      final (tip, heading) = at(4 + (total - 8) * u);
      FreshBevStyle.chevron(
        c,
        p,
        tip,
        heading,
        .9,
        1.1,
        FreshBevStyle.blinkAmber.withValues(alpha: .85 * math.sin(math.pi * u)),
      );
    }
    final (tip, heading) = at(total);
    FreshBevStyle.chevron(
      c,
      p,
      tip,
      heading,
      1.6,
      1.8,
      FreshBevStyle.blinkAmber.withValues(alpha: .9),
    );
  }

  void _lane(Canvas c, FreshProjection p, LaneLine lane, Color color) {
    final extended = freshLaneDisplayPoints(lane.points);
    if (!identical(extended, lane.points)) {
      _laneGeometry(
        c,
        p,
        lane.withGeometry([extended.first, lane.points.first]),
        color,
      );
    }
    // Keep original path batching and rasterization untouched.
    _laneGeometry(c, p, lane, color);
  }

  void _laneGeometry(Canvas c, FreshProjection p, LaneLine lane, Color color) {
    final points = lane.points;
    if (lane.style == LaneLineStyle.doubleSolid) {
      for (final shift in [-.10, .10]) {
        _line(
          c,
          p,
          points
              .map(
                (v) => ScenePoint(
                  forwardMeters: v.forwardMeters,
                  leftMeters: v.leftMeters + shift,
                  upMeters: v.upMeters,
                ),
              )
              .toList(growable: false),
          color,
          1.25,
        );
      }
      return;
    }
    if (lane.style != LaneLineStyle.dashed) {
      _line(c, p, points, color, 1.4);
      return;
    }
    // Metric dash subdivision with a constant bound per source segment.
    // Dashes are anchored in road meters, not screen-space guessed spacing.
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final segment = p.segment(a, b);
      if (segment == null) continue;
      final dx = b.forwardMeters - a.forwardMeters;
      if (dx.abs() < .00001) continue;
      // Perspective dashes need metric interpolation; subdivide at dash edges.
      // At most 48 dashes per original segment; beyond 384m, render as a thin
      // continuous distant line rather than drop geometry or allocate huge paths.
      if (dx.abs() > 384) {
        _line(c, p, [a, b], color.withValues(alpha: color.a * .55), 1);
        continue;
      }
      final odometer = scene.odometerMeters.isFinite
          ? scene.odometerMeters % 8
          : 0.0;
      final lo = math.min(a.forwardMeters, b.forwardMeters);
      final hi = math.max(a.forwardMeters, b.forwardMeters);
      for (var k = ((lo + odometer) / 8).floor(); k * 8 - odometer < hi; k++) {
        final start = math.max(lo, k * 8 - odometer);
        final end = math.min(hi, k * 8 + 3 - odometer);
        if (end <= start) continue;
        _line(
          c,
          p,
          [
            FreshProjection.mix(a, b, (start - a.forwardMeters) / dx),
            FreshProjection.mix(a, b, (end - a.forwardMeters) / dx),
          ],
          color,
          1.4,
        );
      }
    }
  }

  static (double, double, double) _dimensions(TrackedObject o) {
    final defaults = switch (o.kind) {
      TrackedObjectKind.vehicle => (4.6, 1.85, 1.45),
      TrackedObjectKind.truck => (9.0, 2.5, 3.2),
      TrackedObjectKind.pedestrian => (.5, .5, 1.7),
      TrackedObjectKind.cyclist => (1.8, .6, 1.7),
      TrackedObjectKind.trafficCone => (.4, .4, .7),
      TrackedObjectKind.unknown => (1.0, 1.0, 1.0),
    };
    double dimension(double? v, double fallback) =>
        v != null && v.isFinite && v > 0 ? v : fallback;
    return (
      dimension(o.lengthMeters, defaults.$1),
      dimension(o.widthMeters, defaults.$2),
      dimension(o.heightMeters, defaults.$3),
    );
  }

  void _object(
    Canvas c,
    FreshProjection p,
    TrackedObject o, {
    FreshPresentationStyle? syntheticStyle,
  }) {
    if (o.displayAsSideZone) {
      if (bevCamera != null && !_freshSide(o.leftMeters > 0)) return;
      // Occupancy without measured position: fixed ego-side band, never a car.
      // Raw distance/size are deliberately not used to imply precision.
      if (o.displayHoldUntilNanos != null &&
          scene.monotonicTimeNanos > o.displayHoldUntilNanos!) {
        return;
      }
      final side = o.leftMeters > 0 ? 1.0 : -1.0;
      _face(
        c,
        p,
        [
          ScenePoint(forwardMeters: -5, leftMeters: side * 1.8),
          ScenePoint(forwardMeters: .3, leftMeters: side * 1.8),
          ScenePoint(forwardMeters: .3, leftMeters: side * 2.4),
          ScenePoint(forwardMeters: -5, leftMeters: side * 2.4),
        ],
        Color(
          _rawPreview
              ? _amber.toARGB32()
              : o.displayPaint(
                  (bevCamera == null ? _amber : FreshBevStyle.bsdRed)
                      .toARGB32(),
                  scene.monotonicTimeNanos,
                ),
        ).withValues(alpha: .35),
      );
      return;
    }
    final (length, width, height) = _dimensions(o);
    // Classification and appearance remain separate from display continuity.
    final baseBody = night ? 0xffaab0b7 : 0xffb9bec5;
    final danger = _rawPreview ? 0.0 : _danger(o);
    final body = Color.lerp(
      Color(
        _rawPreview
            ? baseBody
            : o.displayPaint(baseBody, scene.monotonicTimeNanos),
      ),
      FreshBevStyle.dangerPaint,
      danger,
    )!;
    final heading = o.motionHeadingRadians;
    final yaw = _rawPreview
        ? (heading != null && heading.isFinite ? heading : 0.0)
        : ObjectOrientation.pose(
            scene,
            o,
            length,
            ObjectOrientation.laneYaw(scene, o.distanceMeters + length / 2),
          ).yaw;
    final co = math.cos(yaw), si = math.sin(yaw);
    // Preserve measured longitudinal center during rotation. Rear bumper
    // remains distanceMeters for the ordinary forward-facing case.
    ScenePoint point(double x, double y, double z) => ScenePoint(
      forwardMeters:
          o.distanceMeters + length / 2 + (x - length / 2) * co - y * si,
      leftMeters: o.leftMeters + (x - length / 2) * si + y * co,
      upMeters: z,
    );
    // Raw kind is the only live styling authority. A generic vehicle uses
    // the neutral reference car, not an invented SUV/bus subtype. Cyclists
    // remain bicycles; unknown objects retain their uncertainty marker.
    final style =
        syntheticStyle ??
        switch (o.kind) {
          TrackedObjectKind.vehicle => FreshPresentationStyle.sedan,
          TrackedObjectKind.truck => FreshPresentationStyle.truck,
          TrackedObjectKind.pedestrian => FreshPresentationStyle.pedestrian,
          _ => null,
        };
    if (style != null) {
      final asset = FreshProjectedAsset(style);
      final (al, aw, ah) = asset.dimensions;
      asset.paint(
        c,
        (x, y, z) =>
            p.project(point(x * length / al, y * width / aw, z * height / ah)),
        body: body,
        depth: (x, y, z) =>
            p.depth(point(x * length / al, y * width / aw, z * height / ah)),
      );
      if (o.brakeLights) {
        for (final side in [-1.0, 1.0]) {
          _line(
            c,
            p,
            [
              point(0, side * width * .24, height * .40),
              point(.03, side * width * .43, height * .40),
            ],
            _red,
            2.4,
          );
        }
      }
    } else {
      switch (o.kind) {
        case TrackedObjectKind.vehicle:
        case TrackedObjectKind.truck:
          _vehicle(
            c,
            p,
            point,
            length,
            width,
            height,
            body,
            truck: o.kind == TrackedObjectKind.truck,
            brake: o.brakeLights,
          );
        case TrackedObjectKind.pedestrian:
          _person(c, p, point, length / 2, height, width, body);
        case TrackedObjectKind.cyclist:
          _bicycle(c, p, point, length, width, height, body);
        case TrackedObjectKind.trafficCone:
          _cone(c, p, point, length, width, height);
        case TrackedObjectKind.unknown:
          _box(
            c,
            p,
            point,
            0,
            length,
            width / 2,
            0,
            height,
            const Color(0xffa1a6ad),
          );
          _line(
            c,
            p,
            [
              point(0, -width * .3, height * .8),
              point(0, width * .3, height * .2),
            ],
            _ink,
            1.2,
          );
      }
    }
    // Live warnings remain raw-scene policy in the host. Display holds must
    // not manufacture a current lead/BSM warning after the raw source clears.
    if (_rawPreview && (o.isLead || o.blindSpot)) {
      _line(
        c,
        p,
        [point(-.16, -width * .6, .04), point(-.16, width * .6, .04)],
        o.blindSpot ? _amber : _cyan,
        2.2,
      );
    }
  }

  void _box(
    Canvas c,
    FreshProjection p,
    ScenePoint Function(double, double, double) v,
    double rear,
    double front,
    double halfWidth,
    double bottom,
    double top,
    Color body,
  ) {
    final far = [
      v(front, -halfWidth, bottom),
      v(front, halfWidth, bottom),
      v(front, halfWidth, top),
      v(front, -halfWidth, top),
    ];
    final back = [
      v(rear, halfWidth, bottom),
      v(rear, -halfWidth, bottom),
      v(rear, -halfWidth, top),
      v(rear, halfWidth, top),
    ];
    // A handful of analytic convex faces; backface culling, not triangle sort.
    void face(List<ScenePoint> vertices, Color color) {
      final q = p.polygon(vertices);
      if (q.length < 3) return;
      var area = 0.0;
      for (var i = 0; i < q.length; i++) {
        final a = q[i], b = q[(i + 1) % q.length];
        area += a.dx * b.dy - b.dx * a.dy;
      }
      if (area >= 0) return;
      _face(c, p, vertices, color);
    }

    face(far, Color.lerp(body, const Color(0xff172b37), .24)!);
    face(back, Color.lerp(body, const Color(0xff172b37), .32)!);
    face([
      v(front, halfWidth, bottom),
      v(rear, halfWidth, bottom),
      v(rear, halfWidth, top),
      v(front, halfWidth, top),
    ], Color.lerp(body, const Color(0xff172b37), .18)!);
    face([
      v(rear, -halfWidth, bottom),
      v(front, -halfWidth, bottom),
      v(front, -halfWidth, top),
      v(rear, -halfWidth, top),
    ], Color.lerp(body, const Color(0xff172b37), .26)!);
    _face(c, p, [
      v(rear, -halfWidth, top),
      v(front, -halfWidth, top),
      v(front, halfWidth, top),
      v(rear, halfWidth, top),
    ], body);
  }

  void _vehicle(
    Canvas c,
    FreshProjection p,
    ScenePoint Function(double, double, double) v,
    double l,
    double w,
    double h,
    Color body, {
    bool truck = false,
    bool brake = false,
  }) {
    final glass = night ? const Color(0xff343c46) : const Color(0xff424a53);
    final edge = Color.lerp(body, const Color(0xff424852), .36)!;
    final bright = Color.lerp(body, const Color(0xffffffff), .65)!;
    // A fixed number of nested, translucent contact footprints: no blur,
    // saveLayer, textures, mesh sorting, or unbounded tessellation.
    for (var layer = 3; layer >= 0; layer--) {
      final spread = .025 * layer;
      final q = p.polygon([
        v(-l * spread, -w * (.46 + spread), .015),
        v(l * (1 + spread), -w * (.46 + spread), .015),
        v(l * (1 + spread), w * (.46 + spread), .015),
        v(-l * spread, w * (.46 + spread), .015),
      ]);
      if (q.length == 4) {
        final shadow = Path();
        for (var i = 0; i < q.length; i++) {
          final before = Offset.lerp(q[(i + 3) % 4], q[i], .74)!;
          final after = Offset.lerp(q[i], q[(i + 1) % 4], .26)!;
          if (i == 0) {
            shadow.moveTo(before.dx, before.dy);
          } else {
            shadow.lineTo(before.dx, before.dy);
          }
          shadow.quadraticBezierTo(q[i].dx, q[i].dy, after.dx, after.dy);
        }
        shadow.close();
        c.drawPath(
          shadow,
          _fill
            ..color = const Color(
              0xff28303a,
            ).withValues(alpha: night ? .10 : .045),
        );
      }
    }
    if (truck) {
      _box(c, p, v, .02, l * .98, w * .49, h * .11, h * .32, edge);
      _box(c, p, v, .03, l * .72, w * .49, h * .32, h, body);
      _box(c, p, v, l * .74, l * .98, w * .46, h * .30, h * .78, bright);
      _face(c, p, [
        v(l * .985, -w * .39, h * .50),
        v(l * .985, w * .39, h * .50),
        v(l * .985, w * .39, h * .71),
        v(l * .985, -w * .39, h * .71),
      ], glass);
      // Door split, frame and bumper are dimensional cues, not cargo markings.
      _line(c, p, [v(.015, 0, h * .36), v(.015, 0, h * .96)], edge, .7);
      _line(
        c,
        p,
        [v(.015, -w * .43, h * .36), v(.015, w * .43, h * .36)],
        edge,
        1,
      );
    } else {
      // Original tapered passenger-car shell. All coordinates are local
      // fractions of reported dimensions; no asset or subtype inference.
      List<ScenePoint> ring(double z, double inset) => [
        v(l * .015, -w * (.34 - inset), h * z),
        v(l * .07, -w * (.46 - inset), h * z),
        v(l * .25, -w * (.50 - inset), h * z),
        v(l * .77, -w * (.48 - inset), h * z),
        v(l * .94, -w * (.41 - inset), h * z),
        v(l, -w * (.28 - inset), h * z),
        v(l, w * (.28 - inset), h * z),
        v(l * .94, w * (.41 - inset), h * z),
        v(l * .77, w * (.48 - inset), h * z),
        v(l * .25, w * (.50 - inset), h * z),
        v(l * .07, w * (.46 - inset), h * z),
        v(l * .015, w * (.34 - inset), h * z),
      ];
      // Tires are vertical metric ellipses, retaining heading/perspective.
      for (final side in [-1.0, 1.0]) {
        for (final x in [.21, .78]) {
          final tire = List.generate(12, (i) {
            final angle = i * math.pi / 6;
            return v(
              l * x + h * .21 * math.cos(angle),
              side * w * .49,
              h * .24 + h * .21 * math.sin(angle),
            );
          });
          _face(c, p, tire, const Color(0xff34383d));
        }
      }
      final lower = ring(.15, .045), belt = ring(.60, 0);
      // Render only outward-facing body panels, then the upper shell.
      for (var i = 0; i < belt.length; i++) {
        final j = (i + 1) % belt.length;
        final face = [lower[i], lower[j], belt[j], belt[i]];
        final q = p.polygon(face);
        var area = 0.0;
        for (var k = 0; k < q.length; k++) {
          final a = q[k], b = q[(k + 1) % q.length];
          area += a.dx * b.dy - b.dx * a.dy;
        }
        if (area < 0) {
          _face(
            c,
            p,
            face,
            Color.lerp(body, edge, i < 5 ? .45 : .20)!,
            shade: Color.lerp(body, const Color(0xff343e48), .46)!,
          );
        }
      }
      _face(
        c,
        p,
        belt,
        body,
        curved: true,
        shade: Color.lerp(body, edge, .20)!,
      );
      // Trunk and hood facets make the upper surfaces distinguishable from
      // the rear fascia, rather than one flat rectangular body slab.
      _face(c, p, [
        v(l * .04, -w * .34, h * .605),
        v(l * .19, -w * .40, h * .64),
        v(l * .19, w * .40, h * .64),
        v(l * .04, w * .34, h * .605),
      ], bright);
      _face(c, p, [
        v(l * .78, -w * .37, h * .61),
        v(l * .95, -w * .30, h * .605),
        v(l * .95, w * .30, h * .605),
        v(l * .78, w * .37, h * .61),
      ], bright);
      // Raised fastback greenhouse with narrow body rails and sloping glass.
      final rl = v(l * .20, -w * .36, h * .64);
      final rr = v(l * .20, w * .36, h * .64);
      final tl = v(l * .41, -w * .30, h * .96);
      final tr = v(l * .41, w * .30, h * .96);
      final fl = v(l * .62, -w * .30, h);
      final fr = v(l * .62, w * .30, h);
      final hl = v(l * .78, -w * .36, h * .61);
      final hr = v(l * .78, w * .36, h * .61);
      _face(c, p, [rl, hl, fl, tl], edge);
      _face(c, p, [hr, rr, tr, fr], edge);
      _face(c, p, [hl, hr, fr, fl], glass);
      _face(
        c,
        p,
        [rr, rl, tl, tr],
        glass,
        curved: true,
        shade: Color.lerp(glass, body, .25)!,
      );
      _face(
        c,
        p,
        [tl, fl, fr, tr],
        glass,
        curved: true,
        shade: Color.lerp(glass, body, .18)!,
      );
      // Roof light reflection kept quiet and monochrome; no cartoon outline.
      _face(c, p, [
        v(l * .43, -w * .27, h * .969),
        v(l * .60, -w * .27, h * 1.003),
        v(l * .60, w * .27, h * 1.003),
        v(l * .43, w * .27, h * .969),
      ], Color.lerp(glass, body, .23)!);
      for (final side in [-1.0, 1.0]) {
        _line(
          c,
          p,
          [
            v(l * .20, side * w * .37, h * .64),
            v(l * .41, side * w * .315, h * .97),
            v(l * .62, side * w * .315, h * 1.005),
            v(l * .79, side * w * .37, h * .61),
          ],
          bright,
          .8,
        );
        _line(
          c,
          p,
          [
            v(l * .49, side * w * .415, h * .54),
            v(l * .49, side * w * .34, h * .98),
          ],
          body,
          1,
        );
        // Body-colored mirrors and hood crease are fixed bounded geometry.
        _face(c, p, [
          v(l * .70, side * w * .44, h * .59),
          v(l * .70, side * w * .56, h * .57),
          v(l * .76, side * w * .55, h * .59),
          v(l * .76, side * w * .43, h * .64),
        ], body);
        _line(
          c,
          p,
          [
            v(l * .84, side * w * .29, h * .54),
            v(l * .95, side * w * .24, h * .54),
          ],
          bright,
          .7,
        );
      }
      _line(
        c,
        p,
        [v(l * .035, -w * .34, h * .43), v(l * .035, w * .34, h * .43)],
        edge,
        .8,
      );
      _line(
        c,
        p,
        [v(l * .025, -w * .29, h * .24), v(l * .025, w * .29, h * .24)],
        edge,
        1.2,
      );
    }
    for (final side in [-1.0, 1.0]) {
      _line(
        c,
        p,
        [v(0, w * .24 * side, h * .44), v(l * .025, w * .40 * side, h * .44)],
        brake ? _red : const Color(0xff805253),
        brake ? 2.4 : 1.1,
      );
      _line(
        c,
        p,
        [
          v(l + .005, w * .23 * side, h * .45),
          v(l * .98, w * .38 * side, h * .45),
        ],
        bright,
        1,
      );
    }
  }

  void _person(
    Canvas c,
    FreshProjection p,
    ScenePoint Function(double, double, double) v,
    double x,
    double h,
    double w,
    Color body,
  ) {
    _line(
      c,
      p,
      [v(x, -w * .29, 0), v(x, 0, h * .43), v(x, w * .29, 0)],
      _ink,
      2.4,
    );
    _face(c, p, [
      v(x, -w * .32, h * .4),
      v(x, w * .32, h * .4),
      v(x, w * .45, h * .77),
      v(x, -w * .45, h * .77),
    ], body);
    _line(
      c,
      p,
      [
        v(x, -w * .66, h * .40),
        v(x, -w * .4, h * .71),
        v(x, w * .4, h * .71),
        v(x, w * .66, h * .40),
      ],
      body,
      2,
    );
    final head = p.project(v(x, 0, h * .91)),
        edge = p.project(v(x, w * .23, h * .91));
    if (head != null && edge != null) {
      c.drawCircle(
        head,
        (head - edge).distance.clamp(.8, 24.0),
        _fill..color = const Color(0xff91979d),
      );
    }
  }

  void _bicycle(
    Canvas c,
    FreshProjection p,
    ScenePoint Function(double, double, double) v,
    double l,
    double w,
    double h,
    Color body,
  ) {
    for (final x in [l * .18, l * .82]) {
      final ring = List.generate(13, (i) {
        final angle = i * math.pi / 6;
        return v(
          x + math.cos(angle) * l * .17,
          0,
          h * .20 + math.sin(angle) * h * .19,
        );
      });
      _line(c, p, ring, _ink, 1.6);
    }
    _line(
      c,
      p,
      [
        v(l * .18, 0, h * .2),
        v(l * .47, 0, h * .48),
        v(l * .65, 0, h * .2),
        v(l * .18, 0, h * .2),
        v(l * .39, 0, h * .2),
        v(l * .6, 0, h * .52),
        v(l * .82, 0, h * .2),
      ],
      _cyan,
      1.3,
    );
    _line(
      c,
      p,
      [
        v(l * .4, 0, h * .25),
        v(l * .55, 0, h * .47),
        v(l * .42, 0, h * .58),
        v(l * .57, 0, h * .84),
        v(l * .78, 0, h * .58),
      ],
      body,
      2.6,
    );
    final head = p.project(v(l * .59, 0, h * .95)),
        edge = p.project(v(l * .59, w * .24, h * .95));
    if (head != null && edge != null) {
      c.drawCircle(
        head,
        (head - edge).distance.clamp(1.0, 20.0),
        _fill..color = body,
      );
    }
  }

  void _cone(
    Canvas c,
    FreshProjection p,
    ScenePoint Function(double, double, double) v,
    double l,
    double w,
    double h,
  ) {
    _face(c, p, [
      v(0, -w * .5, 0),
      v(l, -w * .5, 0),
      v(l, w * .5, 0),
      v(0, w * .5, 0),
    ], const Color(0xff343b40));
    _face(c, p, [
      v(l * .5, -w * .42, h * .08),
      v(l * .5, w * .42, h * .08),
      v(l * .5, 0, h),
    ], const Color(0xffff9756));
    _face(c, p, [
      v(l * .5, -w * .26, h * .43),
      v(l * .5, w * .26, h * .43),
      v(l * .5, w * .17, h * .62),
      v(l * .5, -w * .17, h * .62),
    ], const Color(0xfffff1d6));
  }

  void _ego(Canvas c, FreshProjection p) {
    final selected = FreshEgoModel(egoModel);
    if (!selected.approvedDefault) {
      selected.paint(c, p, night: night, scene: scene);
      return;
    }
    ScenePoint v(double x, double y, double z) =>
        ScenePoint(forwardMeters: x - 4.6, leftMeters: y, upMeters: z);
    if (syntheticEgoStyle != null) {
      FreshProjectedAsset(syntheticEgoStyle!).paint(
        c,
        (x, y, z) => p.project(v(x, y, z)),
        body: night ? const Color(0xffd6e7ec) : const Color(0xfff7faf5),
        depth: (x, y, z) => p.depth(v(x, y, z)),
      );
      if (scene.brakeActive) {
        for (final side in [-1.0, 1.0]) {
          _line(
            c,
            p,
            [v(0, side * .44, .58), v(.03, side * .80, .58)],
            _red,
            2.4,
          );
        }
      }
    } else {
      _vehicle(
        c,
        p,
        v,
        4.6,
        1.85,
        1.45,
        night ? const Color(0xffd6e7ec) : const Color(0xfff7faf5),
        brake: scene.brakeActive,
      );
    }
    for (final side in [-1.0, 1.0]) {
      if (side > 0 ? scene.leftBlinker : scene.rightBlinker) {
        _line(
          c,
          p,
          [v(.02, side * .63, .52), v(.02, side * .88, .52)],
          _amber,
          2.5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant FreshRoadPainter oldDelegate) =>
      !identical(scene, oldDelegate.scene) ||
      night != oldDelegate.night ||
      !identical(egoModel, oldDelegate.egoModel) ||
      layers != oldDelegate.layers ||
      bevCamera != oldDelegate.bevCamera ||
      !identical(blindSpots, oldDelegate.blindSpots) ||
      viewport != oldDelegate.viewport ||
      _rawPreview != oldDelegate._rawPreview ||
      syntheticStyles != oldDelegate.syntheticStyles ||
      syntheticEgoStyle != oldDelegate.syntheticEgoStyle;
}
