import 'dart:math' as math;
import 'package:flutter/rendering.dart';
import 'fresh_presentation_catalog.dart' show FreshPresentationStyle;

/// Shared original metric geometry. The caller supplies its camera projection;
/// style is explicit presentation metadata, never inferred from raw tracking.
class FreshProjectedAsset {
  const FreshProjectedAsset(this.style);
  final FreshPresentationStyle style;
  (double, double, double) get dimensions => switch (style) {
    FreshPresentationStyle.sedan => (4.6, 1.85, 1.45),
    FreshPresentationStyle.suv => (4.8, 2.0, 1.9),
    FreshPresentationStyle.truck => (8.5, 2.5, 3.4),
    FreshPresentationStyle.bus => (11.0, 2.6, 3.1),
    FreshPresentationStyle.motorcycle => (2.15, .78, 1.65),
    FreshPresentationStyle.pedestrian => (.6, .62, 1.8),
  };
  void paint(
    Canvas c,
    Offset? Function(double, double, double) project, {
    Color body = const Color(0xffb8c0c8),
    double Function(double, double, double)? depth,
  }) {
    final g = _Geometry(c, project, body, depth ?? (x, y, z) => x + y - z * .3);
    switch (style) {
      case FreshPresentationStyle.sedan:
        g.car(false);
      case FreshPresentationStyle.suv:
        g.car(true);
      case FreshPresentationStyle.truck:
        g.commercial(false);
      case FreshPresentationStyle.bus:
        g.commercial(true);
      case FreshPresentationStyle.motorcycle:
        g.motorcycle();
      case FreshPresentationStyle.pedestrian:
        g.person();
    }
    g.flush();
  }
}

typedef _V = (double, double, double);

class _Geometry {
  _Geometry(this.c, this.project, this.body, this.depth);
  final double Function(double, double, double) depth;
  final List<(double, int, void Function())> commands = [];
  bool flushing = false;
  void enqueue(List<_V> vs, void Function() draw) {
    final d =
        vs.map((v) => depth(v.$1, v.$2, v.$3)).reduce((a, b) => a + b) /
        vs.length;
    commands.add((d, commands.length, draw));
  }

  void flush() {
    commands.sort((a, b) {
      final d = b.$1.compareTo(a.$1);
      return d != 0 ? d : a.$2.compareTo(b.$2);
    });
    flushing = true;
    for (final cmd in commands) {
      cmd.$3();
    }
  }

  final Canvas c;
  final Offset? Function(double, double, double) project;
  final Color body;
  static const glass = Color(0xff35414d), tire = Color(0xff30363d);
  final Paint p = Paint()..isAntiAlias = true;
  Color tone(double n) => Color.lerp(
    body,
    n < 0 ? const Color(0xff26313b) : const Color(0xffffffff),
    n.abs(),
  )!;
  List<Offset>? points(List<_V> vs) {
    final q = vs.map((v) => project(v.$1, v.$2, v.$3)).toList();
    return q.any((v) => v == null) ? null : q.cast<Offset>();
  }

  void face(List<_V> vs, Color color, {bool curved = false, Color? shade}) {
    if (!flushing) {
      enqueue(vs, () => face(vs, color, curved: curved, shade: shade));
      return;
    }
    final q = points(vs);
    if (q == null || q.length < 3) return;
    final path = Path();
    if (curved) {
      for (var i = 0; i < q.length; i++) {
        final a = q[i],
            b = Offset.lerp(q[(i + q.length - 1) % q.length], a, .83)!,
            d = Offset.lerp(a, q[(i + 1) % q.length], .17)!;
        if (i == 0) {
          path.moveTo(b.dx, b.dy);
        } else {
          path.lineTo(b.dx, b.dy);
        }
        path.quadraticBezierTo(a.dx, a.dy, d.dx, d.dy);
      }
      path.close();
    } else {
      path.addPolygon(q, true);
    }
    p
      ..style = PaintingStyle.fill
      ..shader = null
      ..color = color;
    if (shade != null) {
      p.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [color, shade],
      ).createShader(path.getBounds());
    }
    c.drawPath(path, p);
    p.shader = null;
  }

  void line(List<_V> vs, Color color, [double width = 1]) {
    if (!flushing) {
      enqueue(vs, () => line(vs, color, width));
      return;
    }
    final q = points(vs);
    if (q == null) return;
    c.drawPath(
      Path()..addPolygon(q, false),
      p
        ..shader = null
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
    p.style = PaintingStyle.fill;
  }

  void box(double a, double b, double w, double z, double h, Color color) {
    face([
      (a, -w, z),
      (b, -w, z),
      (b, -w, h),
      (a, -w, h),
    ], Color.lerp(color, tire, .30)!);
    face([
      (b, w, z),
      (a, w, z),
      (a, w, h),
      (b, w, h),
    ], Color.lerp(color, tire, .22)!);
    face([
      (b, -w, z),
      (b, w, z),
      (b, w, h),
      (b, -w, h),
    ], Color.lerp(color, tire, .18)!);
    face(
      [(a, w, z), (a, -w, z), (a, -w, h), (a, w, h)],
      color,
      shade: Color.lerp(color, tire, .32)!,
    );
    face([
      (a, -w, h),
      (b, -w, h),
      (b, w, h),
      (a, w, h),
    ], Color.lerp(color, const Color(0xffffffff), .32)!);
  }

  void shadow(double l, double w) {
    final saved = flushing;
    flushing = true;
    for (var i = 3; i >= 0; i--) {
      final s = i * .06;
      face(
        [
          (-s, -w / 2 - s, .015),
          (l + s, -w / 2 - s, .015),
          (l + s, w / 2 + s, .015),
          (-s, w / 2 + s, .015),
        ],
        tire.withValues(alpha: .045),
        curved: true,
      );
    }
    flushing = saved;
  }

  void wheel(double x, double y, double r) {
    face(
      List.generate(16, (i) {
        final a = i * math.pi / 8;
        return (x + math.cos(a) * r, y, r + math.sin(a) * r);
      }),
      tire,
      curved: true,
    );
    face(
      List.generate(12, (i) {
        final a = i * math.pi / 6;
        return (
          x + math.cos(a) * r * .62,
          y * 1.003,
          r + math.sin(a) * r * .62,
        );
      }),
      const Color(0xff8f99a3),
      curved: true,
    );
  }

  void car(bool suv) {
    final l = suv ? 4.8 : 4.6, w = suv ? 2.0 : 1.85, h = suv ? 1.9 : 1.45;
    shadow(l, w);
    for (final side in [-1.0, 1.0]) {
      wheel(l * .21, side * w * .515, suv ? .39 : .32);
      wheel(l * .79, side * w * .515, suv ? .39 : .32);
    }
    List<_V> ring(double z, double inset) => [
      (.04, -w * (.34 - inset), z),
      (.25, -w * (.47 - inset), z),
      (l * .30, -w * (.50 - inset), z),
      (l * .76, -w * (.48 - inset), z),
      (l - .25, -w * (.41 - inset), z),
      (l, -w * (.27 - inset), z),
      (l, w * (.27 - inset), z),
      (l - .25, w * (.41 - inset), z),
      (l * .76, w * (.48 - inset), z),
      (l * .30, w * (.50 - inset), z),
      (.25, w * (.47 - inset), z),
      (.04, w * (.34 - inset), z),
    ];
    final lower = ring(.22, .025), belt = ring(h * .55, 0);
    for (var i = 0; i < belt.length; i++) {
      final j = (i + 1) % belt.length;
      face(
        [lower[i], lower[j], belt[j], belt[i]],
        tone(-.13),
        shade: tone(-.43),
      );
    }
    face(belt, tone(.35), curved: true, shade: body);
    final rear = suv ? l * .10 : l * .20,
        rt = suv ? l * .17 : l * .40,
        ft = l * .65,
        front = l * .80,
        roofW = w * (suv ? .39 : .31),
        baseW = w * .40;
    final rl = (rear, -baseW, h * .57),
        rr = (rear, baseW, h * .57),
        tl = (rt, -roofW, h),
        tr = (rt, roofW, h),
        fl = (ft, -roofW, h),
        fr = (ft, roofW, h),
        hl = (front, -baseW, h * .56),
        hr = (front, baseW, h * .56);
    face([rl, hl, fl, tl], glass, curved: true, shade: tone(-.40));
    face([hr, rr, tr, fr], glass, curved: true, shade: tone(-.40));
    face([hl, hr, fr, fl], glass, curved: true, shade: const Color(0xff6a7884));
    face([rr, rl, tl, tr], glass, curved: true, shade: const Color(0xff65717e));
    face(
      [tl, fl, fr, tr],
      suv ? tone(.30) : glass,
      curved: true,
      shade: suv ? body : const Color(0xff596977),
    );
    for (final side in [-1.0, 1.0]) {
      line(
        [
          (rear, side * baseW, h * .57),
          (rt, side * roofW, h),
          (ft, side * roofW, h),
          (front, side * baseW, h * .56),
        ],
        tone(.6),
        1.2,
      );
      line(
        [(l * .48, side * baseW, h * .55), (l * .48, side * roofW, h)],
        body,
        1.8,
      );
      face(
        [
          (l * .73, side * w * .43, h * .60),
          (l * .74, side * w * .57, h * .60),
          (l * .79, side * w * .56, h * .64),
          (l * .79, side * w * .42, h * .65),
        ],
        body,
        curved: true,
      );
      line(
        [(0, side * w * .24, h * .40), (.06, side * w * .43, h * .40)],
        const Color(0xff8f4c51),
        1.8,
      );
      if (suv) {
        line(
          [(.02, side * w * .39, h * .34), (.02, side * w * .39, h * .55)],
          const Color(0xff8f4c51),
          2.3,
        );
        line(
          [(rt, side * roofW, h + .035), (ft, side * roofW, h + .035)],
          tone(-.45),
          1.7,
        );
        line(
          [(.1, side * w * .46, .30), (l - .12, side * w * .44, .30)],
          tire,
          2,
        );
      }
    }
    if (suv) {
      box(.015, .12, w * .37, .28, .40, tire);
      face(
        [
          (l + .01, -w * .30, .47),
          (l + .01, w * .30, .47),
          (l + .01, w * .30, .72),
          (l + .01, -w * .30, .72),
        ],
        tire,
        curved: true,
      );
    }
    line([(.015, -w * .32, .24), (.015, w * .32, .24)], tone(-.6), 1.4);
    face(
      [
        (l * .81, -w * .31, h * .56),
        (l * .95, -w * .24, h * .55),
        (l * .95, w * .24, h * .55),
        (l * .81, w * .31, h * .56),
      ],
      tone(.55),
      curved: true,
      shade: body,
    );
  }

  void commercial(bool bus) {
    final l = bus ? 11.0 : 8.5, w = bus ? 2.6 : 2.5, h = bus ? 3.1 : 3.4;
    shadow(l, w);
    for (final side in [-1.0, 1.0]) {
      wheel(l * .18, side * w * .5, .48);
      wheel(l * .81, side * w * .5, .48);
      if (!bus) {
        wheel(l * .30, side * w * .5, .48);
      }
    }
    box(.05, l - .05, w * .45, .30, .65, tire);
    if (bus) {
      box(.04, l - .06, w * .48, .60, h, body);
      for (final side in [-1.0, 1.0]) {
        for (var i = 0; i < 8; i++) {
          final a = .5 + i * 1.2;
          face(
            [
              (a, side * w * .485, 1.5),
              (a + 1.02, side * w * .485, 1.5),
              (a + 1.02, side * w * .485, 2.75),
              (a, side * w * .485, 2.75),
            ],
            glass,
            curved: true,
            shade: const Color(0xff5d6e7c),
          );
        }
      }
      face(
        [
          (.025, -w * .40, 1.65),
          (.025, w * .40, 1.65),
          (.025, w * .40, 2.73),
          (.025, -w * .40, 2.73),
        ],
        glass,
        curved: true,
      );
      face(
        [
          (l - .03, -w * .41, 1.25),
          (l - .03, w * .41, 1.25),
          (l - .03, w * .41, 2.75),
          (l - .03, -w * .41, 2.75),
        ],
        glass,
        curved: true,
      );
      for (final side in [-1.0, 1.0]) {
        face(
          [
            (l - .85, side * w * .486, 1.35),
            (l - .12, side * w * .486, 1.35),
            (l - .12, side * w * .486, 2.77),
            (l - .85, side * w * .486, 2.77),
          ],
          glass,
          curved: true,
          shade: const Color(0xff72818c),
        );
      }
      box(l * .35, l * .64, w * .29, h, h + .12, tone(.4));
    } else {
      box(l * .76, l - .06, w * .45, .65, h * .76, tone(.15));
      for (final side in [-1.0, 1.0]) {
        face(
          [
            (l * .79, side * w * .455, 1.5),
            (l * .95, side * w * .455, 1.5),
            (l * .95, side * w * .455, 2.35),
            (l * .79, side * w * .455, 2.35),
          ],
          glass,
          curved: true,
        );
      }
      face(
        [
          (l - .03, -w * .39, 1.35),
          (l - .03, w * .39, 1.35),
          (l - .03, w * .39, 2.30),
          (l - .03, -w * .39, 2.30),
        ],
        glass,
        curved: true,
      );
      box(.04, l * .71, w * .49, .68, h, body);
      line([(.025, 0, .85), (.025, 0, h - .12)], tone(-.45), 1);
      line([(.025, -w * .43, .85), (.025, w * .43, .85)], tone(-.45), 1.2);
    }
    for (final side in [-1.0, 1.0]) {
      line(
        [(.015, side * w * .28, .8), (.015, side * w * .42, .8)],
        const Color(0xff914c52),
        2,
      );
    }
  }

  void motorcycle() {
    shadow(2.15, .78);
    wheel(.30, 0, .31);
    wheel(1.83, 0, .31);
    line(
      [(.3, 0, .31), (1.0, 0, .65), (1.48, 0, .30), (.3, 0, .31)],
      tone(-.35),
      4,
    );
    box(.78, 1.22, .20, .32, .65, tone(-.4));
    box(.45, 1.03, .23, .72, .83, tire);
    face(
      [
        (1.0, -.22, .70),
        (1.5, -.20, .82),
        (1.5, .20, .82),
        (1.0, .22, .70),
        (1.02, .15, 1.0),
        (1.40, .15, 1.0),
      ],
      body,
      curved: true,
    );
    line([(1.83, 0, .31), (1.55, 0, 1.02), (1.38, 0, 1.12)], tone(-.28), 4);
    line([(1.38, -.34, 1.12), (1.38, .34, 1.12)], tire, 3);
    box(.68, .96, .24, .85, .98, tone(.06));
    box(.48, 1.04, .27, .79, .84, tire);
    // Rider is connected to saddle, foot pegs and handlebar, not floating.
    line(
      [
        (.85, -.24, .38),
        (.85, -.30, .75),
        (.82, 0, 1.05),
        (.85, .30, .75),
        (.85, .24, .38),
      ],
      tone(-.35),
      5,
    );
    face(
      [(.75, -.23, .88), (.75, .23, .88), (.98, .23, 1.40), (.98, -.23, 1.40)],
      tone(-.10),
      curved: true,
      shade: tone(-.4),
    );
    line([(.98, -.22, 1.32), (1.38, -.30, 1.12)], body, 4);
    line([(.98, .22, 1.32), (1.38, .30, 1.12)], body, 4);
    sphere(1.02, 0, 1.54, .17, tone(-.50));
    line([(.10, -.12, .42), (.10, .12, .42)], const Color(0xff914c52), 2.2);
  }

  void sphere(double x, double y, double z, double r, Color color) {
    if (!flushing) {
      enqueue([(x, y, z)], () => sphere(x, y, z, r, color));
      return;
    }
    final a = project(x, y, z), b = project(x, y + r, z);
    if (a == null || b == null) return;
    c.drawCircle(
      a,
      (a - b).distance,
      p
        ..shader = null
        ..style = PaintingStyle.fill
        ..color = color,
    );
  }

  void person() {
    shadow(.6, .62);
    line(
      [
        (.18, -.22, .08),
        (.30, -.15, .55),
        (.3, 0, .87),
        (.48, .18, .48),
        (.58, .25, .08),
      ],
      tone(-.45),
      5,
    );
    face(
      [(.3, -.22, .76), (.3, .22, .76), (.3, .24, 1.37), (.3, -.24, 1.37)],
      body,
      curved: true,
      shade: tone(-.35),
    );
    line([(.3, -.22, 1.32), (.12, -.35, 1.0), (.12, -.38, .85)], body, 4);
    line([(.3, .22, 1.32), (.48, .34, 1.0), (.48, .38, .90)], body, 4);
    sphere(.3, 0, 1.61, .18, tone(-.2));
  }
}
