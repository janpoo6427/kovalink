import 'package:flutter/material.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';

/// Runtime evidence only: support, saved values and write success are not activity.
bool settingIsRunning(KovaParamSetting? setting, {required bool fresh}) {
  if (!fresh ||
      setting == null ||
      setting.runtimeStates.isEmpty ||
      setting.availability != KovaAvailability.available ||
      (setting.applyState != null && setting.applyState != 'applied') ||
      setting.dependencies.any((d) => d.state != 'met') ||
      ((setting.type == KovaParamType.boolean || setting.numericSwitch) &&
          !setting.isToggleOn(setting.appliedValue ?? setting.value))) {
    return false;
  }
  return setting.runtimeStates.every((state) => state.state == 'active');
}

class FeatureActivity extends StatelessWidget {
  const FeatureActivity({
    required this.id,
    required this.setting,
    required this.fresh,
    this.locale,
    super.key,
  });
  final String id;
  final KovaParamSetting? setting;
  final bool fresh;
  final String? locale;
  @override
  Widget build(BuildContext context) {
    final s = setting;
    final running = settingIsRunning(s, fresh: fresh);
    final states = s?.runtimeStates.map((e) => e.state).toSet() ?? <String>{};
    final stateLabel = !fresh
        ? '현재 상태 확인 불가'
        : states.length != 1
        ? '작동 확인 안 됨'
        : switch (states.single) {
            'off' => '꺼짐',
            'waiting' => '대기',
            'paused' => '일시중지',
            'preparing' => '준비 중',
            'awaitingAuthority' => '제어 권한 대기',
            'manualRequired' => '수동 재개 필요',
            'unsupported' => '미지원',
            _ => '작동 확인 안 됨',
          };
    final selected = s == null
        ? '확인 불가'
        : s.describe(s.value, defaultLocale: locale);
    return Row(
      children: [
        Icon(
          Icons.check_circle_outline,
          key: ValueKey('feature-activity-$id'),
          color: running
              ? const Color(0xFF1E9E6A)
              : Theme.of(context).colorScheme.onSurfaceVariant,
          size: 20,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '선택값: $selected${!fresh && s != null ? ' (이전 수신값)' : ''} · ${running ? '작동 중' : stateLabel}',
            key: ValueKey('feature-selected-$id'),
          ),
        ),
      ],
    );
  }
}
