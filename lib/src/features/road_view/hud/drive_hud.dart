import '../scene3d/scene_camera.dart' show TopDownCamera;
import 'lane_guidance_strip.dart';
import 'section_average_line.dart';
import '../fresh_road/fresh_projection.dart';
import 'dart:math' as math;
import 'package:kovalink/src/features/road_view/hud/vehicle_lane_guidance.dart';

import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/models/road_scene.dart';

/// Floating instruments with local sign/chip backings, not a full HUD card.
abstract final class HudColors {
  static const ink = Color(0xFF14202B);
  static const muted = Color(0xFF62717F);
  static const faint = Color(0xFFD5DDE2);
  static const glass = Color(0xFFF4F6F8);
  static const cardGlass = Color(0xFFF4F6F8);
  static const engaged = Color(0xFF087E8B);
  static const engagedTint = Color(0xFFE0F0F1);
  static const signalGreen = Color(0xFF159453);
  static const signalRed = Color(0xFFD9303E);
  static const signalYellow = Color(0xFFE69A10);
  static const blue = Color(0xFF087E8B);
  // Tight glyph-only halo keeps unbacked text legible over road/camera scenes.
  static const halo = Color(0xFFFFFFFF);
  static const textHalo = <Shadow>[
    Shadow(color: halo, blurRadius: 2, offset: Offset(-1, 0)),
    Shadow(color: halo, blurRadius: 2, offset: Offset(1, 0)),
    Shadow(color: halo, blurRadius: 2, offset: Offset(0, -1)),
    Shadow(color: halo, blurRadius: 2, offset: Offset(0, 1)),
  ];
  static const unit = Color(0xFF536574);
  static const gearPlate = Color(0xFF14202B);
  static const gearPlateEdge = Color(0xFF14202B);
  static const gearOn = Color(0xFFFFFFFF);
  static const gearOff = Color(0xFFB8C6D0);
}

/// Text widths measured the way a [Text] here lays out (default text
/// style, text scale, bold-text setting), for boxes that must keep their
/// size whatever text they show.
abstract final class HudText {
  static final _widths = <Object, double>{};
  static var _watchingFonts = false;

  /// Widest of [samples] in [style], rounded up to a whole pixel.
  static double widest(
    BuildContext context,
    TextStyle style,
    List<String> samples,
  ) {
    var effective = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      effective = effective.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final scaler = MediaQuery.textScalerOf(context);
    if (!_watchingFonts) {
      // A font that finishes loading later changes the widths.
      PaintingBinding.instance.systemFonts.addListener(_widths.clear);
      _watchingFonts = true;
    }
    if (_widths.length > 64) _widths.clear();
    return _widths[(effective, scaler, samples.join('\u0000'))] ??= _measure(
      effective,
      scaler,
      samples,
    );
  }

  static double _measure(
    TextStyle style,
    TextScaler scaler,
    List<String> samples,
  ) {
    var widest = 0.0;
    for (final sample in samples) {
      final painter = TextPainter(
        text: TextSpan(text: sample, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    return widest.ceilToDouble();
  }
}

/// Driving HUD: every value comes from [scene]; nothing is invented and
/// nothing here sends anything to the vehicle.
///
/// Turn-by-turn guidance is shown only for reported carrotV2 navigation.
class DriveHud extends StatelessWidget {
  const DriveHud({
    required this.scene,
    required this.compact,
    this.unit = SpeedUnit.kph,
    this.showNumbers = true,
    this.showNavigation = true,
    this.roadHorizonY,
    this.onSupportPressed,
    this.bottomControlsReserved = false,
    this.lowHeightRail = false,
    this.projectedEgo,
    this.freshStyle = false,
    this.night = false,
    this.freshViewport,
    this.topDown,
    super.key,
  });

  /// Same scene camera/model envelope as the visible renderer; absent outside
  /// model-based driving mode. Never an inferred current navigation lane.
  final Rect? projectedEgo;
  final bool freshStyle;
  final bool night;
  final Rect? freshViewport;
  final TopDownCamera? topDown;

  final bool lowHeightRail;
  final RoadScene scene;
  final bool compact;
  final double? roadHorizonY;
  final VoidCallback? onSupportPressed;
  final SpeedUnit unit;

  /// 설정 → 표시 항목 → 속도와 제한속도 (speed, set speed, limit).
  final bool showNumbers;

  /// Presentation only: telemetry, road warnings and section averages remain live.
  final bool showNavigation;

  /// The shell has already laid out its action row outside this viewport.
  final bool bottomControlsReserved;

  @override
  Widget build(BuildContext context) {
    if (freshStyle) return _freshHud(context);
    // Notices stay above the home indicator / navigation bar.
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return DefaultTextStyle.merge(
      style: const TextStyle(color: HudColors.ink),
      child: LayoutBuilder(
        builder: (context, box) {
          final small = compact || HudLayout.isShort(box.biggest);
          return _buildStack(
            HudLayout(
              box.biggest,
              lowHeightRail: lowHeightRail,
              compact: compact,
              showNumbers: showNumbers,
              bottomInset: bottomInset,
              bottomControlsReserved: bottomControlsReserved,
              roadHorizonY: roadHorizonY,
              textScale: MediaQuery.textScalerOf(context).scale(14) / 14,
              navigationSize: NavCards.measure(
                context,
                scene,
                maxWidth: HudLayout.navigationMaxWidth(
                  box.biggest,
                  lowHeightRail: lowHeightRail,
                ),
                landscape: box.maxWidth > box.maxHeight,
                roadRibbon: HudLayout.isShort(box.biggest),
                showLanes: projectedEgo != null,
              ),
              // The same for every speed (a 3-digit box).
              speedRowRight: showNumbers
                  ? HudLayout.margin +
                        SpeedCluster.rowWidth(
                          context,
                          compact: small,
                          unit: unit,
                        )
                  : 0,
              sectionRowHeight:
                  showNumbers && SectionAverageParts.of(scene, unit) != null
                  ? SectionAverageRow.heightFor(
                      MediaQuery.textScalerOf(context).scale(14) / 14,
                    )
                  : 0,
            ),
          );
        },
      ),
    );
  }

  /// Approved quiet typography, with all live instruments retained. This is
  /// presentation only: the exact producer scene still owns every value.
  Widget _freshHud(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = box.biggest;
      final narrow = size.width < 680 && size.height >= size.width;
      final short = HudLayout.isShort(size);
      // Independent edge rails keep navigation off the central roadway.
      const compactRoute = false;
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final ink = night ? const Color(0xffeef1f5) : const Color(0xff202832);
      final muted = night ? const Color(0xff9aa5b3) : const Color(0xff7a8490);
      final left = narrow ? 12.0 : 24.0;
      final navWidth = narrow
          ? (size.width - 32) * .50
          : math.min(360.0, size.width * .34);
      final bankWidth = narrow
          ? math.min(
              size.width - left - navWidth - 28,
              (projectedEgo?.left ?? size.width / 2) - left - 8,
            )
          : math.min(248.0, size.width - navWidth - left - 40);
      const navTop = 16.0;
      final navSize = NavCards.measure(
        context,
        scene,
        maxWidth: navWidth,
        landscape: !narrow,
        roadRibbon: compactRoute,
        showLanes: projectedEgo != null,
      );
      // Navigation may scroll on the smallest enlarged-text display, but it
      // must never cover the measured lead or its distance label. Only UI is
      // bounded; the camera and tracked geometry are not changed for a card.
      final lead = scene.leadObject;
      final leadTop = lead == null
          ? null
          : FreshProjection(
              size,
              viewport: freshViewport,
              topDown: topDown,
            ).project(
              ScenePoint(
                forwardMeters: lead.distanceMeters + lead.length * .4,
                leftMeters: lead.leftMeters,
                upMeters: lead.height + .15,
              ),
            );
      final routeBottom = math.min(
        projectedEgo?.top ?? size.height,
        leadTop == null ? size.height : leadTop.dy - 30,
      );
      final routeHeight = math.max(120.0, routeBottom - navTop - 8);
      final layout = HudLayout(
        size,
        compact: compact,
        showNumbers: showNumbers,
        bottomInset: MediaQuery.paddingOf(context).bottom,
        bottomControlsReserved: bottomControlsReserved,
        lowHeightRail: lowHeightRail,
        navigationSize: navSize,
        textScale: scale,
      );
      final status = !scene.telemetryFresh
          ? '주행 정보 수신 지연'
          : !scene.engagementKnown
          ? '조향 상태 확인 중'
          : scene.engaged
          ? 'ASSIST ACTIVE'
          : scene.preparing
          ? '콤마 준비 중'
          : 'MANUAL';
      // Section average follows SET / GEAR / LIMIT inside the left rail.
      // It cannot collide with the independent upper-right navigation rail.
      final section = showNumbers ? SectionAverageParts.of(scene, unit) : null;
      return DefaultTextStyle.merge(
        style: TextStyle(color: ink),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: left,
              top: 16,
              width: bankWidth,
              height: narrow
                  ? 48 + SignalPill.groupedLightHeight(context)
                  : SignalPill.groupedLightHeight(context),
              child: SignalPill(
                scene: scene,
                compact: true,
                night: night,
                groupedLeft: true,
              ),
            ),
            Positioned(
              left: left,
              top:
                  24 +
                  (narrow ? 48 : 0) +
                  SignalPill.groupedLightHeight(context),
              width: bankWidth,
              bottom: lowHeightRail
                  ? 56
                  : bottomControlsReserved
                  ? 8
                  : HudLayout.buttonsClear +
                        MediaQuery.paddingOf(context).bottom,
              child: SingleChildScrollView(
                key: const ValueKey('fresh-instruments-scroll'),
                child: showNumbers
                    ? Wrap(
                        spacing: 16,
                        runSpacing: 6,
                        children: [
                          SizedBox(
                            width: short ? 110 : bankWidth,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                MediaQuery(
                                  data: MediaQuery.of(context).copyWith(
                                    textScaler: MediaQuery.textScalerOf(
                                      context,
                                    ).clamp(maxScaleFactor: 1.35),
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          scene.telemetryFresh
                                              ? '${unit.roundedFromMps(scene.speedMps)}'
                                              : '—',
                                          key: const ValueKey('speed-number'),
                                          style: TextStyle(
                                            fontSize: 64,
                                            height: 1,
                                            fontWeight: FontWeight.w500,
                                            letterSpacing: -3,
                                            color: ink,
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            left: 10,
                                            bottom: 6,
                                          ),
                                          child: Text(
                                            unit.label,
                                            style: TextStyle(
                                              fontSize: 14,
                                              color: muted,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                GestureDetector(
                                  key: const ValueKey(
                                    'drive-vehicle-support-chip',
                                  ),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: onSupportPressed,
                                  child: Semantics(
                                    button: true,
                                    label: '차량 지원 기능 보기',
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minHeight: 40,
                                      ),
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          status,
                                          style: TextStyle(
                                            fontSize: 13,
                                            height: 1,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 1,
                                            color:
                                                scene.telemetryFresh &&
                                                    scene.engaged
                                                ? const Color(0xff2878de)
                                                : muted,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: short ? bankWidth - 126 : bankWidth,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 6,
                                  children: [
                                    Text(
                                      'SET  ${scene.telemetryFresh ? unit.roundedFromMps(scene.setSpeedMps) : '—'}',
                                      key: const ValueKey('fresh-set-speed'),
                                      style: TextStyle(
                                        fontSize: 15,
                                        height: 1,
                                        color: ink,
                                      ),
                                    ),
                                    Text(
                                      'GEAR ${scene.telemetryFresh ? switch (scene.gear) {
                                              VehicleGear.park => 'P',
                                              VehicleGear.reverse => 'R',
                                              VehicleGear.neutral => 'N',
                                              VehicleGear.drive => 'D',
                                              VehicleGear.unknown => '—',
                                            } : '—'}',
                                      key: const ValueKey('gear-plate'),
                                      style: TextStyle(
                                        fontSize: 15,
                                        height: 1,
                                        color: ink,
                                      ),
                                    ),
                                    if (scene.speedLimitKph != null)
                                      Text(
                                        'LIMIT ${unit.fromKph(scene.speedLimitKph!).round()}',
                                        key: const ValueKey(
                                          'fresh-speed-limit',
                                        ),
                                        style: TextStyle(
                                          fontSize: 15,
                                          height: 1,
                                          color: ink,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: bankWidth,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (section != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: SectionAverageLine(
                                      parts: section,
                                      ink: ink,
                                      muted: muted,
                                      stacked: narrow,
                                    ),
                                  ),
                                if (scene.telemetryFresh &&
                                    !scene.objectsReported)
                                  Text(
                                    '주변 차량 정보 확인 중',
                                    key: const ValueKey('objects-unavailable'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1,
                                      color: muted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      )
                    : Text(status, style: TextStyle(color: muted)),
              ),
            ),
            if (showNavigation)
              Positioned(
                right: 16,
                top: navTop,
                width: navWidth,
                child: ColorFiltered(
                  colorFilter: ColorFilter.matrix(
                    night
                        ? const [
                            .18,
                            -.82,
                            -.82,
                            0,
                            255,
                            -.82,
                            .18,
                            -.82,
                            0,
                            255,
                            -.82,
                            -.82,
                            .18,
                            0,
                            255,
                            0,
                            0,
                            0,
                            1,
                            0,
                          ]
                        : const [
                            1,
                            0,
                            0,
                            0,
                            0,
                            0,
                            1,
                            0,
                            0,
                            0,
                            0,
                            0,
                            1,
                            0,
                            0,
                            0,
                            0,
                            0,
                            1,
                            0,
                          ],
                  ),
                  child: _FreshNavigationScroll(
                    key: const ValueKey('fresh-navigation-rail'),
                    maxHeight: routeHeight,
                    overflow: navSize.height > routeHeight,
                    scene: scene,
                    pinLanes: projectedEgo != null,
                    child: NavCards(
                      scene: scene,
                      compact: true,
                      single: short,
                      roadRibbon: compactRoute,
                      detailsOnly: navSize.height > routeHeight,
                      showLanes:
                          projectedEgo != null && navSize.height <= routeHeight,
                    ),
                  ),
                ),
              ),
            if (showNavigation &&
                VehicleLaneGuidance.visible(scene) &&
                projectedEgo != null &&
                !NavCards.showsTbt(scene))
              VehicleLaneGuidance(
                scene: scene,
                ego: projectedEgo!,
                layout: layout,
              ),
          ],
        ),
      );
    },
  );

  Widget _buildStack(HudLayout layout) {
    final small = layout.small;
    final section = showNumbers ? SectionAverageParts.of(scene, unit) : null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Layout-only reservation: preserve camera and control clearances without
        // painting a panel over the road between the floating instruments.
        Positioned.fromRect(
          rect: layout.cockpitArea,
          child: const IgnorePointer(
            child: SizedBox(key: ValueKey('drive-instrument-area')),
          ),
        ),
        if (showNavigation &&
            VehicleLaneGuidance.visible(scene) &&
            projectedEgo != null &&
            !NavCards.showsTbt(scene))
          VehicleLaneGuidance(scene: scene, ego: projectedEgo!, layout: layout),
        if (!showNumbers && scene.telemetryFresh && !scene.objectsReported)
          Positioned(
            left: HudLayout.margin,
            top: layout.navigationArea.bottom + HudLayout.gap,
            child: const Text(
              '주변 차량 정보 확인 중',
              key: ValueKey('objects-unavailable'),
              style: TextStyle(
                fontSize: 12,
                color: HudColors.unit,
                shadows: HudColors.textHalo,
              ),
            ),
          ),
        if (!showNumbers && !scene.telemetryFresh)
          const Positioned(
            left: HudLayout.margin,
            top: HudLayout.speedTop,
            child: Text(
              '주행 정보 수신 지연',
              key: ValueKey('telemetry-unavailable'),
              style: TextStyle(shadows: HudColors.textHalo),
            ),
          ),
        if (showNumbers)
          Positioned(
            left: HudLayout.margin,
            top: layout.speedTopPosition,
            width: layout.speedAvailableWidth,
            child: SpeedCluster(
              scene: scene,
              unit: unit,
              compact: small,
              onSupportPressed: onSupportPressed,
              statusWidth: null,
              splitStatus: layout.reflow,
              numberScaleCap: layout.reflow ? 1.0 : null,
              showObjectsNotice: !layout.portraitSignalStack,
              stackNumber: layout.topRibbon,
            ),
          ),
        if (showNumbers && layout.reflow)
          Positioned(
            left: HudLayout.margin,
            top: layout.supportTop,
            width: layout.supportWidth,
            child: Builder(
              builder: (context) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...SpeedCluster(
                    scene: scene,
                    unit: unit,
                    compact: true,
                    onSupportPressed: onSupportPressed,
                    statusOnly: true,
                    showObjectsNotice:
                        !layout.portraitSignalStack && !layout.topRibbon,
                  )._status(context),
                  // Short landscape: in the left bank under the support pill.
                  if (section != null && layout.topRibbon)
                    Padding(
                      padding: const EdgeInsets.only(top: HudLayout.gap),
                      child: SectionAverageRow(
                        parts: section,
                        alignment: Alignment.centerLeft,
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (layout.topRibbon &&
            showNumbers &&
            scene.telemetryFresh &&
            !scene.objectsReported)
          Positioned(
            left: 280,
            top: layout.navigationArea.bottom + HudLayout.gap,
            child: const Text(
              '주변 차량 정보 확인 중',
              key: ValueKey('objects-unavailable'),
              style: TextStyle(
                fontSize: 12,
                color: HudColors.unit,
                shadows: HudColors.textHalo,
              ),
            ),
          ),
        if (layout.portraitSignalStack &&
            scene.telemetryFresh &&
            !scene.objectsReported)
          Positioned(
            left: HudLayout.margin,
            top: layout.navigationArea.bottom + HudLayout.gap,
            width: layout.size.width - 2 * HudLayout.margin,
            child: const Text(
              "주변 차량 정보 확인 중",
              key: ValueKey("objects-unavailable"),
              style: TextStyle(
                fontSize: 12,
                color: HudColors.unit,
                shadows: HudColors.textHalo,
              ),
            ),
          ),
        Positioned.fromRect(
          rect: layout.signalRow,
          child: SignalPill(scene: scene, compact: small),
        ),
        if (showNumbers)
          Positioned(
            right: layout.topRibbon
                ? layout.size.width - 272
                : HudLayout.margin,
            top: layout.limitTop,
            child: Row(
              key: const ValueKey('drive-speed-pair'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SetSpeedSign(scene: scene, unit: unit, tight: layout.topRibbon),
                const SizedBox(width: 8),
                SpeedLimitSign(
                  limitKph: scene.speedLimitKph,
                  unit: unit,
                  tight: layout.topRibbon,
                ),
              ],
            ),
          ),
        // The route follows the indicators; reported lanes follow the route.
        // The section-average row takes the top of the route rail.
        if (section != null && !layout.topRibbon)
          Positioned.fromRect(
            rect: layout.sectionRow,
            child: SectionAverageRow(parts: section),
          ),
        if (showNavigation)
          Positioned.fromRect(
            rect: layout.navigationArea,
            child: Align(
              alignment: Alignment.bottomRight,
              child: NavCards(
                scene: scene,
                compact: small,
                single: layout.short,
                roadRibbon: layout.topRibbon,
                showLanes: projectedEgo != null,
              ),
            ),
          ),
      ],
    );
  }
}

/// A measured UI-only viewport on tiny enlarged-text screens. Full route and
/// lane content remains available with an explicit persistent scroll affordance.
class _FreshNavigationScroll extends StatefulWidget {
  const _FreshNavigationScroll({
    required this.maxHeight,
    required this.overflow,
    required this.child,
    required this.scene,
    required this.pinLanes,
    super.key,
  });
  final RoadScene scene;
  final bool pinLanes;
  final double maxHeight;
  final bool overflow;
  final Widget child;
  @override
  State<_FreshNavigationScroll> createState() => _FreshNavigationScrollState();
}

class _FreshNavigationScrollState extends State<_FreshNavigationScroll> {
  final controller = ScrollController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: widget.maxHeight),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.overflow && NavCards.showsTbt(widget.scene))
          Container(
            color: HudColors.cardGlass,
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                Icon(
                  maneuverIcon(widget.scene.tbt!.maneuver),
                  color: HudColors.blue,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  formatDistance(widget.scene.tbt!.distanceMeters),
                  key: const ValueKey('fresh-pinned-maneuver'),
                  textScaler: const TextScaler.linear(1.3),
                  style: const TextStyle(
                    fontSize: 16,
                    height: 1,
                    color: HudColors.ink,
                  ),
                ),
              ],
            ),
          ),
        if (widget.overflow &&
            widget.pinLanes &&
            widget.scene.laneGuidance.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              key: const ValueKey('vehicle-lane-guidance'),
              width:
                  widget.scene.laneGuidance.length *
                      LaneGuidanceStrip.cellWidth +
                  12,
              height: LaneGuidanceStrip.height + 4,
              color: HudColors.cardGlass,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: LaneGuidanceStrip(
                lanes: widget.scene.laneGuidance,
                dense: true,
              ),
            ),
          ),
        Flexible(
          child: Scrollbar(
            controller: controller,
            thumbVisibility: widget.overflow,
            trackVisibility: widget.overflow,
            child: SingleChildScrollView(
              key: const ValueKey('fresh-navigation-scroll'),
              controller: controller,
              child: widget.child,
            ),
          ),
        ),
        if (widget.overflow)
          Semantics(
            label: '경로 상세는 위아래로 스크롤',
            child: Container(
              width: double.infinity,
              color: HudColors.cardGlass,
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: const Text(
                '↕ 경로 상세 스크롤',
                key: ValueKey('fresh-navigation-scroll-hint'),
                textAlign: TextAlign.center,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.2,
                  color: HudColors.ink,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Room for a road view notice and where in it the notice sits.
typedef NoticeArea = ({Rect area, Alignment alignment});

/// Where the HUD puts its parts on a road view of [size]. Every spot is
/// fixed for a screen shape, so nothing moves when a part comes or goes
/// (a traffic light). The road view uses it too, to keep its own notices
/// clear of the HUD, the bottom buttons and [navOverlayZone].
class HudLayout {
  HudLayout(
    this.size, {
    required this.compact,
    required this.showNumbers,
    this.bottomInset = 0,
    this.bottomControlsReserved = false,
    this.speedRowRight = 0,
    this.roadHorizonY,
    this.textScale = 1,
    this.navigationSize,
    this.lowHeightRail = false,
    this.sectionRowHeight = 0,
  }) : short = isShort(size);

  /// Landscape phone shape (see [short]).
  static bool isShort(Size size) =>
      size.height < 520 && size.width > size.height;

  /// Height of the camera HUD's section-average row (0: none). The row takes
  /// the top of the route rail and the route moves down under it; short
  /// landscape keeps it in the left bank instead. With 0 every spot is
  /// exactly as without a section.
  final double sectionRowHeight;

  final bool lowHeightRail;
  final Size size;
  final double? roadHorizonY;
  final double textScale;
  final Size? navigationSize;

  /// Narrow road view (phones, small tablets in portrait).
  final bool compact;
  final bool showNumbers;

  /// Home indicator / navigation bar under the road view.
  final double bottomInset;
  final bool bottomControlsReserved;

  double get bottomClearance => bottomControlsReserved ? 0 : buttonsClear;

  /// Landscape phone (car mount): the signal row sits between the speed
  /// and the limit sign, and notices go left of [navOverlayZone].
  final bool short;

  /// Right edge of the speed number row (number, unit and gear column:
  /// [margin] plus [SpeedCluster.rowWidth]). It does not change with the
  /// speed. The signal row keeps clear of it where it is wider than the
  /// fixed clearances below (large text). 0: only the fixed clearances.
  final double speedRowRight;

  static const margin = 16.0;
  static const gap = 8.0;
  static const speedTop = 16.0;

  /// Speed number and pills in their small size.
  static const smallSpeedHeight = 112.0;

  /// Smallest room for a notice card on one row (icon beside the text).
  static const minNoticeHeight = 76.0;

  /// Room kept above the bottom buttons (48 px buttons up to 22 px above
  /// the inset, plus a gap).
  static const buttonsClear = 22.0 + 48 + gap;

  /// Left edge the signal row keeps clear of on wide screens: a 3-digit
  /// speed in the large type with the unit and gear column (further right
  /// when [speedRowRight] says the row is wider, e.g. large text).
  static const largeSpeedClear = 264.0;

  /// Right edge the signal row keeps clear of: the limit sign.
  static const limitClear = margin + 140 + gap;

  /// Left edge of the signal row on a landscape phone: right of a 3-digit
  /// speed in the small type with the unit and gear column.
  static const shortSpeedClear = 200.0;

  /// Narrowest signal row: both blinkers and room for the light between.
  static const minSignalWidth = 2 * SignalPill.height + 12 + 96.0;

  bool get small => compact || short;

  /// Low landscape uses a left instrument bank and a shallow top route strip.
  bool get topRibbon => short;

  // At large text on a narrow phone, the speed/unit/gear row uses the
  // full width and the limit moves onto the status row, never over digits.
  // Reserve guidance independently from the vehicle scene. On narrow large
  // text and short viewports, split the speed/status stack rather than adding
  // another central row. No warning text or navigation text is discarded.
  bool get reflow =>
      showNumbers &&
      (topRibbon ||
          (small && size.width < 520 && textScale >= 1.4) ||
          (short && (textScale >= 1.4 || size.width <= 680)));
  bool get stackedLimit => false;
  double get speedTopPosition => topRibbon ? 54 : speedTop;
  double get speedAvailableWidth => topRibbon
      ? 112
      : reflow
      ? (short ? 180 : size.width - 2 * margin - 152)
      : size.width - 2 * margin - (short || !small ? 0 : 152);
  double get speedNumberBottom => speedTop + 64 * (reflow ? 1 : textScale);
  double get limitTop => topRibbon ? 52 : speedTop;
  double get supportTop => topRibbon
      ? math.max(136, limitTop + 64 + 13.2 * math.min(textScale, 1.6))
      : 112;
  double get supportWidth => topRibbon
      ? 232
      : short && reflow
      ? 240
      : size.width - 2 * margin;
  bool get shortStackedSignals =>
      short &&
      showNumbers &&
      !reflow &&
      size.width - 176 - math.max(shortSpeedClear, speedRowRight + gap) <
          minSignalWidth;
  bool get portraitSignalStack =>
      showNumbers && !short && (compact || wideSignalStack);

  // Large text on tablets must move the indicators below the complete speed
  // bank, not leave them over the digits when the top-row gap is exhausted.
  bool get wideSignalStack =>
      showNumbers &&
      !small &&
      size.width - limitClear - math.max(largeSpeedClear, speedRowRight + gap) <
          minSignalWidth;

  // Signals follow the 48px support target, not a phantom extra status row.
  // Missing-object text has its own lane below signals, so it never overlaps
  // the indicators and reporting changes do not move any instruments.
  // The narrow number row stacks gears below digits and needs extra height.
  double get signalTop => wideSignalStack
      ? math.max(136, speedTop + 82 * textScale + 72)
      : reflow
      ? (short ? 16 : supportTop + 48 + gap)
      : short
      ? (shortStackedSignals ? math.max(140, 64 * textScale + 24) : 16)
      : (compact && showNumbers
            ? math.max(
                speedAvailableWidth < 170 ? 80 * textScale + 74 : 136,
                speedTop + 46 * textScale + 72,
              )
            : 16);

  /// The blinker row: same place and size with or without a traffic
  /// light.
  Rect get signalRow {
    if (topRibbon) {
      return const Rect.fromLTWH(margin, 8, 256, SignalPill.height);
    }
    final speedClear = speedRowRight + gap;
    final left = short && showNumbers && !shortStackedSignals
        ? math.max(shortSpeedClear, speedClear)
        : 0.0;
    final right =
        size.width -
        (short && showNumbers && !shortStackedSignals ? 176.0 : 0.0);
    var width = math.min(SignalPill.width, math.max(0.0, right - left));
    var x = (left + right - width) / 2;
    if (showNumbers && !small) {
      // Same row as the large speed and the limit sign: centered when it
      // clears both, else nudged right of the speed; with large text on a
      // narrow screen it narrows to fit between them.
      final clear = math.max(largeSpeedClear, speedClear);
      final room = size.width - limitClear - clear;
      if (room >= width) {
        x = x.clamp(clear, size.width - limitClear - width);
      } else if (room >= minSignalWidth) {
        width = room;
        x = clear;
      }
    }
    return Rect.fromLTWH(x, signalTop, width, SignalPill.height);
  }

  /// Shared constraint for measuring, painting and lane reservations.
  static double navigationMaxWidth(Size size, {bool lowHeightRail = false}) {
    if (isShort(size)) return math.max(160, size.width - 296);
    if (size.width > size.height) {
      return math.min(400, math.max(280, size.width * .40));
    }
    return math.min(560, size.width - 2 * margin);
  }

  /// Logical instrument bounds for camera/control clearance; never a painted card.
  Rect get cockpitArea {
    if (!showNumbers) return signalRow.inflate(8);
    if (topRibbon) {
      return Rect.fromLTWH(16, 8, 256, math.min(size.height - 16, 274));
    }
    if (short) {
      return Rect.fromLTWH(
        16,
        8,
        math.max(176, speedRowRight - 8),
        math.max(
              size.width <= 680
                  ? supportTop + 56
                  : (reflow ? supportTop + 56 : 136),
              152,
            ) -
            8,
      );
    }
    return Rect.fromLTRB(
      16,
      8,
      size.width - 16,
      math.max(
        signalRow.bottom + gap,
        // Wide layouts have no separate status row. Do not reserve a phantom
        // supportTop + 64 block below the actual number/status cluster.
        small ? supportTop + 64 : speedTop + 76 * textScale + 12 + 48 + gap,
      ),
    );
  }

  /// Route and lane guidance share a top stack below the signal row.
  /// On wide screens the right rail also clears the speed-sign captions.
  Rect get navigationArea {
    final slot = _navigationSlot;
    return sectionRowHeight > 0 && !topRibbon
        ? slot.translate(0, sectionRowHeight + gap)
        : slot;
  }

  /// Camera HUD section-average row: the top of the route rail (see
  /// [sectionRowHeight]).
  Rect get sectionRow {
    final slot = _navigationSlot;
    return Rect.fromLTWH(slot.left, slot.top, slot.width, sectionRowHeight);
  }

  Rect get _navigationSlot {
    final width =
        navigationSize?.width ??
        navigationMaxWidth(size, lowHeightRail: lowHeightRail);
    final height = navigationSize?.height ?? 136 * textScale;
    final left = size.width - margin - width;
    final clearsSigns =
        showNumbers && !lowHeightRail && left < size.width - margin;
    final top = topRibbon
        ? 8.0
        : math.max(
            signalRow.bottom + gap,
            clearsSigns
                ? limitTop + 64 + 8 + 18 * math.min(textScale, 1.3) + gap
                : 0.0,
          );
    return Rect.fromLTWH(left, top, width, height);
  }

  /// Previous bottom anchor, retained only to measure the requested half-rise
  /// camera translation. It does not position any visible widget.
  double get previousNavigationTop {
    final width = navigationArea.width;
    final left = size.width - margin - width;
    final modeLeft = bottomControlsReserved && short
        ? size.width * .34
        : margin;
    final crossesMode = left < modeLeft + 48 && size.width - margin > modeLeft;
    final externalPortrait =
        bottomControlsReserved && size.width <= size.height;
    return size.height -
        bottomInset -
        (externalPortrait
            ? 0
            : crossesMode
            ? buttonsClear
            : size.width <= size.height
            ? bottomClearance
            : 0) -
        (externalPortrait ? 12 : gap) -
        navigationArea.height;
  }

  double get navigationRise =>
      math.max(0, previousNavigationTop - navigationArea.top);

  /// Right middle of the screen: navigation apps (T map and the like)
  /// float their own turn overlay there, over other apps. KovaLink does
  /// not draw it; its notices just stay out of the way.
  Rect get navOverlayZone => Rect.fromLTRB(
    size.width * 0.6,
    size.height * 0.35,
    size.width,
    size.height * 0.65,
  );

  /// Free room for the road view's own notices (camera not connected,
  /// calibration): clear of the speed, the signal row, the limit sign, the
  /// bottom buttons and [navOverlayZone], plus where in it the notice sits.
  NoticeArea get noticeArea {
    if (lowHeightRail) {
      // Notices sit below the left signs, clear of the support bank and
      // the measured footer (including a wrapped connection status).
      return (
        area: Rect.fromLTRB(16, 170, 174, math.max(171, size.height - 88)),
        alignment: Alignment.center,
      );
    }
    // The scene/camera mode toggle remains inside the scene even when the
    // shell reserves connection/settings outside it. Camera notices must
    // clear that toggle; navigation on the right can use the reclaimed space.
    final bottom = math.min(
      size.height - bottomInset - buttonsClear,
      size.height,
    );
    final zone = navOverlayZone;
    final belowTop =
        math.max(
          signalRow.bottom,
          showNumbers && short ? speedTop + smallSpeedHeight : 0.0,
        ) +
        gap;
    if (short && size.width <= 680) {
      // The narrow cockpit has its own left signal row. Notices use the
      // adjacent center strip, not the few pixels left below that row.
      return (
        area: _rect(
          260,
          84,
          navigationSize != null && navigationSize!.height > 0
              ? math.min(zone.left - gap, navigationArea.left - gap)
              : zone.left - gap,
          bottom,
        ),
        alignment: Alignment.center,
      );
    }
    if (short) {
      // Under the speed and the signal row, left of the overlay zone.
      return (
        area: _rect(
          bottomControlsReserved && textScale >= 1.5
              ? math.max(margin, size.width * .36)
              : margin,
          belowTop,
          navigationSize != null && navigationSize!.height > 0
              ? math.min(zone.left - gap, navigationArea.left - gap)
              : zone.left - gap,
          bottom,
        ),
        alignment: Alignment.center,
      );
    }
    // Under the overlay zone, above the bottom buttons.
    final under = math.max(zone.bottom, navigationArea.bottom) + gap;
    if (bottom - under >= minNoticeHeight) {
      return (
        area: _rect(margin, under, size.width - margin, bottom),
        alignment: Alignment.center,
      );
    }
    // Low screens: left of the overlay zone, under the signal row.
    return (
      area: _rect(
        margin,
        belowTop,
        navigationSize != null && navigationSize!.height > 0
            ? math.min(zone.left - gap, navigationArea.left - gap)
            : zone.left - gap,
        bottom,
      ),
      alignment: Alignment.center,
    );
  }

  static Rect _rect(double left, double top, double right, double bottom) =>
      Rect.fromLTRB(left, top, math.max(left, right), math.max(top, bottom));
}

class SpeedCluster extends StatelessWidget {
  const SpeedCluster({
    required this.scene,
    required this.unit,
    required this.compact,
    this.onSupportPressed,
    this.statusWidth,
    this.splitStatus = false,
    this.statusOnly = false,
    this.numberScaleCap,
    this.stackNumber = false,
    this.showObjectsNotice = true,
    super.key,
  });

  final double? statusWidth;
  final bool splitStatus;
  final bool statusOnly;
  final bool stackNumber;
  final double? numberScaleCap;

  /// False only when DriveHud paints the same notice below portrait signals.
  final bool showObjectsNotice;
  final RoadScene scene;
  final SpeedUnit unit;
  final bool compact;
  final VoidCallback? onSupportPressed;

  /// Space between the speed number and the unit / gear column.
  static const unitGap = 8.0;

  static const _speedHalo = HudColors.textHalo;
  static const _unitHalo = HudColors.textHalo;

  /// The speed digits. Tabular figures give every digit the same width.
  static TextStyle numberStyle({required bool compact}) => TextStyle(
    fontSize: compact ? 64 : 82,
    height: 0.92,
    fontWeight: FontWeight.w600,
    letterSpacing: -3,
    color: HudColors.ink,
    fontFeatures: const [FontFeature.tabularFigures()],
    shadows: _speedHalo,
  );

  static TextStyle get unitStyle => TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: HudColors.unit,
    shadows: _unitHalo,
  );

  static const _threeDigits = [
    '000',
    '111',
    '222',
    '333',
    '444',
    '555',
    '666',
    '777',
    '888',
    '999',
  ];

  /// Width of the box the speed number sits in: the widest three digits in
  /// this font, size and text scale. Any speed from 0 to 999 takes the same
  /// room, so the unit, the gear and the parts beside the cluster stay put
  /// as the speed changes.
  static double numberWidth(BuildContext context, {required bool compact}) =>
      HudText.widest(context, numberStyle(compact: compact), _threeDigits);

  /// Width of the number row (number, unit and gear): the same for every
  /// speed.
  static double rowWidth(
    BuildContext context, {
    required bool compact,
    required SpeedUnit unit,
  }) =>
      numberWidth(context, compact: compact) +
      unitGap +
      math.max(
        HudText.widest(context, unitStyle, [unit.label]),
        GearRow.width(context),
      );

  // Narrow phones keep the unit at 15px and gears at their natural size
  // below the digits instead of scaling the entire wide cluster down.
  Widget _narrowNumberRow(BuildContext context, int speed) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          SizedBox(
            key: const ValueKey('speed-number'),
            width: HudText.widest(
              context,
              numberStyle(
                compact: true,
              ).copyWith(fontSize: stackNumber ? 64 : 46),
              _threeDigits,
            ),
            child: Text(
              scene.telemetryFresh ? '$speed' : '—',
              textAlign: TextAlign.right,
              maxLines: 1,
              softWrap: false,
              style: numberStyle(compact: true).copyWith(
                fontSize: stackNumber ? 64 : 46,
                color: scene.telemetryFresh ? HudColors.ink : HudColors.unit,
                shadows: _speedHalo,
                fontWeight: scene.telemetryFresh
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
            ),
          ),
          if (!stackNumber) const SizedBox(width: 4),
          if (!stackNumber)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(unit.label, style: unitStyle),
            ),
        ],
      ),
      SizedBox(height: stackNumber ? 16 : 3),
      if (stackNumber)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(unit.label, style: unitStyle),
            const SizedBox(width: 4),
            GearRow(gear: scene.gear),
          ],
        )
      else
        GearRow(gear: scene.gear),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final speed = unit.roundedFromMps(scene.speedMps);
    if (statusOnly) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: _status(context),
      );
    }
    return Semantics(
      label:
          '${scene.telemetryFresh ? '현재 속도 $speed ${unit.label}' : '주행 정보 수신 지연, 속도 확인 불가'}, 기어 ${switch (scene.gear) {
            VehicleGear.park => 'P',
            VehicleGear.reverse => 'R',
            VehicleGear.neutral => 'N',
            VehicleGear.drive => 'D',
            VehicleGear.unknown => '모름',
          }}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: numberScaleCap == null
                  ? MediaQuery.textScalerOf(context)
                  : MediaQuery.textScalerOf(
                      context,
                    ).clamp(maxScaleFactor: numberScaleCap!),
            ),
            child: Builder(
              builder: (context) => LayoutBuilder(
                builder: (context, constraints) => FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: compact && constraints.maxWidth < 170
                      ? _narrowNumberRow(context, speed)
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            // Right-aligned like a speedometer: the ones digit stays put
                            // and the number keeps hugging its unit, as before.
                            SizedBox(
                              key: const ValueKey('speed-number'),
                              width: numberWidth(context, compact: compact),
                              child: Text(
                                scene.telemetryFresh ? '$speed' : '—',
                                textAlign: TextAlign.right,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.visible,
                                style: scene.telemetryFresh
                                    ? numberStyle(compact: compact)
                                    : numberStyle(compact: compact).copyWith(
                                        color: HudColors.unit,
                                        shadows: _speedHalo,
                                        fontWeight: FontWeight.w400,
                                      ),
                              ),
                            ),
                            const SizedBox(width: unitGap),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(unit.label, style: unitStyle),
                                  const SizedBox(height: 5),
                                  GearRow(gear: scene.gear),
                                ],
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ),
          if (!splitStatus) ..._status(context),
        ],
      ),
    );
  }

  List<Widget> _status(BuildContext context) => [
    if (!statusOnly) const SizedBox(height: 12),
    SizedBox(
      width: statusWidth,
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            button: onSupportPressed != null,
            label: '차량 지원 기능 보기',
            child: GestureDetector(
              key: const ValueKey('drive-vehicle-support-chip'),
              behavior: HitTestBehavior.opaque,
              onTap: onSupportPressed,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: _Pill(
                    key: const ValueKey('drive-support-visual'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    tint: scene.engaged
                        ? HudColors.engagedTint
                        : HudColors.glass,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.adjust_rounded,
                          size: 17,
                          color: scene.engaged
                              ? HudColors.engaged
                              : HudColors.muted,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            !scene.telemetryFresh
                                ? '주행 정보 수신 지연'
                                : !scene.engagementKnown
                                ? '조향 상태 확인 중'
                                : scene.engaged
                                ? '조향 보조 작동 중'
                                : scene.preparing
                                ? '콤마 준비 중'
                                : '조향 보조 대기',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: scene.engaged
                                  ? HudColors.engaged
                                  : HudColors.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    if (showObjectsNotice &&
        scene.telemetryFresh &&
        !scene.objectsReported) ...[
      const SizedBox(height: 8),
      SizedBox(
        width: statusWidth,
        child: const Text(
          '주변 차량 정보 확인 중',
          key: ValueKey('objects-unavailable'),
          style: TextStyle(
            fontSize: 12,
            color: HudColors.unit,
            shadows: HudColors.textHalo,
          ),
        ),
      ),
    ],
  ];
}

/// P R N D on a dark capsule, the current gear white and larger, so it
/// reads on a bright sky, a white building or snow as well as at night.
/// Every letter has a fixed slot: the capsule keeps its size whichever
/// gear is in.
class GearRow extends StatelessWidget {
  const GearRow({required this.gear, super.key});

  final VehicleGear gear;

  static const _gears = [
    (VehicleGear.park, 'P'),
    (VehicleGear.reverse, 'R'),
    (VehicleGear.neutral, 'N'),
    (VehicleGear.drive, 'D'),
  ];

  static const onStyle = TextStyle(
    fontSize: 18,
    height: 1.1,
    fontWeight: FontWeight.w900,
    color: HudColors.gearOn,
  );
  static const offStyle = TextStyle(
    fontSize: 13,
    height: 1.1,
    fontWeight: FontWeight.w700,
    color: HudColors.gearOff,
  );

  /// Every letter on the current gear's line: one baseline, one height.
  static const _strut = StrutStyle(
    fontSize: 18,
    height: 1.1,
    forceStrutHeight: true,
  );

  static const _padding = EdgeInsets.symmetric(horizontal: 5, vertical: 2);
  static const _slotPadding = 3.0;

  static double _slotWidth(BuildContext context) =>
      HudText.widest(context, onStyle, const ['P', 'R', 'N', 'D']) +
      2 * _slotPadding;

  /// Width of the capsule here (font, text scale).
  static double width(BuildContext context) =>
      _gears.length * _slotWidth(context) + _padding.horizontal;

  @override
  Widget build(BuildContext context) {
    final slot = _slotWidth(context);
    return DecoratedBox(
      key: const ValueKey('gear-plate'),
      decoration: BoxDecoration(
        color: HudColors.gearPlate,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: HudColors.gearPlateEdge),
      ),
      child: Padding(
        padding: _padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, label) in _gears)
              SizedBox(
                width: slot,
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  softWrap: false,
                  strutStyle: _strut,
                  style: value == gear ? onStyle : offStyle,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Turn signals and the next traffic light (남은 초·거리).
///
/// The two blinker arrows sit at fixed spots at the ends of the row and
/// the traffic light has its own slot between them, so a light coming
/// up, going away or counting down never moves the arrows.
class SignalPill extends StatelessWidget {
  const SignalPill({
    required this.scene,
    required this.compact,
    this.night = false,
    this.groupedLeft = false,
    super.key,
  });

  final RoadScene scene;
  final bool compact;

  /// Fresh road: adjacent arrows at the left, stable traffic slot after them.
  final bool groupedLeft;

  /// The whole row, blinkers included; narrower only if the screen is.
  final bool night;
  static const width = 300.0;
  static const height = 44.0;

  static double groupedLightHeight(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return math.max(44, math.max(22, scaler.scale(14)) + scaler.scale(12) + 4);
  }

  @override
  Widget build(BuildContext context) {
    final blinkOn = (scene.monotonicTimeNanos ~/ 500000000).isEven;
    Color arrow(bool active) => active && blinkOn
        ? const Color(0xFF4ADE80)
        : night
        ? const Color(0xFFADBAB4)
        : const Color(0xFF98A8A0);
    final signal = scene.trafficSignal;
    final distance = signal?.distanceMeters;
    final showSignal = signal != null && (distance == null || distance >= 0);
    if (groupedLeft) {
      Widget arrows() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _BlinkerTile(
            child: BlinkerArrow(
              Icons.arrow_back_rounded,
              key: const ValueKey('blinker-left'),
              color: arrow(scene.leftBlinker),
              size: 24,
            ),
          ),
          const SizedBox(width: 6),
          _BlinkerTile(
            child: BlinkerArrow(
              Icons.arrow_forward_rounded,
              key: const ValueKey('blinker-right'),
              color: arrow(scene.rightBlinker),
              size: 24,
            ),
          ),
        ],
      );
      Widget light() => showSignal
          ? _Pill(
              key: const ValueKey('traffic-light-slot'),
              radius: 8,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TrafficLightGlyph(signal: signal),
                      if (signal.remainingSeconds != null)
                        Flexible(
                          child: Text(
                            '${signal.remainingSeconds}초',
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 14,
                              height: 1,
                              fontWeight: FontWeight.w700,
                              color: HudColors.ink,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (distance != null)
                    Text(
                      '신호등 ${formatDistance(distance)}',
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1,
                        color: HudColors.muted,
                      ),
                    ),
                ],
              ),
            )
          : const SizedBox.shrink();
      return LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 220) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                arrows(),
                const SizedBox(height: 4),
                SizedBox(
                  height: groupedLightHeight(context),
                  width: box.maxWidth,
                  child: light(),
                ),
              ],
            );
          }
          return Row(
            children: [
              arrows(),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: groupedLightHeight(context),
                  child: light(),
                ),
              ),
            ],
          );
        },
      );
    }
    return LayoutBuilder(
      builder: (context, box) => SizedBox(
        width: math.min(width, box.maxWidth),
        height: math.min(height, box.maxHeight),
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  _BlinkerTile(
                    child: BlinkerArrow(
                      Icons.arrow_back_rounded,
                      key: const ValueKey('blinker-left'),
                      color: arrow(scene.leftBlinker),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: showSignal
                        ? _Pill(
                            key: const ValueKey('traffic-light-slot'),
                            radius: 8,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: SizedBox.expand(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: _TrafficLightRow(signal: signal),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(width: 6),
                  _BlinkerTile(
                    child: BlinkerArrow(
                      Icons.arrow_forward_rounded,
                      key: const ValueKey('blinker-right'),
                      color: arrow(scene.rightBlinker),
                      size: 24,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 24px Material-style arrow, with a 4px shaft instead of the original 2px.
/// Only the glyph changes: the 24px slot and 44px backing stay fixed.
class BlinkerArrow extends Icon {
  const BlinkerArrow(super.icon, {super.key, super.color, super.size});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(24),
    painter: BlinkerArrowPainter(
      right: icon == Icons.arrow_forward_rounded,
      color: color!,
    ),
  );
}

class BlinkerArrowPainter extends CustomPainter {
  const BlinkerArrowPainter({required this.right, required this.color});
  final bool right;
  final Color color;
  static const strokeWidth = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (right) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(11, 5)
        ..lineTo(4, 12)
        ..lineTo(11, 19)
        ..moveTo(4, 12)
        ..lineTo(20, 12),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(BlinkerArrowPainter oldDelegate) =>
      right != oldDelegate.right || color != oldDelegate.color;
}

class _BlinkerTile extends StatelessWidget {
  const _BlinkerTile({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: SignalPill.height,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: HudColors.ink,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(child: child),
    ),
  );
}

/// Light, seconds left and distance, on one line.
class _TrafficLightRow extends StatelessWidget {
  const _TrafficLightRow({required this.signal});

  final TrafficSignal signal;

  @override
  Widget build(BuildContext context) {
    final distance = signal.distanceMeters;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TrafficLightGlyph(signal: signal),
        if (signal.remainingSeconds != null) ...[
          const SizedBox(width: 10),
          Text(
            '${signal.remainingSeconds}초',
            maxLines: 1,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: switch (signal.state) {
                TrafficSignalState.red => HudColors.signalRed,
                TrafficSignalState.yellow => HudColors.signalYellow,
                _ => HudColors.signalGreen,
              },
            ),
          ),
        ],
        if (distance != null) ...[
          const SizedBox(width: 8),
          Text(
            '신호등 ${formatDistance(distance)}',
            maxLines: 1,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: HudColors.muted,
            ),
          ),
        ],
      ],
    );
  }
}

class TrafficLightGlyph extends StatelessWidget {
  const TrafficLightGlyph({required this.signal, super.key});

  final TrafficSignal signal;

  @override
  Widget build(BuildContext context) {
    Widget lamp(Color? on, {IconData? icon}) => Container(
      width: 16,
      height: 16,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ?? const Color(0xFF6E757C),
      ),
      child: icon == null
          ? null
          : Icon(
              icon,
              size: 12,
              color: on == null ? const Color(0xFFA9AFB5) : Colors.white,
            ),
    );
    final state = signal.state;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF3B4147),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          lamp(switch (state) {
            TrafficSignalState.red => HudColors.signalRed,
            TrafficSignalState.yellow => HudColors.signalYellow,
            _ => null,
          }),
          lamp(
            signal.leftArrow ? HudColors.signalGreen : null,
            icon: Icons.arrow_back_rounded,
          ),
          lamp(
            state == TrafficSignalState.green ? HudColors.signalGreen : null,
          ),
        ],
      ),
    );
  }
}

abstract final class SpeedSignTypography {
  static const number = TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w800,
    color: HudColors.ink,
    height: 1.1,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const label = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    color: HudColors.ink,
    height: 1.2,
  );
}

class _SpeedSignNumber extends StatelessWidget {
  const _SpeedSignNumber(this.value);
  final String value;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 46,
    height: 42,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: HudText.widest(context, SpeedSignTypography.number, const [
          '000',
          '111',
          '222',
          '333',
          '444',
          '555',
          '666',
          '777',
          '888',
          '999',
        ]),
        child: Text(
          value,
          textAlign: TextAlign.center,
          style: SpeedSignTypography.number,
        ),
      ),
    ),
  );
}

class _SpeedSignLabel extends StatelessWidget {
  const _SpeedSignLabel(this.value);
  final String value;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 64,
    child: ColoredBox(
      color: HudColors.glass,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: HudText.widest(context, SpeedSignTypography.label, const [
            '제한속도',
          ]),
          child: Text(
            value,
            textAlign: TextAlign.center,
            maxLines: 1,
            style: SpeedSignTypography.label,
          ),
        ),
      ),
    ),
  );
}

/// Same 64px column and label baseline as the adjacent speed limit.
class SetSpeedSign extends StatelessWidget {
  const SetSpeedSign({
    required this.scene,
    required this.unit,
    this.tight = false,
    super.key,
  });
  final bool tight;
  final RoadScene scene;
  final SpeedUnit unit;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 64,
    child: Column(
      children: [
        Container(
          key: const ValueKey('drive-set-speed-visual'),
          width: 64,
          height: 64,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HudColors.faint),
          ),
          child: _SpeedSignNumber(
            scene.telemetryFresh && scene.setSpeedMps > 0
                ? '${unit.roundedFromMps(scene.setSpeedMps)}'
                : '—',
          ),
        ),
        SizedBox(height: tight ? 0 : 8),
        const _SpeedSignLabel('설정'),
      ],
    ),
  );
}

class SpeedLimitSign extends StatelessWidget {
  const SpeedLimitSign({
    required this.limitKph,
    required this.unit,
    this.tight = false,
    super.key,
  });
  final bool tight;

  final double? limitKph;
  final SpeedUnit unit;

  @override
  Widget build(BuildContext context) {
    final value = limitKph == null ? null : unit.fromKph(limitKph!).round();
    return SizedBox(
      width: 64,
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFE0313A), width: 6.5),
            ),
            child: _SpeedSignNumber(value?.toString() ?? '–'),
          ),
          SizedBox(height: tight ? 0 : 5),
          const _SpeedSignLabel('제한속도'),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.child,
    super.key,
    this.tint = HudColors.glass,
    this.radius = 8,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  final Widget child;
  final Color tint;
  final double radius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: tint,
      borderRadius: BorderRadius.circular(radius),
    ),
    child: Padding(padding: padding, child: child),
  );
}
