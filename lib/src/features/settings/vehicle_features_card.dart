import 'dart:async';
import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/features/road_view/feature_activity.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

/// Read-only summary. Configured values, runtime states and missing telemetry
/// are distinct; an empty object list never implies radar is disabled.
class VehicleFeaturesCard extends StatefulWidget {
  const VehicleFeaturesCard({
    required this.gateway,
    required this.settings,
    super.key,
  });
  final GatewayController gateway;
  final KovaParamsController settings;

  @override
  State<VehicleFeaturesCard> createState() => _VehicleFeaturesCardState();
}

class _VehicleFeaturesCardState extends State<VehicleFeaturesCard> {
  Timer? _clock;
  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.gateway, widget.settings]),
    builder: (context, _) {
      final g = widget.gateway;
      final k = widget.settings;
      final now = DateTime.now();
      final at = g.lastTelemetryAt;
      final telemetryAge = at == null ? null : now.difference(at);
      final fresh =
          g.mode == GatewayMode.live &&
          telemetryAge != null &&
          !telemetryAge.isNegative &&
          telemetryAge <= const Duration(seconds: 5);
      final readAt = k.lastReadAt;
      final settingsAge = readAt == null ? null : now.difference(readAt);
      final settingsFresh =
          k.status == KovaLinkStatus.connected &&
          settingsAge != null &&
          !settingsAge.isNegative &&
          settingsAge <= const Duration(seconds: 6);
      final runtimeFresh = fresh && settingsFresh;
      final lane = fresh ? g.scene.autoLaneChange : null;
      final doc = k.status == KovaLinkStatus.connected ? k.document : null;
      final laneSetting = doc?.setting('steering.lane_change_mode');
      // Telemetry mode/setting is a saved preference, not an applied value.
      // Only an explicit appliedValue from the current settings document may
      // be described as applied; never substitute value for a missing one.
      final appliedLane = runtimeFresh ? laneSetting?.appliedValue : null;
      final states = <String, KovaParamDependency>{};
      if (doc != null) {
        for (final setting in doc.settings.values.where((s) => !s.hidden)) {
          for (final state in setting.runtimeStates) {
            final name = state.title.resolve(defaultLocale: doc.defaultLocale);
            states['${state.condition ?? name}:${state.state}'] = state;
          }
        }
      }
      final accent = Theme.of(context).colorScheme.primary;
      return Card(
        key: const ValueKey('vehicle-features-card'),
        margin: const EdgeInsets.symmetric(vertical: 12),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(Icons.auto_awesome_outlined, color: accent),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '차량 기능 상태',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                fresh
                    ? '차량에서 받은 상태'
                    : g.mode == GatewayMode.demo
                    ? '데모 · 실제 차량 상태 아님'
                    : '차량 정보 기다리는 중',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              _FeatureTile(
                icon: Icons.alt_route,
                title: '차선 변경',
                label:
                    '현재 적용 · ${appliedLane == null ? '확인 불가' : laneSetting!.describe(appliedLane, defaultLocale: doc?.defaultLocale)}',
                highlighted: settingIsRunning(laneSetting, fresh: runtimeFresh),
                detail:
                    '저장된 설정 · ${laneSetting == null ? '확인 불가' : laneSetting.describe(laneSetting.value, defaultLocale: doc?.defaultLocale)}\n'
                    '${lane == null ? '차량 정보 기다리는 중' : '현재 동작 · ${laneChangeStateText(lane)}\n켜짐 상태여도 차선 변경이 안 될 수 있습니다.'}',
              ),
              _FeatureTile(
                icon: Icons.visibility_outlined,
                title: '사각지대 감지',
                label: switch (lane?.blindSpotFresh) {
                  true => '신호 수신',
                  false => '신호 오래됨',
                  _ => '확인할 수 없음',
                },
                highlighted: lane?.blindSpotFresh == true,
                detail: lane?.blindSpotFresh == true
                    ? '왼쪽 ${_blind(lane?.blindSpotLeft)} · 오른쪽 ${_blind(lane?.blindSpotRight)}\n좌우 경고만 표시하며, 물체 위치는 알 수 없습니다.'
                    : '신호가 없어 감지 상태를 알 수 없습니다.',
              ),
              const _FeatureTile(
                icon: Icons.radar,
                title: '레이더 트랙',
                label: '확인할 수 없음',
                detail: '레이더 정보를 받지 못해 작동 여부를 알 수 없습니다.',
              ),
              for (final state in states.values)
                _FeatureTile(
                  icon: Icons.settings_input_component_outlined,
                  title: state.title.resolve(defaultLocale: doc?.defaultLocale),
                  label: runtimeFresh
                      ? runtimeFeatureLabel(state.state)
                      : '현재 상태 확인 불가',
                  highlighted: runtimeFresh && state.state == 'active',
                  detail: runtimeFresh ? '' : '이전 정보 · 현재 상태 확인 중',
                ),
              if (states.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    '추가 기능의 작동 정보가 없습니다.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

String _blind(bool? value) => switch (value) {
  true => '감지',
  false => '경고 없음',
  null => '미확인',
};
String runtimeFeatureLabel(String value) => switch (value) {
  'active' => '사용 중',
  'off' => '꺼짐',
  'preparing' => '준비 중',
  'waiting' => '대기',
  'awaitingAuthority' => '제어 권한 대기',
  'paused' => '일시중지',
  'manualRequired' => '수동 재개 필요',
  'unsupported' => '이 차량에서 미지원',
  _ => '확인할 수 없음',
};

class _FeatureTile extends StatelessWidget {
  const _FeatureTile({
    required this.icon,
    required this.title,
    required this.label,
    required this.detail,
    this.highlighted = false,
  });
  final IconData icon;
  final String title, label, detail;
  final bool highlighted;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tint = highlighted ? colors.primary : colors.onSurfaceVariant;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tint.withValues(alpha: .14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 21, color: tint),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: tint.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: tint,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 9),
            Text(
              detail,
              style: TextStyle(
                color: colors.onSurfaceVariant,
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
