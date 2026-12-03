import 'dart:async';
import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/models/road_scene.dart';

/// Turn-by-turn only. Lane-change and BSM information lives in settings.
class NavCards extends StatefulWidget {
  const NavCards({
    required this.scene,
    required this.compact,
    this.single = false,
    this.tight = false,
    super.key,
  });

  final RoadScene scene;
  final bool compact;
  final bool tight;

  /// Retained for callers; only the turn-by-turn card is shown.
  final bool single;

  static const width = 260.0;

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
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: NavCards.width),
      child: TbtCard(
        tbt: tbt,
        link: scene.navigation!,
        compact: compact,
        tight: widget.tight,
      ),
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
    this.tight = false,
    super.key,
  });

  final TbtInstruction tbt;
  final NavigationLink link;
  final bool compact;
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final text = tbt.mainText ?? tbt.roadName;
    final next = tbt.nextManeuver;
    final remaining = tbt.remainingDistanceMeters;
    return _Card(
      key: const ValueKey('tbt-card'),
      padding: tight
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 4)
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tight)
            Row(
              children: [
                Icon(
                  maneuverIcon(tbt.maneuver),
                  size: 24,
                  color: HudColors.blue,
                ),
                const SizedBox(width: 8),
                Text(
                  formatDistance(tbt.distanceMeters),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text != null && text.isNotEmpty ? text : '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            )
          else ...[
            Row(
              children: [
                Icon(
                  maneuverIcon(tbt.maneuver),
                  size: compact ? 30 : 36,
                  color: HudColors.blue,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    formatDistance(tbt.distanceMeters),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      color: HudColors.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            _Line(text != null && text.isNotEmpty ? text : '—', bold: true),
          ],
          // Keep the next section below the short viewport rather than
          // painting a half-line directly under the primary maneuver.
          if (tight) const SizedBox(height: 20),
          if (next == null || tbt.nextDistanceMeters == null)
            const _Line('다음 —'),
          if (next != null && tbt.nextDistanceMeters != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _Line('다음'),
                const SizedBox(width: 4),
                Icon(maneuverIcon(next), size: 16, color: HudColors.unit),
                const SizedBox(width: 4),
                _Line(formatDistance(tbt.nextDistanceMeters!)),
              ],
            ),
          if (remaining == null) const _Line('목적지까지 —'),
          if (remaining != null)
            _Line(
              '목적지까지 ${formatDistance(remaining)}'
              '${tbt.remainingSeconds != null ? ' · ${formatDuration(tbt.remainingSeconds!)}' : ''}',
            ),
          const SizedBox(height: 6),
          _Line(navigationLinkText(link), muted: true),
        ],
      ),
    );
  }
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
  const _Line(this.text, {this.bold = false, this.muted = false});

  final String text;
  final bool bold;
  final bool muted;

  @override
  Widget build(BuildContext context) => Text(
    text,
    softWrap: true,
    style: TextStyle(
      fontSize: bold ? 16 : (muted ? 12 : 13),
      fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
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
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: child,
    ),
  );
}
