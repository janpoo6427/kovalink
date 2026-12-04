import 'package:flutter/foundation.dart';
import 'package:kovalink/src/models/model_identity.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';

enum VehicleModelState {
  running,
  loaded,
  notRunning,
  loading,
  failed,
  notDetected,
  notBuilt,
  unknown,
}

enum VehicleFeatureState { supported, unsupported, unknown }

String? _text(Object? value, {int limit = 160}) {
  if (value == null) return null;
  if (value is! String || value.length > limit) {
    throw const FormatException('Invalid vehicle info text');
  }
  final clean = value
      .replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]'), '')
      .trim();
  return clean.isEmpty ? null : clean;
}

LocalizedText? _guide(Object? raw) {
  if (raw == null) return null;
  if (raw is! Map) throw const FormatException('Invalid feature guide');
  final values = <String, String>{};
  for (final locale in const ['ko', 'en']) {
    final text = _text(raw[locale], limit: 8192);
    if (text != null) values[locale] = text;
  }
  return values.isEmpty ? null : LocalizedText(Map.unmodifiable(values));
}

@immutable
class VehicleRunningModel {
  const VehicleRunningModel({
    required this.state,
    this.name,
    this.label = ModelDisplayName.unknown,
    this.provenance,
  });
  final VehicleModelState state;
  final String? name;
  final ModelDisplayName label;
  final ModelProvenance? provenance;
  String? get displayName => label.displayName;
  String get nameStatus => label.nameStatus;
  String? get _identity => displayName == null ? name : '$displayName · $name';
  String get displayText => switch (state) {
    VehicleModelState.running =>
      name == null ? '실행 중 · 이름 확인 안 됨' : '$_identity · 실행 중',
    VehicleModelState.loaded =>
      name == null ? '로드됨 · 실행 아님' : '$_identity · 로드됨 · 실행 아님',
    VehicleModelState.notRunning => '미실행',
    VehicleModelState.loading => '로딩 중 · 실행 아님',
    VehicleModelState.failed => '실행 실패',
    VehicleModelState.notDetected => '감지 안 됨',
    VehicleModelState.notBuilt => '빌드 안 됨',
    VehicleModelState.unknown => '확인 안 됨',
  };
  static VehicleRunningModel fromJson(
    Object? raw, {
    required String slot,
    required String running,
    required bool fresh,
    required bool conflict,
  }) {
    if (raw == null) {
      return const VehicleRunningModel(state: VehicleModelState.unknown);
    }
    if (raw is! Map) throw const FormatException('Invalid runtime model');
    var state = switch (raw['state']) {
      'running' => VehicleModelState.running,
      'loaded' when slot == 'local' => VehicleModelState.loaded,
      'not_loaded' => VehicleModelState.notRunning,
      'loading' when slot == 'big' => VehicleModelState.loading,
      'failed' when slot == 'big' => VehicleModelState.failed,
      'not_detected' when slot == 'big' => VehicleModelState.notDetected,
      'not_built' when slot == 'big' => VehicleModelState.notBuilt,
      _ => VehicleModelState.unknown,
    };
    final name = _text(raw['name']);
    // A filename or one running flag alone is not runtime evidence. Keep
    // non-running diagnostic states even when modelV2 is absent offroad.
    if (conflict ||
        (state == VehicleModelState.running && (!fresh || running != slot))) {
      state = VehicleModelState.unknown;
    }
    final eligible =
        fresh &&
        !conflict &&
        name != null &&
        (state == VehicleModelState.running ||
            state == VehicleModelState.loaded);
    final label = ModelDisplayName.fromJson(raw, eligible: eligible);
    final provenance = ModelProvenance.fromJson(raw['provenance']);
    return VehicleRunningModel(
      state: state,
      label: label,
      provenance: eligible ? provenance : null,
      name:
          state == VehicleModelState.running ||
              state == VehicleModelState.loaded
          ? name
          : null,
    );
  }

  Map<String, Object?> toJson() => {
    // Preserve the legacy cache shape when no new metadata was accepted.
    if (displayName != null || provenance != null) ...label.toJson(),
    if (provenance != null) 'provenance': provenance!.toJson(),
    'state': switch (state) {
      VehicleModelState.notRunning => 'not_loaded',
      VehicleModelState.notDetected => 'not_detected',
      VehicleModelState.notBuilt => 'not_built',
      _ => state.name,
    },
    'name':
        state == VehicleModelState.running || state == VehicleModelState.loaded
        ? name
        : null,
  };
}

@immutable
class VehicleSupportedFeature {
  const VehicleSupportedFeature({
    required this.id,
    this.name,
    required this.state,
    this.reason,
    this.guide,
  });
  final String id;
  final String? name;
  final VehicleFeatureState state;
  final String? reason;
  final LocalizedText? guide;
  String get displayName =>
      name ??
      id
          .replaceAll(RegExp(r'[_:.-]+'), ' ')
          .replaceAllMapped(
            RegExp(r'([a-z0-9])([A-Z])'),
            (m) => '${m[1]} ${m[2]}',
          );
  Map<String, Object?> toJson() => {
    'id': id,
    if (name != null) 'name': name,
    'state': state.name,
    'reason': reason,
    if (guide != null) 'guide': guide!.values,
  };
}

@immutable
class VehicleInfoSnapshot {
  VehicleInfoSnapshot({
    this.selectedVehicleName,
    this.vehicleSource = 'unknown',
    List<VehicleSupportedFeature>? supportedFeatures,
    this.running = 'unknown',
    this.modelV2Fresh = false,
    this.label = ModelDisplayName.unknown,
    required this.localModel,
    required this.bigModel,
  }) : supportedFeatures = supportedFeatures == null
           ? null
           : List.unmodifiable(supportedFeatures);
  final String? selectedVehicleName;
  final String vehicleSource;
  String get vehicleSourceLabel => switch (vehicleSource) {
    'auto_fingerprint' => '자동 인식한 차량',
    'last_route' => '마지막 주행에서 인식한 차량',
    _ => '출처 확인 안 됨',
  };

  /// Retain/display all states; count only explicitly supported entries.
  /// null = no authoritative list; [] = confirmed empty list.
  final List<VehicleSupportedFeature>? supportedFeatures;
  bool get fullyKnown =>
      supportedFeatures != null &&
      supportedFeatures!.every((f) => f.state != VehicleFeatureState.unknown);
  final String running;
  final bool modelV2Fresh;
  final ModelDisplayName label;
  String? get displayName => label.displayName;
  String get nameStatus => label.nameStatus;
  final VehicleRunningModel localModel;
  final VehicleRunningModel bigModel;

  factory VehicleInfoSnapshot.fromJson(Object? raw) {
    // HTTP 200 JSON null is an authoritative unknown observation, not legacy.
    raw ??= <String, Object?>{'schemaVersion': 1};
    if (raw is! Map ||
        raw['schemaVersion'] is! int ||
        raw['schemaVersion'] != 1) {
      throw const FormatException('Unsupported vehicle info schema');
    }
    final features = raw['supportedFeatures'];
    if (features != null && (features is! List || features.length > 64)) {
      throw const FormatException('Invalid supported features');
    }
    final entries = <VehicleSupportedFeature>[];
    final ids = <String>{};
    if (features is List) {
      for (final feature in features) {
        if (feature is! Map) throw const FormatException('Invalid feature');
        final id = feature['id'];
        if (id is! String ||
            !RegExp(r'^[A-Za-z0-9_.:-]{1,80}$').hasMatch(id) ||
            !ids.add(id)) {
          throw const FormatException('Invalid feature');
        }
        entries.add(
          VehicleSupportedFeature(
            id: id,
            name: _text(feature['name']),
            state: switch (feature['state']) {
              'supported' => VehicleFeatureState.supported,
              'unsupported' => VehicleFeatureState.unsupported,
              _ => VehicleFeatureState.unknown,
            },
            reason: _text(feature['reason'], limit: 1024),
            guide: _guide(feature['guide']),
          ),
        );
      }
    }
    final models = raw['models'];
    if (models != null && models is! Map) {
      throw const FormatException('Invalid models');
    }
    final map = models as Map?;
    final running = switch (map?['running']) {
      'local' => 'local',
      'big' => 'big',
      'none' => 'none',
      _ => 'unknown',
    };
    final fresh = map?['modelV2Fresh'] == true;
    if (map?['modelV2Fresh'] != null && map!['modelV2Fresh'] is! bool) {
      throw const FormatException('Invalid model freshness');
    }
    final local = map?['local'];
    final big = map?['big'];
    if ((local != null && local is! Map) || (big != null && big is! Map)) {
      throw const FormatException('Invalid runtime model');
    }
    final localRunning = (local as Map?)?['state'] == 'running';
    final bigRunning = (big as Map?)?['state'] == 'running';
    final conflict =
        (localRunning && bigRunning) ||
        (localRunning && running != 'local') ||
        (bigRunning && running != 'big') ||
        (running == 'local' && !localRunning) ||
        (running == 'big' && !bigRunning);
    final active = (running == 'local'
        ? local
        : running == 'big'
        ? big
        : null);
    final activeLabel = ModelDisplayName.fromJson(
      active ?? {},
      eligible: fresh && !conflict && _text(active?['name']) != null,
    );
    final reportedLabel = ModelDisplayName.fromJson(
      map ?? {},
      eligible: fresh && !conflict && activeLabel.displayName != null,
    );
    // Summary cannot override the per-slot evidence or disagree with it.
    final label = reportedLabel.displayName == activeLabel.displayName
        ? reportedLabel
        : ModelDisplayName.unknown;
    return VehicleInfoSnapshot(
      label: label,
      selectedVehicleName: _text(raw['selectedVehicleName']),
      vehicleSource: switch (raw['vehicleSource']) {
        'auto_fingerprint' => 'auto_fingerprint',
        'last_route' => 'last_route',
        _ => 'unknown',
      },
      supportedFeatures: features == null ? null : entries,
      running: conflict || (!fresh && (running == 'local' || running == 'big'))
          ? 'unknown'
          : running,
      modelV2Fresh: fresh,
      localModel: VehicleRunningModel.fromJson(
        local,
        slot: 'local',
        running: running,
        fresh: fresh,
        conflict: conflict,
      ),
      bigModel: VehicleRunningModel.fromJson(
        big,
        slot: 'big',
        running: running,
        fresh: fresh,
        conflict: conflict,
      ),
    );
  }

  /// Optional server name is forward compatible, not required by FINAL09:25.
  /// Resolve missing titles from this connection's actual settings catalog.
  VehicleInfoSnapshot hydrateNames(KovaParamsDocument? document) =>
      VehicleInfoSnapshot(
        selectedVehicleName: selectedVehicleName,
        vehicleSource: vehicleSource,
        running: running,
        modelV2Fresh: modelV2Fresh,
        label: label,
        localModel: localModel,
        bigModel: bigModel,
        supportedFeatures: supportedFeatures?.map((f) {
          final title = document
              ?.setting(f.id)
              ?.title
              .resolve(defaultLocale: document.defaultLocale);
          String? safeTitle;
          if (title != null) {
            safeTitle = _text(
              title.length > 160 ? title.substring(0, 160) : title,
            );
          }
          return VehicleSupportedFeature(
            id: f.id,
            name: f.name ?? safeTitle,
            state: f.state,
            reason: f.reason,
            guide: f.guide,
          );
        }).toList(),
      );

  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'selectedVehicleName': selectedVehicleName,
    'vehicleSource': vehicleSource,
    'supportedFeatures': supportedFeatures
        ?.map((entry) => entry.toJson())
        .toList(),
    'models': {
      'running': running,
      'modelV2Fresh': modelV2Fresh,
      ...label.toJson(),
      'local': localModel.toJson(),
      'big': bigModel.toJson(),
    },
  };
}
