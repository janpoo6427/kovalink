import 'package:flutter/material.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';

/// Compatibility helper: support is not a saved on/off preference.
List<String> supportedParkFeatures(KovaParamsDocument? document) =>
    extractVehicleSupport(document).features;

/// Last confirmed support snapshot, never a claim about current activation.
class ParkVehicleFeatures extends StatelessWidget {
  const ParkVehicleFeatures({
    this.document,
    this.snapshot,
    this.demo = false,
    this.connected = false,
    this.storageError,
    super.key,
  });
  final KovaParamsDocument? document;
  final VehicleSupportSnapshot? snapshot;
  final bool demo;
  final bool connected;
  final String? storageError;

  @override
  Widget build(BuildContext context) {
    final features = snapshot?.features ?? supportedParkFeatures(document);
    final known = snapshot != null || document != null;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        key: const ValueKey('park-vehicle-features'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!connected && !demo) ...[
            const Text(
              '콤마 미연결',
              key: ValueKey('offline-showroom-status'),
              style: TextStyle(color: Color(0xFFCBD3DF), fontSize: 12),
            ),
            const SizedBox(height: 8),
          ],
          ActionChip(
            key: const ValueKey('vehicle-support-chip'),
            avatar: const Icon(Icons.fact_check_outlined, size: 18),
            label: Text('차량 지원 기능(${features.length})'),
            tooltip: '마지막 확인한 차량 지원 기능 보기',
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (context) => FractionallySizedBox(
                heightFactor: .65,
                child: ListView(
                  key: const ValueKey('vehicle-support-details'),
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                  children: [
                    Text(
                      '차량 지원 기능(${features.length})',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    const Text('지원 여부이며, 현재 켜짐·꺼짐이나 작동 상태가 아닙니다.'),
                    const SizedBox(height: 8),
                    if (snapshot case final saved?) ...[
                      Text('마지막 확인: ${_date(saved.checkedAt)}'),
                      if (saved.label case final label?) Text(label),
                      Text(
                        storageError == null
                            ? '저장된 콤마 연결 정보 · 다음 연결 시 갱신'
                            : '이번 앱 실행에서 확인한 정보 · 저장 실패',
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (!known)
                      const Text(
                        '아직 확인한 정보가 없습니다. 콤마 연결 후 지원 기능을 저장합니다. 0은 미지원 판정이 아닙니다.',
                      )
                    else if (features.isEmpty)
                      const Text(
                        '마지막 응답에서 지원이 확인된 기능이 없습니다. 확인 불가 항목은 개수에 포함하지 않습니다.',
                      )
                    else
                      for (final name in features)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.check_circle_outline),
                          title: Text(name),
                        ),
                    if (!connected && known)
                      Text(
                        storageError == null
                            ? '콤마 미연결 · 저장된 정보입니다.'
                            : '콤마 미연결 · 앱을 종료하면 이 정보가 유지되지 않을 수 있습니다.',
                      ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('닫기'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            known
                ? (connected
                      ? '마지막 확인 정보'
                      : (storageError == null
                            ? '마지막 연결 정보 저장됨'
                            : '지원 정보 저장 실패'))
                : (demo ? '차량 연결 후 자동으로 표시됩니다' : '콤마 연결 후 확인 · 아직 미확인'),
            style: const TextStyle(color: Color(0xFFCBD3DF), fontSize: 12),
          ),
        ],
      ),
    );
  }

  static String _date(DateTime value) {
    final d = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}.${two(d.month)}.${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}
