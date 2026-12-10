import 'fresh_road/fresh_presentation_catalog.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';

/// Independent preview composition. All status text comes from the input.
class FreshRoadFrame extends StatelessWidget {
  const FreshRoadFrame({
    super.key,
    required this.scene,
    required this.night,
    this.syntheticStyles,
  });
  final RoadScene scene;
  final bool night;
  final Map<int, FreshPresentationStyle>? syntheticStyles;
  @override
  Widget build(BuildContext context) {
    final ink = night ? const Color(0xffeef1f5) : const Color(0xff202832);
    final muted = night ? const Color(0xff9aa5b3) : const Color(0xff7a8490);
    final valid = scene.telemetryFresh;
    final navigation = valid && scene.navigationReported ? scene.tbt : null;
    final alerts = valid && scene.navigationReported
        ? scene.roadAlerts
              .where((a) => a.distanceMeters.isFinite && a.distanceMeters >= 0)
              .toList()
        : <RoadAlert>[];

    final label = !valid
        ? 'DATA UNAVAILABLE'
        : !scene.engagementKnown
        ? 'STATUS UNKNOWN'
        : scene.engaged
        ? 'ASSIST ACTIVE'
        : 'MANUAL';
    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: syntheticStyles != null && valid
                ? FreshRoadPainter.syntheticPreview(
                    scene: scene,
                    night: night,
                    styles: syntheticStyles!,
                  )
                : FreshRoadPainter(
                    scene: valid ? scene : RoadScene.unavailable,
                    night: night,
                  ),
          ),
        ),
        Positioned(
          top: 24,
          left: 28,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    valid ? scene.speedKph.round().toString() : '—',
                    style: TextStyle(
                      fontSize: 64,
                      height: 1,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -3,
                      color: ink,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 10, bottom: 6),
                    child: Text(
                      'km/h',
                      style: TextStyle(fontSize: 14, color: muted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                label,
                style: TextStyle(
                  color: valid && scene.engaged
                      ? const Color(0xff2878de)
                      : muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 8),
              if (valid)
                Text(
                  'SET  ${scene.setSpeedKph.round()}  ·  GEAR ${scene.gear.name.toUpperCase()}',
                  style: TextStyle(fontSize: 15, color: ink),
                ),
            ],
          ),
        ),
        Positioned(
          right: 24,
          top: 28,
          child: Text(
            'KOVA / ROAD',
            style: TextStyle(
              color: muted,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 2,
            ),
          ),
        ),
        if (navigation != null || alerts.isNotEmpty)
          Positioned(
            right: 24,
            top: 64,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: (night ? const Color(0xff202832) : Colors.white)
                      .withValues(alpha: .94),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (navigation != null) ...[
                        Text(
                          _maneuver(navigation.maneuver),
                          style: TextStyle(
                            color: ink,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (navigation.distanceMeters.isFinite &&
                            navigation.distanceMeters >= 0)
                          Text(
                            '${navigation.distanceMeters.round()} m',
                            style: TextStyle(color: ink, fontSize: 24),
                          ),
                        if (navigation.roadName?.isNotEmpty == true)
                          Text(
                            navigation.roadName!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: muted, fontSize: 12),
                          ),
                      ],
                      for (final alert in alerts) ...[
                        const SizedBox(height: 8),
                        Text(
                          '${_alert(alert.kind)} · ${alert.distanceMeters.round()} m',
                          style: TextStyle(color: ink, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          bottom: 16,
          left: 28,
          child: Text(
            'DESIGN PREVIEW · SYNTHETIC DATA',
            style: TextStyle(color: muted, fontSize: 10, letterSpacing: 1),
          ),
        ),
      ],
    );
  }
}

String _maneuver(TbtManeuver value) => switch (value) {
  TbtManeuver.straight => '직진',
  TbtManeuver.turnLeft => '좌회전',
  TbtManeuver.turnRight => '우회전',
  TbtManeuver.slightLeft => '왼쪽 방향',
  TbtManeuver.slightRight => '오른쪽 방향',
  TbtManeuver.uTurn => '유턴',
  TbtManeuver.arrive => '목적지',
  TbtManeuver.unknown => '방향 정보 없음',
};
String _alert(RoadAlertKind value) => switch (value) {
  RoadAlertKind.speedCamera => '단속 카메라',
  RoadAlertKind.sectionCamera => '구간 단속',
  RoadAlertKind.tollgate => '요금소',
  RoadAlertKind.schoolZone => '어린이 보호구역',
  RoadAlertKind.unknown => '도로 알림',
};
