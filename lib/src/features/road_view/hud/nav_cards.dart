import 'dart:math' as math;
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/hud/lane_guidance_strip.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/models/road_scene.dart';

/// Turn-by-turn only. Lane-change and BSM information lives in settings.
class NavCards extends StatefulWidget {
  const NavCards({
    required this.scene,
    required this.compact,
    this.single = false,
    this.showLanes = false,
    this.roadRibbon = false,
    this.detailsOnly = false,
    super.key,
  });

  final RoadScene scene;
  final bool compact;
  final bool showLanes;
  final bool roadRibbon;
  // Fresh bounded HUD pins maneuver/distance externally; retain all details.
  final bool detailsOnly;

  /// Retained for callers; only the turn-by-turn card is shown.
  final bool single;

  static const width = 560.0;

  /// Use the same layout and text measurement for placement and painting.
  /// Wide/short screens put guidance and route details side by side.
  static Size measure(
    BuildContext context,
    RoadScene scene, {
    required double maxWidth,
    required bool landscape,
    bool showLanes = false,
    bool? roadRibbon,
  }) {
    if (!showsTbt(scene)) return Size(math.min(width, maxWidth), 0);
    // Use the complete reserved rail, not a second 320px cap. A 366px
    // landscape rail can place route details beside the primary maneuver,
    // keeping the full lane row below the speed-sign captions.
    final ribbon =
        roadRibbon ??
        (landscape && HudLayout.isShort(MediaQuery.sizeOf(context)));
    final cardWidth = ribbon ? maxWidth : math.min(maxWidth, width);
    final parallel =
        ribbon &&
        cardWidth >= 800 &&
        showLanes &&
        scene.laneGuidance.isNotEmpty;
    final routeWidth = parallel ? cardWidth * .65 - 4 : cardWidth;
    final routeHeight = _GuidanceLayout(
      context,
      scene.tbt!,
      scene.navigation!,
      routeWidth,
      roadRibbon: ribbon,
    ).height;
    return Size(
      cardWidth,
      parallel
          ? math.max(routeHeight, 40)
          : routeHeight + (showLanes && scene.laneGuidance.isNotEmpty ? 40 : 0),
    );
  }

  /// The turn-by-turn card is shown (a v2 app with a guide point).
  static bool showsTbt(RoadScene scene) =>
      scene.navigation?.source == NavigationSource.carrotV2 &&
      scene.tbt != null;

  @override
  State<NavCards> createState() => _NavCardsState();
}

class _NavCardsState extends State<NavCards> {
  Timer? _expiry;
  bool _placeholder = false;
  Size? _lastCardSize;
  @override
  void didUpdateWidget(covariant NavCards oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Capture the preceding laid-out card, not its instruction contents.
    if (NavCards.showsTbt(oldWidget.scene)) {
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize) _lastCardSize = box.size;
    }
    if (NavCards.showsTbt(widget.scene) || widget.scene.navigationReported) {
      _expiry?.cancel();
      _expiry = null;
      _placeholder = false;
    } else if (NavCards.showsTbt(oldWidget.scene)) {
      _placeholder = true;
      _expiry?.cancel();
      _expiry = Timer(const Duration(milliseconds: 500), () {
        if (mounted) setState(() => _placeholder = false);
      });
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scene = widget.scene;
    final compact = widget.compact;
    final tbt = NavCards.showsTbt(scene) ? scene.tbt : null;
    if (tbt == null) {
      return _placeholder
          ? SizedBox(
              width: _lastCardSize?.width ?? NavCards.width,
              height: _lastCardSize?.height,
              child: const _Card(
                key: ValueKey('tbt-unavailable'),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _Line('내비 정보 확인 중', muted: true),
                ),
              ),
            )
          : const SizedBox.shrink();
    }
    // HudLayout already measured this exact rail width. Do not independently
    // constrain from full-screen MediaQuery (split-view / low-height differ).
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth.isFinite ? box.maxWidth : NavCards.width;
        final parallel =
            widget.roadRibbon &&
            width >= 800 &&
            widget.showLanes &&
            scene.laneGuidance.isNotEmpty;
        final route = TbtCard(
          tbt: tbt,
          link: scene.navigation!,
          compact: compact,
          roadRibbon: widget.roadRibbon,
          detailsOnly: widget.detailsOnly,
        );
        final lanes = Container(
          key: const ValueKey('vehicle-lane-guidance'),
          height: 40,
          padding: EdgeInsets.symmetric(
            horizontal: widget.roadRibbon ? 6 : 16,
            vertical: 2,
          ),
          decoration: BoxDecoration(
            color: HudColors.cardGlass,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HudColors.faint),
          ),
          child: LaneGuidanceStrip(
            lanes: scene.laneGuidance,
            dense: true,
            prominent: widget.roadRibbon,
          ),
        );
        return SizedBox(
          width: width,
          child: parallel
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: width * .65 - 4, child: route),
                    const SizedBox(width: 8),
                    Expanded(child: lanes),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    route,
                    if (widget.showLanes && scene.laneGuidance.isNotEmpty)
                      lanes,
                  ],
                ),
        );
      },
    );
  }
}

IconData maneuverIcon(TbtManeuver maneuver) => switch (maneuver) {
  TbtManeuver.straight => Icons.straight_rounded,
  TbtManeuver.turnLeft => Icons.turn_left_rounded,
  TbtManeuver.turnRight => Icons.turn_right_rounded,
  TbtManeuver.slightLeft => Icons.turn_slight_left_rounded,
  TbtManeuver.slightRight => Icons.turn_slight_right_rounded,
  TbtManeuver.uTurn => Icons.u_turn_left_rounded,
  TbtManeuver.arrive => Icons.flag_rounded,
  TbtManeuver.unknown => Icons.navigation_rounded,
};

class TbtCard extends StatelessWidget {
  const TbtCard({
    required this.tbt,
    required this.link,
    this.compact = false,
    this.roadRibbon = false,
    this.detailsOnly = false,
    super.key,
  });

  final TbtInstruction tbt;
  final NavigationLink link;
  final bool compact;
  final bool roadRibbon;
  // Fresh bounded HUD pins maneuver/distance externally; retain all details.
  final bool detailsOnly;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final layout = _GuidanceLayout(
        context,
        tbt,
        link,
        box.maxWidth,
        roadRibbon: roadRibbon,
      );
      if (detailsOnly) {
        return _Card(
          key: const ValueKey('tbt-card'),
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              layout.line(layout.instruction, layout.instructionStyle),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (layout.hasNext) ...[
                    Icon(
                      maneuverIcon(tbt.nextManeuver!),
                      size: 18,
                      color: HudColors.blue,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: layout.line(layout.nextDistance, layout.detailStyle),
                  ),
                ],
              ),
              layout.line(layout.destination, layout.detailStyle),
              const SizedBox(height: 4),
              layout.line(layout.status, layout.statusStyle),
            ],
          ),
        );
      }
      return _Card(
        key: const ValueKey('tbt-card'),
        padding: EdgeInsets.all(layout.padding),
        child: SizedBox(
          height: layout.height - 2 * layout.padding,
          child: layout.ribbon
              ? layout.ribbonContent()
              : layout.wide
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 9, child: layout.primary()),
                        const SizedBox(width: 16),
                        Expanded(flex: 11, child: layout.details()),
                      ],
                    ),
                    SizedBox(height: layout.spacing),
                    layout.line(layout.status, layout.statusStyle),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    layout.primary(),
                    SizedBox(height: layout.spacing),
                    layout.details(),
                    SizedBox(height: layout.spacing),
                    layout.line(layout.status, layout.statusStyle),
                  ],
                ),
        ),
      );
    },
  );
}

/// Wrap all supplied guidance without ellipsis, clipping, scrolling or a
/// FittedBox. Measured heights include the actual accessibility text scaler.
class _GuidanceLayout {
  _GuidanceLayout(
    this.context,
    this.tbt,
    this.link,
    this.width, {
    this.roadRibbon = false,
  });
  final bool roadRibbon;
  double get padding => roadRibbon ? 6 : 16;
  final BuildContext context;
  final TbtInstruction tbt;
  final NavigationLink link;
  final double width;
  TextStyle get distanceStyle => TextStyle(
    fontSize: roadRibbon && !dense
        ? 28
        : dense
        ? 16
        : 24,
    height: dense ? 1.0 : 1.15,
    fontWeight: FontWeight.w900,
    color: HudColors.ink,
  );
  TextStyle get instructionStyle => TextStyle(
    fontSize: roadRibbon && !dense
        ? 18
        : dense
        ? 12
        : 16,
    height: dense ? 1.0 : 1.2,
    fontWeight: FontWeight.w700,
    color: HudColors.ink,
  );
  TextStyle get detailStyle => TextStyle(
    fontSize: roadRibbon && !dense
        ? 14
        : dense
        ? 10
        : 13,
    height: dense ? 1.0 : 1.2,
    fontWeight: FontWeight.w500,
    color: HudColors.ink,
  );
  TextStyle get statusStyle => TextStyle(
    fontSize: roadRibbon && !dense
        ? 12
        : dense
        ? 9
        : 12,
    height: dense ? 1.0 : 1.2,
    fontWeight: FontWeight.w500,
    color: HudColors.unit,
  );
  // On constrained layouts keep rendered sizes at least 24/18/15/13.5 px
  // at 1.5x, and 32/24/20/18 px at 2x. Do not scale the entire card.
  bool get dense => scale >= 1.4;
  bool get ribbon => roadRibbon || (wide && scale >= 1.4);
  double get scale => MediaQuery.textScalerOf(context).scale(14) / 14;
  bool get wide => width >= 350 && width >= 240 * scale;
  double get innerWidth => width - 2 * padding;
  double get columnWidth => wide ? (innerWidth - 16) * .45 : innerWidth;
  double get detailWidth => wide ? (innerWidth - 16) * .55 : innerWidth;
  String get instruction {
    final text = tbt.mainText ?? tbt.roadName;
    return text != null && text.isNotEmpty ? text : '—';
  }

  String get nextDistance =>
      tbt.nextManeuver == null || tbt.nextDistanceMeters == null
      ? '다음 —'
      : '다음 ${formatDistance(tbt.nextDistanceMeters!)}';
  String get destination => tbt.remainingDistanceMeters == null
      ? '목적지까지 —'
      : '목적지까지 ${formatDistance(tbt.remainingDistanceMeters!)}'
            '${tbt.remainingSeconds != null ? ' · ${formatDuration(tbt.remainingSeconds!)}' : ''}';
  String get status => navigationLinkText(link);
  bool get hasNext =>
      tbt.nextManeuver != null && tbt.nextDistanceMeters != null;
  double textHeight(String text, TextStyle style, double available) {
    var effective = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      effective = effective.copyWith(fontWeight: FontWeight.bold);
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: effective),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: available);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  double get distanceWidth => roadRibbon
      ? math.min(
          innerWidth * .36,
          HudText.widest(context, distanceStyle, [
            formatDistance(tbt.distanceMeters),
          ]),
        )
      : 125;
  double get ribbonMainHeight => math.max(
    28,
    math.max(
      textHeight(
        formatDistance(tbt.distanceMeters),
        distanceStyle,
        distanceWidth,
      ),
      textHeight(
        instruction,
        instructionStyle,
        innerWidth - distanceWidth - 44,
      ),
    ),
  );
  double get nextWidth => roadRibbon
      ? math.min(
          innerWidth * .40,
          HudText.widest(context, detailStyle, [nextDistance]),
        )
      : 130;
  double get ribbonDetailHeight => math.max(
    18,
    math.max(
      textHeight(nextDistance, detailStyle, nextWidth),
      textHeight(destination, detailStyle, innerWidth - nextWidth - 32),
    ),
  );
  double get ribbonHeight =>
      (2 * padding +
              ribbonMainHeight +
              spacing +
              ribbonDetailHeight +
              spacing +
              textHeight(status, statusStyle, innerWidth))
          .ceilToDouble();
  Widget ribbonContent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(maneuverIcon(tbt.maneuver), size: 28, color: HudColors.blue),
          const SizedBox(width: 8),
          SizedBox(
            width: distanceWidth,
            child: line(formatDistance(tbt.distanceMeters), distanceStyle),
          ),
          const SizedBox(width: 8),
          Expanded(child: line(instruction, instructionStyle)),
        ],
      ),
      SizedBox(height: spacing),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasNext)
            Icon(
              maneuverIcon(tbt.nextManeuver!),
              size: 18,
              color: HudColors.blue,
            )
          else
            const SizedBox(width: 18),
          const SizedBox(width: 6),
          SizedBox(width: nextWidth, child: line(nextDistance, detailStyle)),
          const SizedBox(width: 8),
          Expanded(child: line(destination, detailStyle)),
        ],
      ),
      SizedBox(height: spacing),
      line(status, statusStyle),
    ],
  );

  double get primaryHeight =>
      math.max(
        28,
        textHeight(
          formatDistance(tbt.distanceMeters),
          distanceStyle,
          columnWidth - 36,
        ),
      ) +
      spacing +
      textHeight(instruction, instructionStyle, columnWidth);
  double get spacing => roadRibbon
      ? 2
      : dense
      ? 4
      : 8;
  double get detailsHeight =>
      math.max(
        hasNext ? 18 : 0,
        textHeight(nextDistance, detailStyle, detailWidth - (hasNext ? 24 : 0)),
      ) +
      spacing +
      textHeight(destination, detailStyle, detailWidth);
  double get height => ribbon
      ? ribbonHeight
      : (2 * padding +
                (wide
                    ? math.max(primaryHeight, detailsHeight)
                    : primaryHeight + spacing + detailsHeight) +
                spacing +
                textHeight(status, statusStyle, innerWidth))
            .ceilToDouble();
  Widget line(String text, TextStyle style) =>
      Text(text, style: style, softWrap: true);
  Widget primary() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          Icon(maneuverIcon(tbt.maneuver), size: 28, color: HudColors.blue),
          const SizedBox(width: 8),
          Expanded(
            child: line(formatDistance(tbt.distanceMeters), distanceStyle),
          ),
        ],
      ),
      SizedBox(height: spacing),
      line(instruction, instructionStyle),
    ],
  );
  Widget details() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          if (hasNext) ...[
            Icon(
              maneuverIcon(tbt.nextManeuver!),
              size: 18,
              color: HudColors.unit,
            ),
            const SizedBox(width: 6),
          ],
          Expanded(child: line(nextDistance, detailStyle)),
        ],
      ),
      SizedBox(height: spacing),
      line(destination, detailStyle),
    ],
  );
}

/// `TMAP 연결 · 0.3초 전 받음`, plus route state.
String navigationLinkText(NavigationLink link) {
  final age = link.lastReceivedAgeMs;
  final received = age == null
      ? '받은 시각 모름'
      : '${(age / 1000).toStringAsFixed(1)}초 전 받음';
  final state = link.offRoute
      ? ' · 경로 이탈'
      : (link.guidanceActive ? '' : ' · 안내 대기');
  return 'TMAP 연결 · $received$state';
}

/// Korean label of the automatic lane change state.
String laneChangeStateText(AutoLaneChangeStatus status) {
  final side = switch (status.direction) {
    LaneChangeSide.left => '왼쪽 ',
    LaneChangeSide.right => '오른쪽 ',
    null => '',
  };
  switch (status.phase) {
    case LaneChangePhase.off:
      return '대기';
    case LaneChangePhase.preLaneChange:
      return switch (status.auto) {
        AutoLaneChangeAuto.pending => '$side깜빡이 대기 · 곧 자동 변경',
        AutoLaneChangeAuto.waiting => '$side옆 차선 확인 기다림',
        AutoLaneChangeAuto.edgeLane => '$side끝 차선 · 자동 변경 제한',
        AutoLaneChangeAuto.none => '$side깜빡이 · 핸들을 밀어 주세요',
        _ => '$side깜빡이 켜짐',
      };
    case LaneChangePhase.laneChangeStarting:
    case LaneChangePhase.laneChangeFinishing:
      return status.auto == AutoLaneChangeAuto.returning
          ? '원래 차선으로 되돌아감'
          : '$side차선 변경 중';
    case LaneChangePhase.unknown:
      return '모름';
  }
}

class _Line extends StatelessWidget {
  const _Line(this.text, {this.muted = false});

  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) => Text(
    text,
    softWrap: true,
    style: TextStyle(
      fontSize: muted ? 12 : 13,
      fontWeight: FontWeight.w500,
      color: muted ? HudColors.unit : HudColors.ink,
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding, super.key});

  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: HudColors.cardGlass,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: HudColors.faint),
    ),
    child: Padding(padding: padding ?? const EdgeInsets.all(16), child: child),
  );
}
