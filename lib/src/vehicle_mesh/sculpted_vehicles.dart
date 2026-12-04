import 'dart:math' as math;
import 'package:kovalink/src/vehicle_mesh/mesh_builder.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh.dart';

/// Original generic road cars, authored in metres; no external mesh or OEM design.
/// Separate body panels, cut wheel openings and curved greenhouse surfaces.
/// Internal frame: rear bumper x=0, +x forward, +y left, +z up.
abstract final class SculptedVehicles {
  static const paint = MeshMaterial(
    name: 'KL_BodyPaint',
    role: MeshRole.paint,
    baseColor: 0xFFE9ECEF,
    metallic: .35,
    roughness: .28,
  );
  static const glass = MeshMaterial(
    name: 'KL_Glass',
    role: MeshRole.glass,
    baseColor: 0xFF141B23,
    roughness: .06,
  );
  static const grille = MeshMaterial(
    name: 'KL_Grille_Decal',
    role: MeshRole.trim,
    baseColor: 0xFF20252B,
    roughness: .65,
  );
  static const intake = MeshMaterial(
    name: 'KL_Intake',
    role: MeshRole.trim,
    baseColor: 0xFF20252B,
    roughness: .6,
  );
  static const trim = MeshMaterial(
    name: 'KL_Trim',
    role: MeshRole.trim,
    baseColor: 0xFF20252B,
    roughness: .65,
  );
  static const rubber = MeshMaterial(
    name: 'KL_Tire',
    role: MeshRole.tire,
    baseColor: 0xFF222326,
    roughness: .92,
  );
  static const rim = MeshMaterial(
    name: 'KL_Rim',
    role: MeshRole.rim,
    baseColor: 0xFFC5CBD0,
    metallic: .85,
    roughness: .24,
  );
  static const darkMetal = MeshMaterial(
    name: 'KL_Hub',
    role: MeshRole.rim,
    baseColor: 0xFF545A60,
    metallic: .7,
    roughness: .42,
  );
  static const chrome = MeshMaterial(
    name: 'KL_Chrome_Decal',
    role: MeshRole.chrome,
    baseColor: 0xFFABB3BB,
    metallic: .9,
    roughness: .25,
  );
  static const seam = MeshMaterial(
    name: 'KL_Seam_Decal',
    role: MeshRole.trim,
    baseColor: 0xFF51575C,
    roughness: .7,
  );
  static const head = MeshMaterial(
    name: 'KL_Head',
    role: MeshRole.headlight,
    baseColor: 0xFFE5EEF4,
    emissive: 0xFF5A6168,
    roughness: .1,
  );
  static const tail = MeshMaterial(
    name: 'KL_Tail',
    role: MeshRole.tail,
    baseColor: 0xFF8E1424,
    emissive: 0xFF3A0006,
    roughness: .2,
  );
  static const brake = MeshMaterial(
    name: 'KL_Brake',
    role: MeshRole.brake,
    baseColor: 0xFFA0172A,
    roughness: .2,
  );
  static const left = MeshMaterial(
    name: 'KL_TurnLeft',
    role: MeshRole.turnLeft,
    baseColor: 0xFF6E3A22,
    roughness: .2,
  );
  static const right = MeshMaterial(
    name: 'KL_TurnRight',
    role: MeshRole.turnRight,
    baseColor: 0xFF6E3A22,
    roughness: .2,
  );
  static const reverse = MeshMaterial(
    name: 'KL_Reverse',
    role: MeshRole.reverse,
    baseColor: 0xFFB9BEC4,
    roughness: .15,
  );
  static const plate = MeshMaterial(
    name: 'KL_Plate',
    role: MeshRole.plate,
    baseColor: 0xFFF6F7F8,
    emissive: 0xFF3C3C3C,
    roughness: .5,
  );

  /// Matte unpainted moulding (SUV arch flares, roof rails); a thin layer
  /// above the body skin (`_Decal`: drawn after the paint under it).
  static const cladding = MeshMaterial(
    name: 'KL_Trim_Decal',
    role: MeshRole.trim,
    baseColor: 0xFF20252B,
    roughness: .65,
  );
  static const sunroof = MeshMaterial(
    name: 'KL_Sunroof_Decal',
    role: MeshRole.glass,
    baseColor: 0xFF10161C,
    roughness: .05,
  );

  static MeshBuilder build({required bool suv}) => _Car(suv).build();

  /// Painted front fascia skin before intake/lamp recesses (x, metres).
  /// Tests measure plate and cavity offsets against this exact surface.
  static double frontSkinX({
    required bool suv,
    required double y,
    required double z,
  }) => _Car(suv).bodyX(_Car.length, y, z);
}

class _Car {
  _Car(this.suv);
  final bool suv;
  final b = MeshBuilder();
  static const length = 4.60;
  double get width => suv ? .93 : .92;
  double get radius => suv ? .36 : .33;
  double get sill => suv ? .30 : .25;
  double get roof => suv ? 1.69 : 1.485;
  double get rearBase => suv ? .22 : .68;
  double get rearTop => suv ? .76 : 1.42;
  double get frontTop => suv ? 2.69 : 2.93;
  double get frontBase => suv ? 3.28 : 3.65;
  static const axles = [.95, 3.75];
  double get arch => radius + .045;
  double get archBottom => sill;
  double get roofWidth => suv ? .705 : .665;
  double mix(double a, double c, double t) => a + (c - a) * t;
  double clamp(double x) => x.clamp(0.0, 1.0);
  double smooth(double x) {
    final t = clamp(x);
    return t * t * (3 - 2 * t);
  }

  double curve(List<(double, double)> keys, double x) {
    for (var i = 0; i < keys.length - 1; i++) {
      if (x <= keys[i + 1].$1) {
        final a = keys[i], c = keys[i + 1];
        return mix(a.$2, c.$2, smooth((x - a.$1) / (c.$1 - a.$1)));
      }
    }
    return keys.last.$2;
  }

  // C1 cubic Hermite through (x, value, slope) keys: the fender line and nose
  // fall continuously instead of resting on flat smoothstep shelves.
  double hermite(List<(double, double, double)> keys, double x) {
    for (var i = 0; i < keys.length - 1; i++) {
      if (x <= keys[i + 1].$1) {
        final a = keys[i], c = keys[i + 1];
        final h = c.$1 - a.$1, s = clamp((x - a.$1) / h);
        final s2 = s * s, s3 = s2 * s;
        return (2 * s3 - 3 * s2 + 1) * a.$2 +
            (s3 - 2 * s2 + s) * h * a.$3 +
            (3 * s2 - 2 * s3) * c.$2 +
            (s3 - s2) * h * c.$3;
      }
    }
    return keys.last.$2;
  }

  double get frontStart => suv ? 2.85 : 2.9;

  // Rear and cabin keys are unchanged. Front: the sedan drops to a low nose
  // (0.655 m), the SUV keeps a tall, nearly level hood to a 0.955 m nose.
  double shoulder(double x) => x > frontStart
      ? hermite(
          suv
              ? const [
                  (2.85, 1.075, 0.0),
                  (3.45, 1.07, -.02),
                  (4.05, 1.045, -.07),
                  (4.40, 1.005, -.22),
                  (length, .955, -.33),
                ]
              : const [
                  (2.90, .98, 0.0),
                  (3.65, .925, -.12),
                  (4.05, .862, -.20),
                  (4.40, .762, -.42),
                  (length, .655, -.66),
                ],
          x,
        )
      : curve(
          suv
              ? [(0, 1.02), (.4, 1.075), (2.85, 1.075)]
              : [(0, .91), (.4, .965), (1.0, 1.005), (2.9, .98)],
          x,
        );
  double planWidth(double x) =>
      width *
      curve([
        (0, .87),
        (.25, .985),
        (.65, 1),
        (3.7, 1),
        (4.25, .975),
        (length, .87),
      ], x);
  double sideY(double x, double z) {
    final h = shoulder(x);
    final t = clamp((z - sill) / (h - sill));
    // Broad nearly vertical doors; shoulder roll and a restrained sill tuck.
    final cross = 1 - .20 * (t - .52) * (t - .52);
    return planWidth(x) * cross + flare(x, z);
  }

  // Wheel-arch volume: a raised lip at each opening fading over a ring.
  double get flareDepth => suv ? .040 : .018;
  double get flareWidth => suv ? .14 : .11;
  double archDistance(double x, double z) {
    var d = double.infinity;
    for (final axle in axles) {
      final dx = x - axle, dz = z - radius;
      d = math.min(d, math.sqrt(dx * dx + dz * dz) - arch);
    }
    return d;
  }

  double flare(double x, double z) =>
      flareDepth * (1 - smooth(archDistance(x, z) / flareWidth));

  double cut(double x) {
    var z = sill;
    for (final axle in axles) {
      final dx = x - axle;
      if (dx.abs() <= arch) {
        z = math.max(z, radius + math.sqrt(arch * arch - dx * dx));
      }
    }
    return z;
  }

  // Front ends: the fender rolls over a convex fillet (frontRoll high,
  // frontLedge wide) into a crowned hood (frontCrown) instead of a flat ledge.
  double get frontRoll => suv ? .045 : .040;
  double get frontCrown => suv ? .045 : .035;
  double get frontLedge => suv ? .070 : .075;
  double get frontRise => frontRoll + frontCrown;

  double cabinHeight(double x) {
    if (x < rearBase) return shoulder(x) + .032;
    if (x > frontBase) return shoulder(x) + frontRise;
    if (x < rearTop) {
      final t = (x - rearBase) / (rearTop - rearBase);
      return mix(shoulder(rearBase) + .032, roof - .035, t) +
          .025 * math.sin(t * math.pi);
    }
    if (x > frontTop) {
      final t = (x - frontTop) / (frontBase - frontTop);
      return mix(roof - .035, shoulder(frontBase) + frontRise, t) +
          .025 * math.sin(t * math.pi);
    }
    return roof -
        .035 +
        .035 * math.sin((x - rearTop) / (frontTop - rearTop) * math.pi);
  }

  double topWidth(double x) {
    if (x < rearBase) return sideY(x, shoulder(x)) - .06;
    if (x > frontBase) return sideY(x, shoulder(x)) - frontLedge;
    if (x < rearTop) {
      return mix(
        sideY(x, shoulder(x)) - .06,
        roofWidth,
        (x - rearBase) / (rearTop - rearBase),
      );
    }
    if (x > frontTop) {
      return mix(
        roofWidth,
        sideY(x, shoulder(x)) - frontLedge,
        (x - frontTop) / (frontBase - frontTop),
      );
    }
    return roofWidth +
        .012 * math.sin((x - rearTop) / (frontTop - rearTop) * math.pi);
  }

  P3 side(double x, double t, double sign) {
    final z = math.max(cut(x), mix(sill, shoulder(x), t));
    return P3(bodyX(x, sign * sideY(x, z), z), sign * sideY(x, z), z);
  }

  // Outward door-skin normal in physical x/z (includes flares and nose wrap).
  P3 skinNormal(double x, double z, double sign) {
    P3 point(double xx, double zz) {
      final y = sign * sideY(xx, zz);
      return P3(bodyX(xx, y, zz), y, zz);
    }

    const e = .00001;
    return (point(x + e, z) - point(x - e, z)).cross(
          point(x, z + e) - point(x, z - e),
        ) *
        -sign;
  }

  double cabinBlend(double x) =>
      math.min(clamp((x - rearBase) / .15), clamp((frontBase - x) / .15));

  double crown(double x) {
    final end = x > (rearBase + frontBase) / 2 ? frontCrown : .032;
    return end + (.055 - end) * cabinBlend(x);
  }

  // Front fender fillet weight: 0 along the side glass, 1 over the hood.
  double fillet(double x) => x > frontBase - .15 ? 1 - cabinBlend(x) : 0.0;

  P3 greenhouse(double x, double t, double sign) {
    final open = fillet(x);
    // Quarter-ellipse: leaves the door skin vertically, meets the hood level.
    final tz = mix(t, math.sin(t * math.pi / 2), open);
    final ty = mix(t, 1 - math.cos(t * math.pi / 2), open);
    final z = mix(shoulder(x), cabinHeight(x) - crown(x), tz);
    final y =
        mix(sideY(x, shoulder(x)), topWidth(x), ty) +
        .012 * math.sin(t * math.pi) * (1 - open);
    return P3(bodyX(x, sign * y, z), sign * y, z);
  }

  P3 upper(double x, double t) {
    final y = topWidth(x) * t;
    final high = cabinHeight(x);
    // Curved windshield, roof and deck, all crown continuously across width.
    final z = high - crown(x) * t * t;
    return P3(bodyX(x, y, z), y, z);
  }

  // The terminal body stations wrap around the grille instead of forming a
  // vertical rectangular slab. The deformation vanishes away from each end.
  // Plan sweep: flat centre, bumper ends pulled back. Profile tuck: the face
  // leans back above a body-specific nose point and the chin recedes below.
  double get noseZ => suv ? .64 : .46;
  double sweep(double y) {
    final l = (y / width) * (y / width);
    return (suv ? .27 : .23) * (.45 * l + .55 * l * l);
  }

  double tuckHigh(double z) {
    final d = math.max(0.0, z - noseZ) / (suv ? .40 : .32);
    final cap = suv ? .10 : .15;
    return cap * _tanh((suv ? .07 : .17) * d * d / cap);
  }

  double tuckLow(double z) {
    final d = math.max(0.0, noseZ - z) / (suv ? .34 : .18);
    final cap = suv ? .08 : .07;
    return cap * _tanh((suv ? .10 : .06) * d * d / cap);
  }

  static double _tanh(double v) {
    final e = math.exp(-2 * v);
    return (1 - e) / (1 + e);
  }

  double bodyX(double x, double y, double z) {
    // Sweep and chin start after the front wheel opening; the upper tuck may
    // start earlier because it acts above the arch crown.
    final front = smooth((x - 4.10) / (length - 4.10));
    final upperFront = smooth((x - 3.95) / (length - 3.95));
    final rear = smooth((.30 - x) / .30);
    final lateral = math.pow(y / width, 2).toDouble();
    return x -
        front * (sweep(y) + tuckLow(z)) -
        upperFront * tuckHigh(z) +
        rear * .07 * lateral;
  }

  void surface(
    P3 Function(double, double) f,
    List<double> us,
    List<double> vs,
    MeshMaterial Function(double, double) material,
    P3 outward, {
    P3 Function(P3)? normalAt,
    P3 Function(double, double)? paramNormal,
  }) {
    // Derivatives are confined to the current patch: no sampling through a
    // wheel-opening cusp, roof break, or collapsed spherical pole.
    P3 derivativeNormal(
      double u,
      double v,
      double loU,
      double hiU,
      double loV,
      double hiV,
    ) {
      final eu = math.min(.00001, (hiU - loU) * .1);
      final ev = math.min(.00001, (hiV - loV) * .1);
      return (f(math.min(u + eu, hiU), v) - f(math.max(u - eu, loU), v))
          .cross(f(u, math.min(v + ev, hiV)) - f(u, math.max(v - ev, loV)))
          .unit;
    }

    for (var i = 0; i < us.length - 1; i++) {
      for (var j = 0; j < vs.length - 1; j++) {
        final u = us[i], uu = us[i + 1], v = vs[j], vv = vs[j + 1];
        if (uu - u < 1e-8 || vv - v < 1e-8) continue;
        final uv = [(u, v), (uu, v), (uu, vv), (u, vv)];
        final points = [for (final q in uv) f(q.$1, q.$2)];
        final center = f((u + uu) / 2, (v + vv) / 2);
        final expected =
            paramNormal?.call((u + uu) / 2, (v + vv) / 2) ??
            normalAt?.call(center) ??
            outward;
        final centerN = derivativeNormal(
          (u + uu) / 2,
          (v + vv) / 2,
          u,
          uu,
          v,
          vv,
        );
        final polygonN =
            (points[1] - points[0]).cross(points[2] - points[0]) +
            (points[2] - points[0]).cross(points[3] - points[0]);
        final orientation =
            (paramNormal != null ? polygonN : centerN).dot(expected) < 0
            ? -1.0
            : 1.0;
        final normals = [
          for (var k = 0; k < 4; k++)
            paramNormal?.call(uv[k].$1, uv[k].$2).unit ??
                normalAt?.call(points[k]).unit ??
                derivativeNormal(uv[k].$1, uv[k].$2, u, uu, v, vv) *
                    orientation,
        ];
        // Emit individual triangles: orientation is patch-wide, never flipped
        // to conceal a folded cell. All three corner normals must agree. A
        // saddle cell (recess corner on a raked face) may use its other
        // diagonal, but only when that split passes the same checks.
        bool agrees(List<int> ids) {
          final face =
              (points[ids[1]] - points[ids[0]]).cross(
                points[ids[2]] - points[ids[0]],
              ) *
              orientation;
          if (face.length <= 1e-10) return true;
          return face.dot(expected) > 0 &&
              ids.every((k) => normals[k].dot(face) > 0);
        }

        final split =
            !(agrees(const [0, 1, 2]) && agrees(const [0, 2, 3])) &&
                agrees(const [0, 1, 3]) &&
                agrees(const [1, 2, 3])
            ? const [
                [0, 1, 3],
                [1, 2, 3],
              ]
            : const [
                [0, 1, 2],
                [0, 2, 3],
              ];
        for (final ids in split) {
          final face =
              (points[ids[1]] - points[ids[0]]).cross(
                points[ids[2]] - points[ids[0]],
              ) *
              orientation;
          if (face.length <= 1e-10) continue;
          if (face.dot(expected) <= 0) {
            throw StateError(
              'Folded surface cell at $u,$uu,$v orient=$orientation face=${face.x},${face.y},${face.z} expected=${expected.x},${expected.y},${expected.z}',
            );
          }
          final ns = [for (final k in ids) normals[k]];
          if (ns.any((n) => n.dot(face) <= 0)) {
            throw StateError('Surface derivative disagrees at $u,$v');
          }
          b.smoothQuad(
            [for (final k in ids) points[k]],
            ns,
            material((u + uu) / 2, (v + vv) / 2),
            face,
          );
        }
      }
    }
  }

  List<double> steps(double from, double to, int count) => [
    for (var i = 0; i <= count; i++) mix(from, to, i / count),
  ];
  MeshBuilder build() {
    final xs = <double>{
      // Base body stations (key, arch and nose stations are added below).
      // Chosen so the automatic LOD1/LOD2 of both cars stay inside the
      // 12-car scene budget and keep the far silhouette height.
      ...steps(0, length, suv ? 16 : 18),
      rearBase,
      rearTop,
      frontTop,
      frontBase,
      1.16,
      1.82,
      1.94,
      2.00,
      2.12,
      2.21,
      2.33,
      2.76,
      2.84,
      // Rounded nose: denser stations where the fender line and tuck fall.
      4.25,
      4.40,
      4.52,
    };
    for (final axle in axles) {
      // Exact cut edge at sill. Angle samples avoid polygonal fender corners.
      final lower = math.asin((sill - radius) / arch);
      for (var i = 0; i <= 20; i++) {
        final a = mix(lower, math.pi - lower, i / 20);
        xs.add(axle + arch * math.cos(a));
      }
      xs.add(axle - arch);
      xs.add(axle + arch);
    }
    final sorted = xs.where((x) => x >= 0 && x <= length).toList()..sort();
    final stations = <double>[];
    for (final x in sorted) {
      if (stations.isEmpty || x - stations.last > .004) stations.add(x);
    }
    // Stations must stay ordered after the nose deformation (no folded skin).
    for (final sign in [-1.0, 1.0]) {
      for (final t in steps(0, 1, 12)) {
        for (final f in [
          (double x) => side(x, t, sign),
          (double x) => greenhouse(x, t, sign),
          (double x) => upper(x, sign * t),
        ]) {
          for (var i = 0; i < stations.length - 1; i++) {
            if (f(stations[i + 1]).x <= f(stations[i]).x) {
              throw StateError('Folded body station at ${stations[i]} t=$t');
            }
          }
        }
      }
    }
    for (final sign in [-1.0, 1.0]) {
      surface(
        (x, t) => side(x, t, sign),
        stations,
        steps(0, 1, 6),
        (x, t) =>
            suv && t < .12 ? SculptedVehicles.trim : SculptedVehicles.paint,
        P3(0, sign, 0),
        // Differentiate in physical x/z, not the singular wheel-cut t.
        paramNormal: (x, t) =>
            skinNormal(x, math.max(cut(x), mix(sill, shoulder(x), t)), sign),
      );
      surface((x, t) => greenhouse(x, t, sign), stations, steps(0, 1, 3), (
        x,
        t,
      ) {
        final hasWindow = x > (suv ? .66 : 1.16) && x < frontTop - .09;
        final pillar = x > (suv ? 1.94 : 2.21) && x < (suv ? 2.12 : 2.33);
        final quarterPillar = suv && x > 1.06 && x < 1.16;
        if (hasWindow && t > .10 && t < .90) {
          return pillar || quarterPillar
              ? SculptedVehicles.trim
              : SculptedVehicles.glass;
        }
        return SculptedVehicles.paint;
      }, P3(0, sign, .2));
    }
    surface(upper, stations, steps(-1, 1, 8), (x, t) {
      final rear = x > rearBase + .07 && x < rearTop - .07;
      final front = x > frontTop + .06 && x < frontBase - .06;
      if ((rear || front) && t.abs() < .87) return SculptedVehicles.glass;
      if (suv && x > 1.25 && x < 2.60 && t.abs() < .65) {
        return SculptedVehicles.sunroof;
      }
      return SculptedVehicles.paint;
    }, const P3(0, 0, 1));
    // Bumper faces curve across width, with shoulder-level shutlines above.
    for (final front in [false, true]) {
      final x = front ? length : 0.0;
      final direction = front ? 1.0 : -1.0;
      if (front) {
        frontBumper();
      } else {
        surface(
          (u, v) {
            final z = mix(sill, shoulder(x), u);
            final y = sideY(x, z) * v;
            return P3(bodyX(x, y, z), y, z);
          },
          steps(0, 1, 4),
          steps(-1, 1, 16),
          (u, v) => SculptedVehicles.paint,
          P3(direction, 0, 0),
          normalAt: (p) {
            const e = .00001;
            final dy =
                (bodyX(x, p.y + e, p.z) - bodyX(x, p.y - e, p.z)) / (2 * e);
            final dz =
                (bodyX(x, p.y, p.z + e) - bodyX(x, p.y, p.z - e)) / (2 * e);
            return P3(direction, -direction * dy, -direction * dz);
          },
        );
      }
      // Narrow crowned deck closes the end; not a rectangular roof cap.
      P3 endNormal(P3 p) {
        const e = .00001;
        final dy = (bodyX(x, p.y + e, p.z) - bodyX(x, p.y - e, p.z)) / (2 * e);
        final dz = (bodyX(x, p.y, p.z + e) - bodyX(x, p.y, p.z - e)) / (2 * e);
        return P3(direction, -direction * dy, -direction * dz);
      }

      surface(
        (u, v) {
          final p = upper(x, v);
          final y = p.y;
          final z = mix(shoulder(x), p.z, u);
          return P3(bodyX(x, y, z), y, z);
        },
        steps(0, 1, 2),
        steps(-1, 1, 8),
        (u, v) => SculptedVehicles.paint,
        P3(direction, 0, 0),
        normalAt: endNormal,
      );
      if (fillet(x) > 0) {
        // Close the end of each raised fender fillet down to the bumper top.
        for (final sign in [-1.0, 1.0]) {
          P3 curtain(double u, double t) {
            final g = greenhouse(x, t, sign);
            final z = mix(shoulder(x), g.z, u);
            return P3(bodyX(x, g.y, z), g.y, z);
          }

          surface(
            curtain,
            steps(0, 1, 1),
            steps(0, 1, 3),
            (u, v) => SculptedVehicles.paint,
            P3(direction, 0, 0),
            // Orientation from the real polygon: the first cell is a wedge.
            paramNormal: (u, t) => endNormal(curtain(u, t)),
          );
        }
      }
    }
    b.box(
      P3(.25, -.63, .22),
      const P3(4.35, .63, .25),
      SculptedVehicles.trim,
      bottom: true,
    );
    arches();
    wheels();
    fascia();
    panels();
    mirrors();
    if (suv) roofRails();
    return b;
  }

  // SUV: two low black roof rails resting on the crowned roof, inside the
  // nominal height (top stays below the roof centre line).
  void roofRails() {
    b.part('Body');
    final xs = steps(.95, 2.55, 8);
    P3 roofAt(double x, double t, double lift) {
      final y = topWidth(x) * t;
      final z = cabinHeight(x) - crown(x) * t * t + lift;
      return P3(bodyX(x, y, z), y, z);
    }

    for (final sign in [-1.0, 1.0]) {
      const tIn = .80, tOut = .88, height = .026;
      P3 at(double x, double t, bool top) {
        final base = roofAt(x, t, -.004);
        final topZ = roofAt(x, tIn, height).z;
        return P3(base.x, sign * base.y, top ? topZ : base.z);
      }

      for (var i = 0; i < xs.length - 1; i++) {
        final a = xs[i], c = xs[i + 1];
        b.poly(
          [
            at(a, tIn, true),
            at(c, tIn, true),
            at(c, tOut, true),
            at(a, tOut, true),
          ],
          SculptedVehicles.cladding,
          const P3(0, 0, 1),
        );
        b.poly(
          [
            at(a, tOut, false),
            at(c, tOut, false),
            at(c, tOut, true),
            at(a, tOut, true),
          ],
          SculptedVehicles.cladding,
          P3(0, sign, .3),
        );
        b.poly(
          [
            at(a, tIn, false),
            at(c, tIn, false),
            at(c, tIn, true),
            at(a, tIn, true),
          ],
          SculptedVehicles.cladding,
          P3(0, -sign, .3),
        );
      }
      for (final (x, d) in [(xs.first, -1.0), (xs.last, 1.0)]) {
        b.poly(
          [
            at(x, tIn, false),
            at(x, tOut, false),
            at(x, tOut, true),
            at(x, tIn, true),
          ],
          SculptedVehicles.cladding,
          P3(d, 0, .2),
        );
      }
    }
  }

  void arches() {
    for (final axle in axles) {
      for (final sign in [-1.0, 1.0]) {
        final lo = math.asin((sill - radius) / arch);
        for (var i = 0; i < 20; i++) {
          final a = mix(lo, math.pi - lo, i / 20),
              c = mix(lo, math.pi - lo, (i + 1) / 20);
          P3 p(double angle, double r, double inset) {
            final x = axle + r * math.cos(angle),
                z = radius + r * math.sin(angle);
            final y = sign * (sideY(x, z) - inset);
            return P3(bodyX(x, y, z), y, z);
          }

          final mid = (a + c) / 2;
          b.poly(
            [
              p(a, arch, .018),
              p(c, arch, .018),
              p(c, arch, .09),
              p(a, arch, .09),
            ],
            SculptedVehicles.trim,
            P3(-math.cos(mid), 0, -math.sin(mid)),
          );
        }
        if (suv) {
          // Smooth black cladding arc over the raised flare (not cell steps).
          (double, double) at(double s, double r) {
            final start = math.asin(((sill - radius) / r).clamp(-1.0, 1.0));
            final a = mix(start, math.pi - start, s);
            return (axle + r * math.cos(a), radius + r * math.sin(a));
          }

          // Stands 14 mm proud so the faceted body skin under the flare
          // never pierces it (a real bolt-on moulding has that thickness).
          P3 clad(double s, double r) {
            final (x, z) = at(s, r);
            final y = sign * (sideY(x, z) + .014);
            return P3(bodyX(x, y, z), y, z);
          }

          surface(
            clad,
            steps(0, 1, 16),
            [arch, arch + flareWidth * .66],
            (s, r) => SculptedVehicles.cladding,
            P3(0, sign, 0),
            paramNormal: (s, r) {
              final (x, z) = at(s, r);
              return skinNormal(x, z, sign);
            },
          );
        }
      }
    }
  }

  void wheels() {
    const n = 20;
    for (final (index, axle) in axles.indexed) {
      for (final sign in [-1.0, 1.0]) {
        b.part('Wheel_${index == 0 ? 'R' : 'F'}${sign > 0 ? 'L' : 'R'}');
        final outside = width - .060;
        final inside = outside - .225;
        P3 p(double r, double y, double a) =>
            P3(axle + r * math.cos(a), sign * y, radius + r * math.sin(a));
        final profiles = [
          (radius * .72, inside),
          (radius * .94, inside + .006),
          (radius, inside + .04),
          (radius, outside - .045),
          (radius * .96, outside - .008),
          (radius * .74, outside + .006),
        ];
        for (var j = 0; j < profiles.length - 1; j++) {
          final a = profiles[j], c = profiles[j + 1];
          surface(
            (u, v) {
              final r = mix(a.$1, c.$1, v), y = mix(a.$2, c.$2, v);
              return p(r, y, u);
            },
            steps(0, math.pi * 2, n),
            [0, 1],
            (u, v) => SculptedVehicles.rubber,
            P3(0, j < 2 ? -sign : sign, 0),
            normalAt: (point) {
              final radial = P3(point.x - axle, 0, point.z - radius).unit;
              return radial * (c.$2 - a.$2) + P3(0, -sign * (c.$1 - a.$1), 0);
            },
          );
        }
        // Continuous rim barrel + bead. Open spaces really reveal the brake disc.
        final rimR = radius * .735;
        for (var i = 0; i < n; i++) {
          final a = i * math.pi * 2 / n, c = (i + 1) * math.pi * 2 / n;
          void ring(double r0, double r1, double y, MeshMaterial m) => b.poly(
            [p(r0, y, a), p(r0, y, c), p(r1, y, c), p(r1, y, a)],
            m,
            P3(0, sign, 0),
          );
          ring(rimR, rimR - .018, outside + .008, SculptedVehicles.rim);
          ring(
            rimR - .018,
            rimR - .026,
            outside - .003,
            SculptedVehicles.darkMetal,
          );
          ring(radius * .59, .045, outside - .037, SculptedVehicles.darkMetal);
          b.poly(
            [
              p(rimR - .018, outside + .008, a),
              p(rimR - .018, outside + .008, c),
              p(rimR - .018, outside - .065, c),
              p(rimR - .018, outside - .065, a),
            ],
            SculptedVehicles.darkMetal,
            P3(-math.cos(a), 0, -math.sin(a)),
          );
          b.poly(
            [
              p(.07, outside + .012, a),
              p(.07, outside + .012, c),
              P3(axle, sign * (outside + .012), radius),
            ],
            SculptedVehicles.rim,
            P3(0, sign, 0),
          );
        }
        for (var k = 0; k < 5; k++) {
          final a = k * math.pi * 2 / 5;
          for (final split in [-1.0, 1.0]) {
            final aa = a + split * .075;
            b.poly(
              [
                p(.065, outside + .013, aa - .13),
                p(rimR - .02, outside + .008, aa + split * .07 - .055),
                p(rimR - .02, outside + .008, aa + split * .07 + .055),
                p(.065, outside + .013, aa + .13),
              ],
              SculptedVehicles.rim,
              P3(0, sign, 0),
            );
            b.poly(
              [
                p(.065, outside + .013, aa + .13),
                p(rimR - .02, outside + .008, aa + split * .07 + .055),
                p(rimR - .02, outside - .012, aa + split * .07 + .055),
                p(.065, outside - .012, aa + .13),
              ],
              SculptedVehicles.darkMetal,
              P3(0, sign, 0),
            );
          }
          final bolt = p(.043, outside + .015, a);
          disc(bolt, .008, sign, SculptedVehicles.darkMetal, 8);
        }
      }
    }
    b.part('Body');
  }

  void disc(
    P3 center,
    double r,
    double sign,
    MeshMaterial material,
    int count,
  ) {
    b.poly(
      [
        for (var i = 0; i < count; i++)
          P3(
            center.x + r * math.cos(i * math.pi * 2 / count),
            center.y,
            center.z + r * math.sin(i * math.pi * 2 / count),
          ),
      ],
      material,
      P3(0, sign, 0),
    );
  }

  P3 fasciaPoint(bool front, double y, double z, double depth) =>
      P3(bodyX(front ? length : 0, y, z) + (front ? depth : -depth), y, z);

  void face(
    bool front,
    List<(double, double)> yz,
    MeshMaterial mat, {
    double depth = .006,
  }) {
    final sign = front ? 1.0 : -1.0;
    final detail = !mat.drawsOnTop
        ? MeshMaterial(
            name: '${mat.name}_Decal',
            role: mat.role,
            baseColor: mat.baseColor,
            metallic: mat.metallic,
            roughness: mat.roughness,
          )
        : mat;
    if (mat.role == MeshRole.trim &&
        yz.length == 4 &&
        yz[0].$1 < -.25 &&
        yz[1].$1 > .25) {
      final pz = front ? sill + .15 : sill + .32;
      if (yz[0].$2 < pz + .105 && yz[2].$2 > pz) {
        final bottom = yz[0].$2, top = yz[2].$2;
        final xs = [yz[0].$1, -.25, .25, yz[1].$1];
        final zs = [bottom, pz, pz + .105, top]..sort();
        for (var i = 0; i < 3; i++) {
          for (var j = 0; j < 3; j++) {
            final mid = (zs[j] + zs[j + 1]) / 2;
            if (i == 1 && mid > pz && mid < pz + .105) continue;
            if (zs[j] < bottom || zs[j + 1] > top) continue;
            b.poly(
              [
                fasciaPoint(front, xs[i], zs[j], depth),
                fasciaPoint(front, xs[i + 1], zs[j], depth),
                fasciaPoint(front, xs[i + 1], zs[j + 1], depth),
                fasciaPoint(front, xs[i], zs[j + 1], depth),
              ],
              detail,
              P3(sign, 0, 0),
            );
          }
        }
        return;
      }
    }
    b.poly(
      [for (final (y, z) in yz) fasciaPoint(front, y, z, depth)],
      detail,
      P3(sign, 0, 0),
    );
    if (mat.role == MeshRole.headlight ||
        mat.role == MeshRole.brake ||
        mat.role == MeshRole.turnLeft ||
        mat.role == MeshRole.turnRight) {
      for (var i = 0; i < yz.length; i++) {
        final a = yz[i], c = yz[(i + 1) % yz.length];
        b.poly(
          [
            fasciaPoint(front, a.$1, a.$2, .010),
            fasciaPoint(front, c.$1, c.$2, .010),
            fasciaPoint(front, c.$1, c.$2, depth),
            fasciaPoint(front, a.$1, a.$2, depth),
          ],
          SculptedVehicles.darkMetal,
          P3(0, (a.$1 + c.$1) / 2, (a.$2 + c.$2) / 2 - .75),
        );
      }
    }
  }

  double get grilleBottom => sill + .055;
  double get grilleTop => suv ? .78 : .465;
  double get grilleHalf => suv ? .34 : .48;
  double get lampLow => shoulder(length) - (suv ? .20 : .14);
  double get lampHigh => shoulder(length) - .055;
  double recess(double y, double z) {
    final ay = y.abs();
    double pocket(
      double loY,
      double hiY,
      double loZ,
      double hiZ,
      double depth,
    ) {
      final across = math.min(
        smooth((ay - loY) / .035),
        smooth((hiY - ay) / .035),
      );
      final vertical = math.min(
        smooth((z - loZ) / .035),
        smooth((hiZ - z) / .035),
      );
      return depth * across * vertical;
    }

    final grille = pocket(
      -.04,
      grilleHalf,
      grilleBottom,
      grilleTop,
      suv ? .115 : .095,
    );
    final lamp = pocket(.40, .735, lampLow, lampHigh, .065);
    // Sedan: dark upper grille between the headlamps, above the low intake.
    final upper = suv
        ? 0.0
        : pocket(-.04, .335, lampLow - .01, lampHigh - .015, .05);
    return math.max(grille, math.max(lamp, upper));
  }

  P3 frontSkin(double y, double z) =>
      P3(bodyX(length, y, z) - recess(y, z), y, z);

  void frontBumper() {
    final zs = <double>{
      sill,
      grilleBottom,
      grilleBottom + .035,
      grilleTop - .035,
      grilleTop,
      lampLow,
      lampLow + .035,
      lampHigh - .035,
      lampHigh,
      shoulder(length),
      // Curved nose profile rows, kept off the recess wall bands.
      ...suv
          ? const [.52, .66]
          : [.385, .628, lampLow - .01, lampLow + .025, lampHigh - .05],
    }.toList()..sort();
    final ys = <double>{
      -1,
      1,
      0,
      for (final sign in [-1.0, 1.0]) ...[
        sign * grilleHalf,
        sign * (grilleHalf - .035),
        sign * .40,
        sign * .435,
        sign * .700,
        sign * .735,
        if (!suv) ...[sign * .30, sign * .335],
      ],
    }.toList()..sort();
    double lateral(double z, double v) => v.abs() <= .735
        ? v
        : v.sign * (.735 + (v.abs() - .735) / .265 * (sideY(length, z) - .735));
    surface((z, v) => frontSkin(lateral(z, v), z), zs, ys, (z, v) {
      final y = lateral(z, v);
      if (recess(y, z) > .045) return SculptedVehicles.intake;
      if (z < sill + .045) return SculptedVehicles.trim;
      return SculptedVehicles.paint;
    }, const P3(1, 0, 0));
    // One swept lamp unit per side follows the corner wrap, set into the
    // pocket at 60% of its local depth (never proud of the painted skin).
    P3 inPocket(double y, double z) =>
        frontSkin(y, z) + P3(.4 * recess(y, z), 0, 0);
    for (final sign in [-1.0, 1.0]) {
      final suffix = sign > 0 ? 'L' : 'R';
      final mid = (lampLow + lampHigh) / 2;
      final y0 = suv ? .42 : .43, y1 = .725;
      double zc(double s) => mid + (suv ? 0 : .012) * s;
      double half(double s) => suv ? mix(.045, .040, s) : mix(.028, .022, s);
      b.part('Head_$suffix');
      const n = 6;
      for (var i = 0; i < n; i++) {
        final s0 = i / n, s1 = (i + 1) / n;
        final ya = sign * mix(y0, y1, s0), yc = sign * mix(y0, y1, s1);
        b.poly(
          [
            inPocket(ya, zc(s0) - half(s0)),
            inPocket(yc, zc(s1) - half(s1)),
            inPocket(yc, zc(s1) + half(s1)),
            inPocket(ya, zc(s0) + half(s0)),
          ],
          SculptedVehicles.head,
          P3(1, sign * .6 * s1, 0),
        );
      }
      // Amber indicator strip under the outer end of the lamp.
      b.part('Turn_F$suffix');
      for (var i = 0; i < 2; i++) {
        final ya = sign * mix(.60, .72, i / 2),
            yc = sign * mix(.60, .72, (i + 1) / 2);
        b.poly(
          [
            inPocket(ya, lampLow + .008),
            inPocket(yc, lampLow + .008),
            inPocket(yc, lampLow + .022),
            inPocket(ya, lampLow + .022),
          ],
          sign > 0 ? SculptedVehicles.left : SculptedVehicles.right,
          P3(1, sign * .6, 0),
        );
      }
    }
    b.part('Body');
    // Recessed grille ribs carry depth and cast occluding edge geometry.
    for (var i = -3; i <= 3; i++) {
      if (i.abs() < 3) continue;
      final y = i * (grilleHalf - .06) / 3;
      final z = (grilleBottom + grilleTop) / 2;
      final x = frontSkin(y, z).x;
      b.box(
        P3(x, y - .009, grilleBottom + .045),
        P3(x + .018, y + .009, grilleTop - .045),
        SculptedVehicles.darkMetal,
        bottom: true,
      );
    }
  }

  void fascia() {
    for (final front in [false, true]) {
      final top = shoulder(front ? length : 0);
      final z = top - (front ? .16 : .18);
      for (final s in front ? <double>[] : [-1.0, 1.0]) {
        final suffix = s > 0 ? 'L' : 'R';
        // Sculpted polygon housing and inset light guide, not a flat white box.
        final y0 = front ? .38 : .43, y1 = width * .83;
        face(
          front,
          [
            (s * y0, z - .025),
            (s * y1, z - .06),
            (s * (y1 + .01), z + .055),
            (s * (y0 + .035), z + .075),
          ],
          SculptedVehicles.trim,
          depth: .01,
        );
        b.part(front ? 'Head_$suffix' : 'Brake_$suffix');
        face(
          front,
          [
            (s * (y0 + .035), z + .020),
            (s * (y1 - .025), z - .005),
            (s * (y1 - .025), z + .026),
            (s * (y0 + .045), z + .050),
          ],
          front ? SculptedVehicles.head : SculptedVehicles.brake,
          depth: .026,
        );
        b.part('Turn_${front ? 'F' : 'R'}$suffix');
        face(
          front,
          [
            (s * (y1 - .11), z - .048),
            (s * (y1 - .025), z - .054),
            (s * (y1 - .025), z - .015),
            (s * (y1 - .11), z - .010),
          ],
          s > 0 ? SculptedVehicles.left : SculptedVehicles.right,
          depth: .032,
        );
        if (!front) {
          b.part('Reverse_$suffix');
          face(
            false,
            [
              (s * .50, z - .025),
              (s * .57, z - .025),
              (s * .57, z - .007),
              (s * .50, z - .007),
            ],
            SculptedVehicles.reverse,
            depth: .032,
          );
        }
      }
      b.part('Body');
      if (!front) {
        b.part('Tail');
        face(
          false,
          [
            (-.43, z + .028),
            (.43, z + .028),
            (.43, z + .042),
            (-.43, z + .042),
          ],
          SculptedVehicles.tail,
          depth: .010,
        );
        b.part('Body');
      }
      final pz = front ? sill + .15 : sill + .32;
      face(
        front,
        [
          (-.265, pz - .008),
          (.265, pz - .008),
          (.265, pz + .118),
          (-.265, pz + .118),
        ],
        SculptedVehicles.trim,
        depth: .018,
      );
      face(
        front,
        [(-.25, pz), (.25, pz), (.25, pz + .105), (-.25, pz + .105)],
        SculptedVehicles.plate,
        depth: .023,
      );
    }
    b.part('Brake_C');
    final x = rearTop - .10;
    b.poly(
      [
        upper(x, -.30) + const P3(-.003, 0, .006),
        upper(x, .30) + const P3(-.003, 0, .006),
        upper(x + .025, .30) + const P3(-.003, 0, .006),
        upper(x + .025, -.30) + const P3(-.003, 0, .006),
      ],
      SculptedVehicles.brake,
      const P3(-1, 0, 1),
    );
    b.part('Body');
  }

  void ribbon(List<P3> points, double half, MeshMaterial mat, P3 normal) {
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i], c = points[i + 1];
      final across = (c - a).cross(normal).unit * half;
      b.poly([a - across, c - across, c + across, a + across], mat, normal);
    }
  }

  void panels() {
    for (final sign in [-1.0, 1.0]) {
      P3 p(double x, double z) {
        final y = sign * (sideY(x, z) + .0035);
        return P3(bodyX(x, y, z), y, z);
      }

      final split = suv ? 2.03 : 2.27;
      // Door outlines follow actual skin. Narrow 3mm seams, flush 15cm handles.
      for (final x in [1.27, split, 3.11]) {
        final bottom = math.max(cut(x) + .025, sill + .06),
            top = shoulder(x) - .03;
        ribbon(
          [for (var i = 0; i <= 10; i++) p(x, mix(bottom, top, i / 10))],
          .0015,
          SculptedVehicles.seam,
          P3(0, sign, 0),
        );
      }
      for (final x in [1.46, split + .18]) {
        final z = shoulder(x) - .12;
        ribbon(
          [p(x, z), p(x + .15, z + .001)],
          .012,
          SculptedVehicles.chrome,
          P3(0, sign, 0),
        );
      }
      ribbon(
        [for (var i = 0; i <= 30; i++) p(mix(1.32, 3.15, i / 30), sill + .07)],
        .005,
        SculptedVehicles.chrome,
        P3(0, sign, 0),
      );
      // Window belt strip and painted roof frame are attached to the same surface.
      ribbon(
        [
          for (var i = 0; i <= 50; i++)
            greenhouse(mix(rearBase + .12, frontTop, i / 50), .08, sign) +
                P3(0, sign * .003, 0),
        ],
        .006,
        SculptedVehicles.chrome,
        P3(0, sign, 0),
      );
    }
    // Hood character creases and shut line follow the upper surface.
    for (final sign in [-1.0, 1.0]) {
      ribbon(
        [
          for (var i = 0; i <= 20; i++)
            upper(mix(frontBase + .03, length - .10, i / 20), sign * .72) +
                const P3(0, 0, .002),
        ],
        .0017,
        SculptedVehicles.seam,
        const P3(0, 0, 1),
      );
    }
  }

  void mirrors() {
    for (final sign in [-1.0, 1.0]) {
      final x = frontBase - .20, z = shoulder(x) + .14;
      // Closed tapered stalk: the old single sheet vanished edge-on.
      final rootY = sign * (topWidth(x) - .025);
      final outerY = sign * (width + .035);
      b.box(
        P3(x - .075, math.min(rootY, outerY), z - .055),
        P3(x + .012, math.max(rootY, outerY), z + .020),
        SculptedVehicles.trim,
        bottom: true,
      );
      final cy = sign * (width + .055);
      surface(
        (u, v) => P3(
          x + .135 * math.cos(u) * math.sin(v),
          cy + sign * .105 * math.sin(u) * math.sin(v),
          z + .058 * math.cos(v),
        ),
        steps(0, 2 * math.pi, 12),
        steps(0, math.pi, 5),
        (u, v) => v > 2.1 ? SculptedVehicles.trim : SculptedVehicles.paint,
        P3(0, sign, 0),
        normalAt: (p) => P3(
          (p.x - x) / (.135 * .135),
          (p.y - cy) / (.105 * .105),
          (p.z - z) / (.058 * .058),
        ),
      );
      b.poly(
        [
          P3(x - .112, cy - sign * .065, z - .025),
          P3(x - .112, cy + sign * .065, z - .025),
          P3(x - .112, cy + sign * .065, z + .025),
          P3(x - .112, cy - sign * .065, z + .025),
        ],
        SculptedVehicles.darkMetal,
        const P3(-1, 0, 0),
      );
    }
  }
}
