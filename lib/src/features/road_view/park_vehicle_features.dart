import 'package:kovalink/src/features/road_view/feature_activity.dart';
import 'package:kovalink/src/features/road_view/vehicle_info_details.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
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
    this.telemetryUnavailable = false,
    this.storageError,
    this.liveDocument,
    this.liveFresh = false,
    this.liveUpdates,
    this.currentPanel,
    this.runtimeScene,
    super.key,
  });
  final KovaParamsDocument? document;
  final VehicleSupportSnapshot? snapshot;
  final bool demo;
  final bool connected;
  final bool telemetryUnavailable;
  final String? storageError;
  final KovaParamsDocument? liveDocument;
  final bool liveFresh;
  final Listenable? liveUpdates;
  final ParkVehicleFeatures Function()? currentPanel;

  /// Current telemetry only; never populated from the saved support snapshot.
  final RoadScene? runtimeScene;

  @override
  Widget build(BuildContext context) {
    final features = snapshot?.features ?? supportedParkFeatures(document);
    final hasObservation = snapshot != null || document != null;
    final label = snapshot?.vehicleInfo?.selectedVehicleName;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Material(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: .96),
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('vehicle-support-chip'),
        onTap: () => showDetails(context),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            key: const ValueKey('park-vehicle-features'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '차량 정보',
                style: TextStyle(
                  color: muted,
                  fontSize: 11,
                  letterSpacing: 2,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label == null || label.isEmpty ? '내 차량' : label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  letterSpacing: -.5,
                ),
              ),
              const SizedBox(height: 12),
              if ((!connected || telemetryUnavailable) && !demo) ...[
                Text(
                  telemetryUnavailable ? '주행 데이터 수신 중단 · 오프라인 쇼룸' : '콤마 미연결',
                  key: const ValueKey('offline-showroom-status'),
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                const SizedBox(height: 8),
              ],
              if (connected &&
                  !demo &&
                  !telemetryUnavailable &&
                  runtimeScene?.telemetryFresh == true &&
                  runtimeScene?.drivingModel?.displayText != null) ...[
                Text(
                  runtimeScene!.drivingModel!.displayText!,
                  key: const ValueKey('live-driving-model'),
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '차량 지원 기능(${features.length})',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.arrow_forward_rounded, size: 20, color: muted),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                hasObservation
                    ? (connected
                          ? '마지막 확인 정보'
                          : (storageError == null
                                ? '마지막 연결 정보 저장됨'
                                : '지원 정보 저장 실패'))
                    : (demo ? '차량 연결 후 자동으로 표시됩니다' : '콤마 연결 후 확인 · 아직 미확인'),
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> showDetails(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StreamBuilder<int>(
        stream: Stream<int>.periodic(const Duration(seconds: 1), (n) => n),
        builder: (context, _) => liveUpdates == null
            ? (currentPanel?.call() ?? this)._details(context)
            : AnimatedBuilder(
                animation: liveUpdates!,
                builder: (context, _) =>
                    (currentPanel?.call() ?? this)._details(context),
              ),
      ),
    );
  }

  Widget _details(BuildContext context) {
    final features = snapshot?.features ?? supportedParkFeatures(document);
    final hasObservation = snapshot != null || document != null;
    final fullyKnown = snapshot?.fullyKnown ?? false;
    final info = snapshot?.vehicleInfo;
    final entries =
        info?.supportedFeatures ??
        [
          // Preserve dated legacy cache entries without inferring new support.
          for (final id in snapshot?.featureIds ?? const <String>[])
            VehicleSupportedFeature(
              id: id,
              name: vehicleSupportNames[id],
              state: VehicleFeatureState.supported,
            ),
        ];
    return FractionallySizedBox(
      heightFactor: .65,
      child: ListView(
        key: const ValueKey('vehicle-support-details'),
        padding: EdgeInsets.fromLTRB(
          24,
          0,
          24,
          28 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Text(
            '차량 지원 기능(${features.length})',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          const Text(
            '아래로 스크롤하여 차량·모델·지원 기능을 확인하세요.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 12),
          const Text(
            '목록은 차량 지원 여부입니다. 초록 체크는 최근 차량 응답에서 작동이 확인된 경우에만 표시합니다. 선택값과 실제 작동은 다릅니다.',
          ),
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
          VehicleInfoDetails(
            selectedVehicleName: info?.selectedVehicleName,
            vehicleSourceText: info?.vehicleSourceLabel ?? '출처 확인 안 됨',
            localModelText: info?.localModel.displayText ?? '확인 안 됨',
            bigModelText: info?.bigModel.displayText ?? '확인 안 됨',
            localProvenanceText: info?.localModel.provenance?.detailsText,
            bigProvenanceText: info?.bigModel.provenance?.detailsText,
          ),
          if (!fullyKnown)
            const Text(
              '일부 또는 전체 지원 여부를 확인하지 못했습니다. 확인된 기능만 집계하며, 0은 미지원 판정이 아닙니다.',
            ),
          if (fullyKnown && features.isEmpty)
            const Text('마지막 응답에서 지원이 확인된 기능이 없습니다. 확인 불가 항목은 개수에 포함하지 않습니다.'),
          for (final entry in entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(entry.displayName),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(switch (entry.state) {
                    VehicleFeatureState.supported => '지원',
                    VehicleFeatureState.unsupported => '미지원',
                    VehicleFeatureState.unknown => '지원 여부 확인 불가',
                  }),
                  if (entry.guide case final guide?)
                    Text(
                      guide.resolve(defaultLocale: liveDocument?.defaultLocale),
                    )
                  else if (entry.reason case final reason?)
                    Text(reason),
                  FeatureActivity(
                    id: entry.id,
                    setting: liveDocument?.setting(entry.id),
                    fresh: liveFresh,
                    locale: liveDocument?.defaultLocale,
                  ),
                ],
              ),
            ),
          if (!connected && hasObservation)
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
    );
  }

  static String _date(DateTime value) {
    final d = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}.${two(d.month)}.${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}
