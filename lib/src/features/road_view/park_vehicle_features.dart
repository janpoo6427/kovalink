import 'package:flutter/material.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';

/// Only vehicle conditions evaluated by the gateway, never saved preferences,
/// object counts or setting availability. Unknown/unsupported are not listed.
List<String> supportedParkFeatures(KovaParamsDocument? document) {
  if (document == null) return const [];
  final conditions = <String, Set<String>>{};
  for (final setting in document.settings.values.where((s) => !s.hidden)) {
    for (final dependency in setting.dependencies) {
      final id = dependency.condition;
      if (id != null) (conditions[id] ??= {}).add(dependency.state);
    }
  }
  bool supported(String id, Set<String> accepted) {
    final values = conditions[id];
    return values != null &&
        values.isNotEmpty &&
        values.every(accepted.contains);
  }

  return [
    if (supported('independentLateralControl', const {'met'})) '독립 조향 보조',
    if (supported('openpilotLongitudinalApplied', const {
      'met',
      'unmet',
      'pendingRestart',
    }))
      '가감속 제어',
    if (supported('blindSpotMonitor', const {'met'})) '자동 차선 변경',
    if (supported('blinkerOutput', const {'met'})) '자동 방향지시등',
  ];
}

class ParkVehicleFeatures extends StatelessWidget {
  const ParkVehicleFeatures({
    required this.document,
    this.demo = false,
    super.key,
  });
  final KovaParamsDocument? document;
  final bool demo;

  @override
  Widget build(BuildContext context) {
    final features = supportedParkFeatures(document);
    return Column(
      key: const ValueKey('park-vehicle-features'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '지원 기능',
          style: TextStyle(
            color: Color(0xFFF1F4FA),
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        if (features.isEmpty)
          Text(
            demo ? '차량 연결 후 자동으로 표시됩니다' : '차량 지원 정보 확인 중',
            style: const TextStyle(
              color: Color(0xFFADB8C9),
              fontSize: 12,
              height: 1.4,
            ),
          )
        else
          Wrap(
            spacing: 12,
            runSpacing: 9,
            children: [
              for (final name in features)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.check_circle_outline,
                      color: Color(0xFF7EDBCE),
                      size: 15,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      name,
                      style: const TextStyle(
                        color: Color(0xFFDFE6EF),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
            ],
          ),
      ],
    );
  }
}
