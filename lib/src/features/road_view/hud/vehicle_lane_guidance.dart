import 'package:kovalink/src/models/vehicle_model_manifest.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/lane_guidance_strip.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';

/// Screen-space navigation badge, never painted on the road or attached to a
/// lane. Uses the renderer's camera and normalized physical model envelope.
class VehicleLaneGuidance extends StatelessWidget {
  const VehicleLaneGuidance({
    required this.scene,
    required this.ego,
    required this.layout,
    super.key,
  });
  final RoadScene scene;
  final Rect ego;
  final HudLayout layout;
  static bool visible(RoadScene scene) =>
      scene.navigation?.source == NavigationSource.carrotV2 &&
      scene.laneGuidance.isNotEmpty;

  /// Eight bounding-box corners, not mesh rendering or a paint callback.
  /// CPU applies roll + cover zoom; GPU roll omits cover zoom. Union both
  /// envelopes to stay clear during GPU verification / software fallback.
  static Rect? projectEgo(
    DirectorFrame frame,
    Size size,
    EgoVehicleProfile vehicle, {
    VehicleDimensions? fittedDimensions,
  }) {
    if (size.isEmpty || frame.showroom != 0) return null;
    final d = fittedDimensions ?? vehicle.dimensions;
    final camera = frame.camera;
    final pivot = camera is PerspectiveCamera
        ? camera.center
        : Offset(size.width / 2, size.height / 2);
    final roll = frame.rollRadians;
    final c = math.cos(roll), s = math.sin(roll);
    final zoom =
        1 +
        math.sin(roll.abs()) *
            (size.width + size.height) /
            math.min(size.width, size.height) *
            .5;
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (var ix = 0; ix < 2; ix++) {
      for (var iy = 0; iy < 2; iy++) {
        for (var iz = 0; iz < 2; iz++) {
          final point = camera.project(
            V3(
              ix == 0 ? -d.length : 0,
              (iy == 0 ? -1 : 1) * d.width / 2,
              iz * d.height,
            ),
          );
          if (point == null) return null;
          final dx = point.offset.dx - pivot.dx;
          final dy = point.offset.dy - pivot.dy;
          for (var path = 0; path < 2; path++) {
            final k = path == 0 ? 1.0 : zoom;
            final x = pivot.dx + (dx * c - dy * s) * k;
            final y = pivot.dy + (dx * s + dy * c) * k;
            left = math.min(left, x);
            top = math.min(top, y);
            right = math.max(right, x);
            bottom = math.max(bottom, y);
          }
        }
      }
    }
    final bounds = Rect.fromLTRB(left, top, right, bottom);
    return bounds.isFinite && !bounds.isEmpty ? bounds : null;
  }

  /// Keep navigation separate from the vehicle, safe area and bottom actions.
  /// If the whole labeled badge cannot fit, omit it rather than clip arrows,
  /// shift it over the vehicle, or silently shrink the original UI/model.
  static Rect? placement(Rect ego, HudLayout layout, int lanes, double scale) {
    if (lanes < 1 || !ego.isFinite || ego.isEmpty) return null;
    final size = layout.size;
    if (size.width < 200) return null;
    final floor =
        size.height -
        layout.bottomInset -
        (layout.bottomControlsReserved ? 0 : HudLayout.buttonsClear);
    const fullHeight = 46.0;
    final compact = ego.bottom + 4 + fullHeight > floor;
    final height = compact ? 30.0 : fullHeight;
    final width = math
        .max(compact ? 228.0 : 212.0, lanes * 46.0 + (compact ? 44 : 12))
        .clamp(164.0, math.min(300.0, size.width - 36))
        .toDouble();
    if (lanes * 40 + (compact ? 44 : 12) > width) return null;
    // Wide/tall viewports have a separate navigation rail. Use it rather
    // than placing guidance on the ego shadow or the ego-side warning band.
    // Keep small/low-height phone layout unchanged.
    if (size.width >= 680 && size.height >= 520 && !layout.lowHeightRail) {
      final rail = Rect.fromLTWH(
        size.width - 18 - width,
        math.max(
          layout.navigationArea.top,
          layout.supportTop + 38 + HudLayout.gap,
        ),
        width,
        fullHeight,
      );
      if (rail.bottom <= floor &&
          !rail.overlaps(ego.inflate(16)) &&
          !rail.overlaps(layout.signalRow) &&
          rail.top >= 0) {
        return rail;
      }
    }
    // Prefer 4px separation; use 2px only when the complete 30px badge
    // then fits. The projected envelope is conservative, not the silhouette.
    final gap = (ego.bottom + 4).ceilToDouble() + height <= floor ? 4.0 : 2.0;
    var rect = Rect.fromLTWH(
      (ego.center.dx - width / 2).clamp(18.0, size.width - width - 18),
      (ego.bottom + gap).ceilToDouble(),
      width,
      height.ceilToDouble(),
    );

    final modeLeft = layout.lowHeightRail
        ? 180.0
        : layout.bottomControlsReserved && size.width > size.height
        ? size.width * .34
        : 18.0;
    final modeTop = layout.lowHeightRail
        ? 100.0
        : size.height - layout.bottomInset - 70;
    final mode = Rect.fromLTWH(modeLeft, modeTop, 48, 48);
    final obstacles = [
      mode, layout.navigationArea, layout.signalRow,
      Rect.fromLTWH(18, layout.supportTop, layout.supportWidth, 38),
      // KovaLinkHome low-height action row: left=0, width=282,
      // bottom=0, 48px buttons + 4px vertical padding on both sides.
      if (layout.lowHeightRail) Rect.fromLTWH(0, size.height - 56, 282, 56),
    ];
    if (rect.bottom > floor || rect.top < 0) return null;
    if (obstacles.any(rect.overlaps)) {
      final candidates = <Rect>[];
      for (final obstacle in obstacles) {
        for (final x in [obstacle.right + 2, obstacle.left - width - 2]) {
          final candidate = Rect.fromLTWH(x, rect.top, width, rect.height);
          if (candidate.left >= 18 &&
              candidate.right <= size.width - 18 &&
              candidate.left <= ego.center.dx &&
              candidate.right >= ego.center.dx &&
              !obstacles.any(candidate.overlaps)) {
            candidates.add(candidate);
          }
        }
      }
      if (candidates.isEmpty) return null;
      candidates.sort(
        (a, b) => (a.center.dx - ego.center.dx).abs().compareTo(
          (b.center.dx - ego.center.dx).abs(),
        ),
      );
      rect = candidates.first;
    }
    return rect;
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final rect = placement(ego, layout, scene.laneGuidance.length, scale);
    if (rect == null) return const SizedBox.shrink();
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: DecoratedBox(
          key: const ValueKey('vehicle-lane-guidance'),
          decoration: BoxDecoration(
            color: HudColors.cardGlass,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFD5DFE6)),
          ),
          child: rect.height == 30
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Row(
                    children: [
                      const Text(
                        '차로',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontSize: 10,
                          height: 1,
                          color: HudColors.muted,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: LaneGuidanceStrip(
                          lanes: scene.laneGuidance,
                          dense: true,
                        ),
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                  child: Column(
                    children: [
                      const Text(
                        '차로 안내',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontSize: 10,
                          height: 1,
                          color: HudColors.muted,
                        ),
                        maxLines: 1,
                      ),
                      LaneGuidanceStrip(lanes: scene.laneGuidance, dense: true),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
