import 'dart:convert';

Map<String, dynamic> object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('Expected object');
  }
  return value;
}

String? text(Object? value) {
  if (value == null) return null;
  if (value is! String || value.length > 2048) {
    throw const FormatException('Invalid text');
  }
  return value
      .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '')
      .trim();
}

int number(Object? value) {
  if (value is! int || value < 0) throw const FormatException('Invalid number');
  return value;
}

class ModelAction {
  ModelAction(Object? raw) {
    final m = object(raw);
    allowed = m['allowed'] == true;
    reason = text(m['reason']);
    meteredConsentAllowed = m['meteredConsentAllowed'] == true;
  }
  late final bool allowed, meteredConsentAllowed;
  late final String? reason;
}

class ModelTrialHistory {
  ModelTrialHistory(Object? raw) {
    final m = raw == null ? <String, dynamic>{} : object(raw);
    failedBefore = m["failedBefore"] == true;
    failureCount = m["failureCount"] == null ? 0 : number(m["failureCount"]);
    final items = m["failures"] ?? const [];
    if (items is! List) throw const FormatException("Invalid trial history");
    // Preserve server order; unsynchronized wall-clock times cannot sort it.
    failures = List.unmodifiable(
      items.skip(items.length > 5 ? items.length - 5 : 0).map(object),
    );
  }
  late final bool failedBefore;
  late final int failureCount;
  late final List<Map<String, dynamic>> failures;
}

const failedTrialWarning =
    "이 기기에서 첫 주행 검사에 실패했던 모델입니다. 다시 고르면 검사를 처음부터 다시 받고, 또 실패하면 이전 모델로 돌아갑니다.";

class ModelChoice {
  ModelChoice(Object? raw) : data = object(raw) {
    id = text(data['modelId']) ?? '';
    sha256 = text(data['sha256']) ?? '';
    if (id.isEmpty ||
        !RegExp(r'^[a-zA-Z0-9_.-]{1,160}$').hasMatch(id) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(sha256)) {
      throw const FormatException('Invalid model identity');
    }
    name = text(data['displayName']) ?? id;
    action = ModelAction(data["request"]);
    trialHistory = ModelTrialHistory(data["trialHistory"]);
    final reasons = data['unselectableReasons'] ?? const [];
    if (reasons is! List || reasons.any((v) => v is! String)) {
      throw const FormatException('Invalid selection reasons');
    }
    unselectableReasons = List.unmodifiable(reasons.map((v) => text(v)!));
    if (data['sizeBytes'] != null) number(data['sizeBytes']);
  }
  final Map<String, dynamic> data;
  late final String id, sha256, name;
  late final ModelAction action;
  late final ModelTrialHistory trialHistory;
  bool get needsTrialConfirmation =>
      trialHistory.failedBefore ||
      (data["warning"] is Map &&
          data["warning"]["code"] == "trial_failed_before");
  late final List<String> unselectableReasons;
  List<String> get blockedReasons => {
    ...unselectableReasons,
    if (action.reason != null) action.reason!,
  }.toList();
  // API v4: a narrow server capability, not a general allowed-flag override.
  bool get meteredConsentAllowed =>
      action.meteredConsentAllowed &&
      !action.allowed &&
      data['selectable'] == false &&
      data['target'] == 'egpu' &&
      action.reason == 'metered_network' &&
      unselectableReasons.length == 1 &&
      unselectableReasons.single == 'metered_network';
  bool get allowed =>
      action.allowed &&
      data['selectable'] == true &&
      data['target'] == 'egpu' &&
      blockedReasons.isEmpty;
  bool get stored =>
      data['stored'] == 'verified' || data['stored'] == 'builtin';
}

class ModelSnapshot {
  ModelSnapshot(Object? raw) : data = object(jsonDecode(jsonEncode(raw))) {
    if (data['schemaVersion'] != 1) {
      throw const FormatException('Unsupported models schema');
    }
    revision = number(data['revision']);
    final list = data['models'];
    if (list is! List || list.length > 256) {
      throw const FormatException('Invalid models');
    }
    models = List.unmodifiable(list.map(ModelChoice.new));
    if (models.map((m) => m.id).toSet().length != models.length) {
      throw const FormatException('Duplicate models');
    }
    for (final key in ['current', 'apply', 'storage', 'actions', 'clock']) {
      object(data[key]);
    }
    for (final key in ['next', 'previous', 'job']) {
      if (data[key] != null) object(data[key]);
    }
    for (final key in ['cancel', 'retry', 'unschedule']) {
      ModelAction(actions[key]);
    }
    for (final pair in [
      (current, 'fallback'),
      (apply, 'trial'),
      (apply, 'failure'),
    ]) {
      if (pair.$1[pair.$2] != null) object(pair.$1[pair.$2]);
    }
    for (final key in ['state', 'evidence', 'displayName', 'target']) {
      text(current[key]);
    }
    for (final key in ['state', 'verdict']) {
      text(apply[key]);
    }
    for (final key in ['freeBytes', 'requiredBytes', 'reserveBytes']) {
      number(object(data['storage'])[key]);
    }
    if (job != null) {
      for (final key in ['pause', 'error']) {
        if (job![key] != null) object(job![key]);
      }
      if (job!['error'] != null) text(object(job!['error'])['code']);
      if (job!['pause'] != null) text(object(job!['pause'])['reason']);
      number(job!['receivedBytes']);
      if (job!['totalBytes'] != null) number(job!['totalBytes']);
    }
  }
  final Map<String, dynamic> data;
  late final int revision;
  late final List<ModelChoice> models;
  Map<String, dynamic> get current => object(data['current']);
  Map<String, dynamic> get apply => object(data['apply']);
  Map<String, dynamic> get actions => object(data['actions']);
  Map<String, dynamic>? get job =>
      data['job'] == null ? null : object(data['job']);
  Map<String, dynamic>? get next =>
      data['next'] == null ? null : object(data['next']);
  bool get active =>
      [
        'queued',
        'downloading',
        'paused',
        'verifying',
      ].contains(job?['phase']) ||
      ['loading', 'trial', 'reverting'].contains(apply['state']);
  // A scheduled download is a reservation even before `next` exists. A
  // cancelled/failed/download-only job is not evidence of a reservation.
  bool get hasScheduledDownload =>
      job?['scheduleOnComplete'] == true &&
      ['queued', 'paused', 'downloading', 'verifying'].contains(job?['phase']);

  String _modelName(Object? id) =>
      models
          .where((model) => model.id == id)
          .map((model) => model.name)
          .firstOrNull ??
      (id is String ? id : '모델 미확인');

  String get reservationText {
    final lines = <String>[];
    if (next case final scheduled?) {
      lines.add(
        '${scheduled['displayName'] ?? _modelName(scheduled['modelId'])} · '
        '${scheduled['kind'] == 'revert' ? '이전 모델 복귀 예정' : '예약됨'} · 다음 시동 적용 대기',
      );
    }
    if (hasScheduledDownload) {
      final phase = switch (job!['phase']) {
        'paused'
            when job!['pause'] is Map && job!['pause']['reason'] == 'onroad' =>
          ['loading', 'trial', 'reverting'].contains(apply['state'])
              ? '새 모델 검사 중 다운로드 대기 · 검사 후 서버가 허용하면 자동 재개'
              : '다운로드 일시정지 · 완전히 정차하고 주행보조를 해제하면 자동 재개',
        'paused' => '다운로드 일시정지 · 검증 후 다음 시동 적용',
        'downloading' => '받는 중(출발하면 멈춤) · 검증 후 시동 끄면 다음 시동부터',
        'verifying' => '파일 검증 중 · 다음 시동 적용 대기',
        _ => '다운로드 대기 · 정차 중 받기 가능 · 시동 끄면 다음 시동부터',
      };
      lines.add(
        '${_modelName(job!['modelId'])} · 예약됨 · $phase · 적용은 시동 끈 뒤 다음 시동부터',
      );
    }
    // At the next ignition after the offroad swap, next is cleared while
    // loading/trial is unconfirmed. Running evidence is not an applied verdict.
    if (lines.isEmpty &&
        ['pending', 'pending_confirm'].contains(apply['verdict'])) {
      final phase = switch (apply['state']) {
        'loading' => '모델 불러오는 중 · 아직 적용 완료 아님',
        'trial' => '첫 주행 검사 중 · 아직 적용 완료 아님',
        'pending' => '다음 시동 적용 대기',
        _ => '적용 확인 대기 · 아직 적용 완료 아님',
      };
      lines.add('${_modelName(apply['modelId'])} · 예약됨 · $phase');
    }
    return lines.isEmpty ? '예약 없음' : lines.join('\n');
  }

  String get applicationVerdictText {
    if (hasScheduledDownload || next?['kind'] == 'switch') {
      if (apply['verdict'] == 'none') {
        return '예약됨 · 아직 적용 완료 아님';
      }
      if (apply['verdict'] == 'applied') {
        return '이전 모델 적용됨 · 새 예약 모델은 아직 적용 완료 아님';
      }
    }
    return verdictText(apply['verdict']);
  }

  bool permits(String action) => ModelAction(actions[action]).allowed;
}

String modelTime(Object? raw) {
  if (raw is! Map || raw['unixSynced'] != true || raw['unixMs'] is! int) {
    return '시각 미확인';
  }
  try {
    return DateTime.fromMillisecondsSinceEpoch(
      raw['unixMs'] as int,
      isUtc: true,
    ).toLocal().toString();
  } catch (_) {
    return '시각 미확인';
  }
}

String? modelErrorCode(Object? value) =>
    value is String && RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(value)
    ? value
    : null;

String reasonText(Object? code) => switch (code) {
  'already_current' => '현재 선택된 모델',
  'already_next' => '이미 적용 예약됨',
  'egpu_not_seen' =>
    '현재 버전에서 eGPU 모델 실행 확인이 필요합니다. 작은 모델 주행으로는 확인되지 않으며, 확인 후에도 다른 선택 제한은 유지됩니다.',
  'target_not_supported' => '이번 판에서 교체 미지원',
  'runtime_mismatch' || 'runtime_unverified' => '실행 환경 호환성 미확인',
  'warp_mismatch' => '영상 변환 호환성 불일치',
  'nav_inputs_unsupported' => '지도 입력 미지원',
  'license_unknown' => '사용 조건 미확인',
  'trial_failed' => '이 기기에서 적용 실패한 모델',
  'retired' => '배포 중단 모델',
  'job_running' => '다른 모델을 받는 중',
  'insufficient_space' => '저장 공간 부족',
  'metered_network' => '데이터 요금 망에서는 허락이 필요함',
  'onroad' => '차량 상태 또는 새 모델 검사로 일시정지 · 서버 허용 시 자동 재개',
  'no_network' => '망 연결을 기다림',
  'not_authorized' => '등록한 운전자 권한 필요',
  'revert_not_cancellable' => '실패 복귀 예약은 취소할 수 없음',
  'not_selectable' => '이 모델을 선택할 수 없습니다',
  'nothing_scheduled' => '취소할 적용 예약이 없음',
  'nothing_to_retry' => '재시도할 실패 작업이 없음',
  'no_active_download' => '진행 중인 다운로드가 없음',
  'not_retryable' => '이 작업은 재시도할 수 없습니다. 최신 상태를 확인하세요.',
  'job_not_cancellable' => '중단할 수 없는 다운로드 작업',
  'unknown_model' => '목록에 없는 모델입니다. 목록을 새로 읽어 주세요.',
  'unknown_job' => '찾을 수 없는 다운로드 작업입니다. 상태를 새로 읽어 주세요.',
  'frame_drop' => '첫 주행 검사에서 프레임 손실 또는 느린 실행 감지',
  'load_failed' => '모델을 불러오지 못함',
  'load_timeout' => '모델 불러오기 시간 초과',
  'sha_mismatch' => '로드 모델 확인값 불일치',
  'file_missing' => '모델 파일이 없음',
  'egpu_absent' => '시동 때 eGPU를 확인하지 못함',
  'already_applied' => '이미 적용을 시작함',
  'sha256_mismatch' => '파일 확인값 불일치',
  'size_mismatch' => '파일 크기 불일치',
  'models_changed' => '상태가 바뀌었습니다. 새 상태를 확인하고 다시 선택하세요.',
  'request_id_reused' => '요청 번호가 중복되었습니다. 새 요청이 필요합니다.',
  'unsupported' => '콤마의 kovapilot이 모델 선택 기능을 지원하지 않습니다.',
  'transport' => '응답을 확인하지 못했습니다. 연결을 확인하세요.',
  'format' => '콤마 응답을 읽지 못했습니다. 조작을 중단합니다.',
  _ => '현재 조작할 수 없음${code is String ? ' ($code)' : ''}',
};
String verdictText(Object? value) => switch (value) {
  'none' => '예약 없음',
  'pending' => '다음 시동 적용 대기',
  'pending_confirm' => '확인 대기 · 아직 적용 완료 아님',
  'applied' => '적용됨',
  'failed' => '적용 실패',
  'mismatch' => '실제 로드 모델 불일치',
  'revert_pending_confirm' => '이전 모델 복귀 확인 대기',
  'reverted' => '이전 모델 복귀 확인',
  'revert_failed' => '이전 모델 복귀 실패',
  _ => '적용 상태 미확인',
};
