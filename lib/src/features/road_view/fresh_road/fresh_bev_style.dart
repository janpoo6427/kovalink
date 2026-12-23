import 'dart:math' as math;
import 'dart:typed_data';

import 'dart:ui' show Vertices, VertexMode;

import 'package:flutter/rendering.dart';

import '../../../models/road_scene.dart';
import 'fresh_projection.dart';

/// Driving look shared with the ID.4 BEV app (geniuth/id4-bev BevRenderer):
/// a wide path ribbon fading with distance, a flowing rainbow while engaged
/// that ends behind the lead car, a lead glow, curb-like road edges, soft
/// lane glow, Tesla-style blind-spot red (car + lane line) and an amber
/// lane-change arrow. Display only: every input is the scene's own geometry,
/// nothing here changes telemetry or warning policy.
///
/// Ribbons are metric ground bands drawn with per-vertex colors
/// ([Canvas.drawVertices]), so alpha fades smoothly along their length.
abstract final class FreshBevStyle {
  static const pathOff = Color(0xffbfc7d6);
  static const pathOffDay = Color(0xff7d8796);
  static const blinkAmber = Color(0xffffa81f);
  static const bsdRed = Color(0xffff3833);
  static const dangerPaint = Color(0xffeb332e);

  /// Path ribbon width [m] and the engaged edge offset, as in the BEV app.
  static const pathHalfWidth = .875;
  static const pathEdgeOffset = .82;

  /// Rainbow hue flowing forward: 45 m per cycle, 0.35 cycles/s.
  static Color rainbowAt(double forward, double seconds) {
    final phase = (seconds * .35) % 1;
    var u = (forward / 45 - phase) % 1;
    if (u < 0) u += 1;
    final h = u * 6;
    final i = h.floor();
    final f = h - i;
    const s = .70, v = 1.0;
    final p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
    final (r, g, b) = switch (i % 6) {
      0 => (v, t, p),
      1 => (q, v, p),
      2 => (p, v, t),
      3 => (p, q, v),
      4 => (t, p, v),
      _ => (v, p, q),
    };
    return Color.from(alpha: 1, red: r, green: g, blue: b);
  }

  /// Left offset of [line] at [forward]; flat before/after its ends.
  /// Returns null for unusable geometry.
  static double? leftAt(List<ScenePoint> line, double forward) {
    if (line.isEmpty) return null;
    if (line.length == 1 || forward <= line.first.forwardMeters) {
      return line.first.leftMeters.isFinite ? line.first.leftMeters : null;
    }
    if (forward >= line.last.forwardMeters) {
      return line.last.leftMeters.isFinite ? line.last.leftMeters : null;
    }
    for (var i = 1; i < line.length; i++) {
      final a = line[i - 1], b = line[i];
      if (b.forwardMeters < forward) continue;
      final dx = b.forwardMeters - a.forwardMeters;
      if (!(dx > 1e-6)) return a.leftMeters.isFinite ? a.leftMeters : null;
      final y =
          a.leftMeters +
          (b.leftMeters - a.leftMeters) * ((forward - a.forwardMeters) / dx);
      return y.isFinite ? y : null;
    }
    return null;
  }

  static bool usable(List<ScenePoint> line) {
    if (line.length < 2) return false;
    for (var i = 0; i < line.length; i++) {
      if (!FreshProjection.valid(line[i])) return false;
      if (i > 0 && line[i].forwardMeters <= line[i - 1].forwardMeters) {
        return false;
      }
    }
    return true;
  }

  /// Ground band along [line] from [from] to [to] (forward meters), pushed
  /// [offset] to the left along the line's normal, [half] meters each side.
  /// [color] gives the RGBA at each forward position (alpha included).
  static void ribbon(
    Canvas canvas,
    FreshProjection p,
    List<ScenePoint> line, {
    required double from,
    required double to,
    required double half,
    required Color Function(double forward) color,
    double offset = 0,
    double up = .01,
    double step = 1.5,
  }) {
    if (!(to > from) || !from.isFinite || !to.isFinite) return;
    // Sample only the visible longitudinal interval. A distant finite endpoint
    // must not allocate one vertex per metre outside the phone viewport.
    final camera = p.topDown;
    if (camera != null) {
      final margin = half.abs() + offset.abs() + 2;
      final scale = camera.scale;
      if (!(scale > 0)) return;
      from = math.max(
        from,
        (camera.origin.dy - p.size.height) / scale - margin,
      );
      to = math.min(to, camera.origin.dy / scale + margin);
    }
    if (!(to > from) || !(step > 0)) return;
    step = math.max(step, (to - from) / 512);
    final xs = <double>[];
    final count = ((to - from) / step).ceil().clamp(1, 512);
    for (var i = 0; i < count; i++) {
      xs.add(from + i * step);
    }
    xs.add(to);
    final left = <Offset?>[], right = <Offset?>[];
    final colors = <Color>[];
    for (final x in xs) {
      final y = leftAt(line, x);
      if (y == null) {
        left.add(null);
        right.add(null);
        colors.add(const Color(0x00000000));
        continue;
      }
      final ya = leftAt(line, x - .75) ?? y, yb = leftAt(line, x + .75) ?? y;
      final slope = (yb - ya) / 1.5;
      final k = 1 / math.sqrt(1 + slope * slope);
      ScenePoint at(double d) => ScenePoint(
        forwardMeters: x - slope * k * d,
        leftMeters: y + k * d,
        upMeters: up,
      );
      left.add(p.project(at(offset + half)));
      right.add(p.project(at(offset - half)));
      colors.add(color(x));
    }
    final positions = <Offset>[], vertexColors = <Color>[];
    for (var i = 1; i < xs.length; i++) {
      final l0 = left[i - 1], r0 = right[i - 1], l1 = left[i], r1 = right[i];
      if (l0 == null || r0 == null || l1 == null || r1 == null) continue;
      final c0 = colors[i - 1], c1 = colors[i];
      if (c0.a <= .003 && c1.a <= .003) continue;
      positions.addAll([l0, r0, r1, l0, r1, l1]);
      vertexColors.addAll([c0, c0, c1, c0, c1, c1]);
    }
    _triangles(canvas, positions, vertexColors);
  }

  /// Soft ground ellipse: [color] at the center fading to clear at the rim.
  static void glow(
    Canvas canvas,
    FreshProjection p,
    ScenePoint center,
    double radiusForward,
    double radiusLeft,
    Color color, {
    double heading = 0,
  }) {
    const segments = 28;
    final c = p.project(center);
    if (c == null) return;
    final ch = math.cos(heading), sh = math.sin(heading);
    final rim = <Offset?>[
      for (var k = 0; k <= segments; k++)
        p.project(
          ScenePoint(
            forwardMeters:
                center.forwardMeters +
                radiusForward * math.cos(2 * math.pi * k / segments) * ch -
                radiusLeft * math.sin(2 * math.pi * k / segments) * sh,
            leftMeters:
                center.leftMeters +
                radiusForward * math.cos(2 * math.pi * k / segments) * sh +
                radiusLeft * math.sin(2 * math.pi * k / segments) * ch,
            upMeters: center.upMeters,
          ),
        ),
    ];
    final clear = color.withValues(alpha: 0);
    final positions = <Offset>[], colors = <Color>[];
    for (var k = 1; k <= segments; k++) {
      final a = rim[k - 1], b = rim[k];
      if (a == null || b == null) continue;
      positions.addAll([c, a, b]);
      colors.addAll([color, clear, clear]);
    }
    _triangles(canvas, positions, colors);
  }

  /// Filled chevron (∧ pointing along +forward at [forward] on [line]).
  static void chevron(
    Canvas canvas,
    FreshProjection p,
    ScenePoint tip,
    double headingRadians,
    double halfWidth,
    double length,
    Color color,
  ) {
    if (color.a < .01) return;
    final co = math.cos(headingRadians), si = math.sin(headingRadians);
    ScenePoint local(double x, double y) => ScenePoint(
      forwardMeters: tip.forwardMeters + x * co - y * si,
      leftMeters: tip.leftMeters + x * si + y * co,
      upMeters: tip.upMeters,
    );
    final q = p.polygon([
      local(0, 0),
      local(-length, halfWidth),
      local(-length * .62, 0),
      local(-length, -halfWidth),
    ]);
    if (q.length < 3) return;
    canvas.drawPath(Path()..addPolygon(q, true), Paint()..color = color);
  }

  static void _triangles(
    Canvas canvas,
    List<Offset> positions,
    List<Color> colors,
  ) {
    if (positions.length < 3) return;
    final xy = Float32List(positions.length * 2);
    final argb = Int32List(colors.length);
    for (var i = 0; i < positions.length; i++) {
      xy[i * 2] = positions[i].dx;
      xy[i * 2 + 1] = positions[i].dy;
      argb[i] = colors[i].toARGB32();
    }
    canvas.drawVertices(
      Vertices.raw(VertexMode.triangles, xy, colors: argb),
      BlendMode.dst,
      Paint(),
    );
  }
}
