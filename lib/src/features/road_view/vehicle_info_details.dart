import 'package:flutter/material.dart';

/// Read-only names reported by the comma, not the app's 3D vehicle pack or
/// model settings selected for a future restart.
class VehicleInfoDetails extends StatelessWidget {
  const VehicleInfoDetails({
    this.selectedVehicleName,
    this.vehicleSourceText = '출처 확인 안 됨',
    this.localModelText = '확인 안 됨',
    this.bigModelText = '확인 안 됨',
    super.key,
  });
  final String? selectedVehicleName;
  final String vehicleSourceText;
  final String localModelText;
  final String bigModelText;

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('vehicle-info-details'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(height: 24),
      _entry(context, '인식된 차량', selectedVehicleName ?? '확인 안 됨'),
      Text(vehicleSourceText, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 12),
      _entry(context, '로컬 모델', localModelText),
      _entry(context, '빅모델', bigModelText),
      Text(
        '모델 상태는 마지막 연결 때 확인한 정보입니다. 선택된 파일이나 다음 실행 설정을 실행 중인 모델명으로 표시하지 않습니다.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const Divider(height: 24),
    ],
  );

  Widget _entry(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        SelectableText(value, style: Theme.of(context).textTheme.bodyLarge),
      ],
    ),
  );
}
