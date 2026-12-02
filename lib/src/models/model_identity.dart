import 'package:flutter/foundation.dart';

String? modelText(Object? value, {int limit = 160}) {
  if (value == null) return null;
  if (value is! String || value.length > limit) {
    throw const FormatException('Invalid model text');
  }
  final clean = value
      .replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]'), '')
      .trim();
  return clean.isEmpty ? null : clean;
}

/// Server-verified human label, never derived from a filename or model ID.
@immutable
class ModelDisplayName {
  const ModelDisplayName({this.displayName, this.nameStatus = 'unknown'});
  final String? displayName;
  final String nameStatus;
  static const unknown = ModelDisplayName();

  factory ModelDisplayName.fromJson(Map raw, {required bool eligible}) {
    final name = modelText(raw['displayName']);
    final status = raw['nameStatus'];
    if (status != null && status is! String) {
      throw const FormatException('Invalid model name status');
    }
    return eligible && status == 'verified' && name != null
        ? ModelDisplayName(displayName: name, nameStatus: 'verified')
        : unknown;
  }

  Map<String, Object?> toJson() => {
    'displayName': displayName,
    'nameStatus': nameStatus,
  };
}

/// Bounded, typed metadata; displayed as plain text, never opened/executed.
@immutable
class ModelProvenance {
  const ModelProvenance._(this.fields);
  final Map<String, Object?> fields;

  static ModelProvenance? fromJson(Object? raw) {
    if (raw == null) return null;
    if (raw is! Map) throw const FormatException('Invalid model provenance');
    String? hash(Object? value) {
      if (value == null) return null;
      if (value is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
        throw const FormatException('Invalid model hash');
      }
      return value;
    }

    final file = modelText(raw['file']);
    final sha256 = hash(raw['sha256']);
    final source = raw['source'];
    if (file == null ||
        sha256 == null ||
        (source != 'local-build' && source != 'egpu-release')) {
      throw const FormatException('Invalid model provenance');
    }
    final evidence = raw['evidence'];
    Map<String, Object?>? cleanEvidence;
    if (evidence != null) {
      if (evidence is! Map || evidence.length > 32) {
        throw const FormatException('Invalid model evidence');
      }
      cleanEvidence = {};
      for (final entry in evidence.entries) {
        if (entry.key is! String ||
            !RegExp(
              r'^[A-Za-z][A-Za-z0-9_]{0,63}$',
            ).hasMatch(entry.key as String)) {
          throw const FormatException('Invalid evidence key');
        }
        // Future table fields are retained only as bounded plain text.
        cleanEvidence[entry.key as String] = modelText(
          entry.value,
          limit: 2048,
        );
      }
    }
    return ModelProvenance._(
      Map.unmodifiable({
        'file': file,
        'sha256': sha256,
        'source': source,
        'sourceFile': modelText(raw['sourceFile']),
        'sourceSha256': hash(raw['sourceSha256']),
        'modelId': modelText(raw['modelId'], limit: 256),
        'evidence': cleanEvidence == null
            ? null
            : Map.unmodifiable(cleanEvidence),
      }),
    );
  }

  Map<String, Object?> toJson() => fields;
  String get detailsText => [
    for (final entry in fields.entries)
      if (entry.key != 'evidence' && entry.value != null)
        '${entry.key}: ${entry.value}',
    if (fields['evidence'] case final Map evidence)
      for (final entry in evidence.entries)
        if (entry.value != null) '${entry.key}: ${entry.value}',
  ].join('\n');
}

/// Current telemetry observation only. Missing blocks clear on the next frame.
@immutable
class DrivingModel {
  const DrivingModel({required this.running, required this.label});
  final String running;
  final ModelDisplayName label;
  String? get displayName => label.displayName;
  String get nameStatus => label.nameStatus;
  String? get displayText => displayName == null
      ? null
      : '${running == 'big' ? '빅모델' : '로컬 모델'} · $displayName · 실행 중';

  factory DrivingModel.fromJson(Map<String, dynamic> raw) {
    final running = switch (raw['running']) {
      'big' => 'big',
      'local' => 'local',
      'none' => 'none',
      _ => 'unknown',
    };
    return DrivingModel(
      running: running,
      label: ModelDisplayName.fromJson(
        raw,
        eligible: running == 'big' || running == 'local',
      ),
    );
  }
}
