import 'package:flutter/foundation.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';

const vehicleSupportNames = <String, String>{
  'independentLateralControl': '독립 조향 보조',
  'openpilotLongitudinalApplied': '가감속 제어',
  'blindSpotMonitor': '방향지시등 연동 자동 차선 변경',
  'blinkerOutput': '자동 방향지시등',
};

@immutable
class VehicleSupportSnapshot {
  VehicleSupportSnapshot({
    required List<String> featureIds,
    required this.checkedAt,
    required this.identity,
    this.label = '마지막 연결한 콤마 기준',
    bool fullyKnown = true,
    this.vehicleInfo,
  }) : fullyKnown = vehicleInfo?.fullyKnown ?? fullyKnown,
       featureIds = List.unmodifiable(
         vehicleInfo == null ? featureIds : <String>[],
       );

  final VehicleInfoSnapshot? vehicleInfo;
  final List<String> featureIds;
  List<String> get features => List.unmodifiable(
    vehicleInfo != null
        ? vehicleInfo!.supportedFeatures
                  ?.where(
                    (entry) => entry.state == VehicleFeatureState.supported,
                  )
                  .map((entry) => entry.displayName) ??
              const <String>[]
        : [for (final id in featureIds) ?vehicleSupportNames[id]],
  );
  final DateTime checkedAt;

  /// Certificate pin of the comma; NOT proof of a particular vehicle/VIN.
  final String identity;
  final String? label;
  final bool fullyKnown;

  Map<String, Object?> toJson() => {
    'version': vehicleInfo == null ? 1 : 2,
    if (vehicleInfo != null) 'vehicleInfo': vehicleInfo!.toJson(),
    'featureIds': featureIds,
    'checkedAt': checkedAt.toUtc().toIso8601String(),
    'identity': identity,
    'fullyKnown': fullyKnown,
  };

  static VehicleSupportSnapshot? fromJson(Object? raw) {
    if (raw is! Map || (raw['version'] != 1 && raw['version'] != 2)) {
      return null;
    }
    final identity = raw['identity'];
    final ids = raw['featureIds'];
    final date = raw['checkedAt'];
    final known = raw['fullyKnown'];
    if (identity is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(identity) ||
        ids is! List ||
        ids.any((id) => !vehicleSupportNames.containsKey(id)) ||
        ids.toSet().length != ids.length ||
        date is! String ||
        known is! bool ||
        (raw['version'] == 1 && known != true)) {
      return null;
    }
    final checkedAt = DateTime.tryParse(date);
    if (checkedAt == null) return null;
    VehicleInfoSnapshot? info;
    if (raw['version'] == 2) {
      try {
        info = VehicleInfoSnapshot.fromJson(raw['vehicleInfo']);
      } on FormatException {
        return null;
      }
      if (known != info.fullyKnown) return null;
      // v2 must never fall back to old IDs when the API explicitly says unknown.
      if (ids.isNotEmpty) return null;
    }
    return VehicleSupportSnapshot(
      vehicleInfo: info,
      fullyKnown: known,
      featureIds: ids.cast<String>(),
      checkedAt: checkedAt,
      identity: identity,
    );
  }
}

/// Missing, conflicting and future states remain unknown. Explicit
/// unsupported states are authoritative negative evidence.
({List<String> featureIds, List<String> features, bool fullyKnown})
extractVehicleSupport(KovaParamsDocument? document) {
  final conditions = <String, Set<String>>{};
  if (document != null) {
    for (final setting in document.settings.values.where((s) => !s.hidden)) {
      for (final dependency in setting.dependencies) {
        final id = dependency.condition;
        if (id != null) (conditions[id] ??= {}).add(dependency.state);
      }
    }
  }
  final ids = <String>[];
  var fullyKnown = true;
  for (final id in vehicleSupportNames.keys) {
    final states = conditions[id];
    final accepted = id == 'openpilotLongitudinalApplied'
        ? const {'met', 'unmet', 'pendingRestart'}
        : const {'met'};
    if (states != null &&
        states.isNotEmpty &&
        states.every(accepted.contains)) {
      ids.add(id);
    } else if (states == null ||
        states.length != 1 ||
        !states.contains('unsupported')) {
      fullyKnown = false;
    }
  }
  return (
    featureIds: List.unmodifiable(ids),
    features: List.unmodifiable(ids.map((id) => vehicleSupportNames[id]!)),
    fullyKnown: fullyKnown,
  );
}
