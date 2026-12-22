import 'package:kovalink/src/widgets/comma_connection_note.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'client.dart';
import 'controller.dart';
import 'models.dart';
import '../widgets/format_bytes.dart';

class ModelSelectionEntry extends StatelessWidget {
  const ModelSelectionEntry({
    required this.endpoint,
    this.sessionFor,
    super.key,
  });
  final String? endpoint;
  final GatewaySession? Function(String address)? sessionFor;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      key: const ValueKey('model-selection-entry'),
      leading: const Icon(Icons.memory),
      title: const Text('주행 모델'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => KovaRoutes.open(
        context,
        KovaPageRoute<void>(
          name: '/settings/kovapilot/models',
          builder: (_) =>
              ModelSelectionScreen(endpoint: endpoint, sessionFor: sessionFor),
        ),
      ),
    ),
  );
}

class ModelSelectionScreen extends StatefulWidget {
  const ModelSelectionScreen({
    this.endpoint,
    this.sessionFor,
    this.controller,
    super.key,
  });
  final String? endpoint;
  final GatewaySession? Function(String address)? sessionFor;
  final ModelsController? controller;
  @override
  State<ModelSelectionScreen> createState() => _ModelSelectionScreenState();
}

class _ModelSelectionScreenState extends State<ModelSelectionScreen>
    with WidgetsBindingObserver {
  ModelsController? c;
  bool choosing = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c = widget.controller;
    if (c == null && widget.endpoint != null) {
      final session = widget.sessionFor?.call(widget.endpoint!);
      // No unpinned fallback transport. Never send a token outside its session.
      if (session != null && !session.isClosed) {
        c = ModelsController(ModelsClient(widget.endpoint!, session.transport));
      }
    }
    c?.addListener(update);
    c?.refresh();
  }

  void update() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      c?.refresh();
    } else {
      c?.suspend();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c?.removeListener(update);
    if (widget.controller == null) c?.dispose();
    super.dispose();
  }

  Future<bool> confirm(String title, String detail) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('확인'),
            ),
          ],
        ),
      ) ??
      false;
  Future<void> choose(ModelChoice m, bool schedule) async {
    if (choosing || c?.canAct != true) return;
    choosing = true;
    try {
      // Ordinary selection, failed-trial, and paid-network consent are separate.
      if (!await confirm(
        schedule ? "${m.name} 적용 예약" : "${m.name} 다운로드",
        schedule
            ? "이번 주행의 모델은 유지돼요. 완전히 정차하고 주행보조를 해제해야 다운로드할 수 있으며, 출발하면 일시정지해요. 새 모델의 첫 주행 검사 중에는 다운로드가 대기해요. 파일 확인 후 시동을 껐다 켜면 적용되며, 첫 주행 검사를 통과해야 완료돼요. 실패하면 이전 모델로 돌아갈 수 있어요."
            : "다운로드만 하고 적용은 예약하지 않아요. 현재 모델은 유지돼요.",
      )) {
        return;
      }
      if (!mounted) return;
      final failedTrial = m.needsTrialConfirmation;
      if (failedTrial &&
          !await confirm("실패한 모델을 다시 선택할까요?", failedTrialWarning)) {
        return;
      }
      if (!mounted) return;
      final metered = m.meteredConsentAllowed;
      if (metered &&
          !await confirm(
            "데이터를 사용해 다운로드할까요?",
            "데이터 요금이 발생할 수 있어요. 이번 다운로드에만 허용해요.",
          )) {
        return;
      }
      if (!mounted) return;
      // Recheck latest capabilities and warning before any POST.
      await c?.request(
        m,
        schedule: schedule,
        allowMetered: metered,
        confirmFailedTrial: failedTrial,
      );
    } finally {
      choosing = false;
    }
  }

  Future<void> act(String action, String label) async {
    if (await confirm(
      label,
      action == 'cancel'
          ? '다운로드를 중단하고 받던 파일을 삭제해요. 기존 적용 예약은 유지돼요.'
          : action == 'unschedule'
          ? '다음 시동의 적용 예약만 취소해요. 다운로드한 파일은 유지돼요.'
          : '가능하면 이어서 다운로드해요.',
    )) {
      if (mounted) await c?.action(action);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = c?.snapshot;
    return KovaPage(
      title: '주행 모델',
      backTooltip: KovaRoutes.backToSettings,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('예약 모델은 파일 검사 후 다음 시동에 적용됩니다.'),
          if (c == null)
            if (widget.endpoint == null)
              const CommaConnectionNote()
            else
              const Text('연결 인증을 확인할 수 없습니다.', style: TextStyle(fontSize: 12)),
          if (c != null)
            TextButton.icon(
              onPressed: c!.busy ? null : c!.refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('새로고침'),
            ),
          if (c?.error != null)
            Text(c!.error!, key: const ValueKey('model-error')),
          if (c?.pending != null) ...[
            const Text('이전 요청 확인 중 · 추가 변경 불가'),
            TextButton(
              onPressed: c!.busy ? null : c!.resend,
              child: const Text('요청 결과 확인'),
            ),
          ],
          if (s != null) ...[
            if (!c!.fresh) const Text('연결 미확인 · 마지막 조회 정보 · 변경 불가'),
            section(
              '실행 중인 모델',
              s.current['evidence'] == 'verified' &&
                      s.current['state'] == 'running'
                  ? '${s.current['displayName'] ?? '이름 미확인'} (${s.current['target'] ?? '대상 미확인'})'
                  : s.current['state'] == 'none'
                  ? '실행 중 아님 · 시동을 꺼도 선택한 모델은 유지돼요.'
                  : '실행 중인 모델 확인 대기',
            ),
            if (s.current['fallback'] != null)
              section(
                '이번 시동',
                '작은 모델로 전환됨 · ${reasonText((s.current['fallback'] as Map)['reason'])}',
              ),
            section('다음 시동 모델', s.reservationText),
            if (s.data['previous'] case final Map previous)
              section(
                '이전 모델',
                '${previous['displayName'] ?? previous['modelId'] ?? '미확인'}',
              ),
            section('적용 상태', s.applicationVerdictText),
            if (s.apply['trial'] case final Map trial)
              Text(
                '검사 ${trial['passedSeconds']} / ${trial['requiredSeconds']}초 · ${trial['ignitions']}회 시동',
              ),
            if (s.apply['failure'] case final Map failure) ...[
              section('실패 원인', failureDiagnosticText(failure)),
              section('실패 후 동작', failureText(failure, s.apply['verdict'])),
            ],
            if (s.apply['loadedAt'] != null)
              Text('불러온 시각: ${modelTime(s.apply['loadedAt'])}'),
            if (s.job case final job?) ...[
              section('다운로드', phaseText(job['phase'])),
              if (job['pause'] case final Map pause)
                Text(
                  '${reasonText(pause['reason'])} · ${pause['autoResume'] == true ? '조건이 맞으면 자동 재개' : '자동 재개 안 함'}',
                ),
              LinearProgressIndicator(value: progress(job)),
              Text(
                '${formatBytes(job['receivedBytes'])} / ${formatBytes(job['totalBytes'], unknown: '전체 크기 미확인')}',
              ),
              if (job['error'] case final Map error)
                Text(reasonText(error['code'])),
            ],
            Wrap(
              spacing: 8,
              children: [
                for (final pair in [
                  ('cancel', '다운로드 중단'),
                  ('retry', s.job?['resumable'] == true ? '이어서 다운로드' : '재시도'),
                  ('unschedule', '적용 예약 취소'),
                ])
                  TextButton(
                    onPressed: c!.canAct && s.permits(pair.$1)
                        ? () => act(pair.$1, pair.$2)
                        : null,
                    child: Text(pair.$2),
                  ),
              ],
            ),
            for (final action in ['cancel', 'retry', 'unschedule'])
              if (!s.permits(action) &&
                  ModelAction(s.actions[action]).reason != null &&
                  !const {
                    'nothing_scheduled',
                    'nothing_to_retry',
                    'no_active_download',
                  }.contains(ModelAction(s.actions[action]).reason))
                Text(
                  '${switch (action) {
                    'cancel' => '다운로드 중단',
                    'retry' => '재시도',
                    'unschedule' => '적용 예약 취소',
                    _ => action,
                  }}: ${reasonText(ModelAction(s.actions[action]).reason)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            section(
              '저장 공간',
              '여유 ${formatBytes(s.data['storage']['freeBytes'])} · 필요 ${formatBytes(s.data['storage']['requiredBytes'])} · 유지할 여유 ${formatBytes(s.data['storage']['reserveBytes'])}',
            ),
            const Divider(),
            const Text('모델 목록'),
            for (final m in s.models)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        [
                          if (m.data['target'] != null) '${m.data['target']}',
                          if ('${m.data['version'] ?? ''}'.trim().isNotEmpty)
                            '${m.data['version']}',
                          formatBytes(m.data['sizeBytes']),
                        ].join(' · '),
                      ),
                      if (m.needsTrialConfirmation)
                        const Text(failedTrialWarning),
                      if (m.trialHistory.failedBefore ||
                          m.trialHistory.failureCount > 0)
                        section(
                          "첫 주행 검사 실패 이력",
                          trialHistoryText(m.trialHistory),
                        ),
                      if (m.data["isCurrent"] == true) const Text('현재 선택'),
                      if (m.data['isNext'] == true) const Text('다음 시동 예약'),
                      for (final reason in m.blockedReasons)
                        if (!(reason == 'already_current' &&
                                m.data['isCurrent'] == true) &&
                            !(reason == 'already_next' &&
                                m.data['isNext'] == true))
                          Text(reasonText(reason)),
                      if (!m.allowed && m.blockedReasons.isEmpty)
                        Text(reasonText(null)),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed:
                                c!.canAct &&
                                    (m.allowed || m.meteredConsentAllowed)
                                ? () => choose(m, true)
                                : null,
                            child: Text(
                              m.stored ? '다음 시동에 적용' : '다운로드 후 적용 예약',
                            ),
                          ),
                          TextButton(
                            onPressed:
                                c!.canAct &&
                                    (m.allowed || m.meteredConsentAllowed)
                                ? () => choose(m, false)
                                : null,
                            child: Text(
                              ['sha256_mismatch', 'size_mismatch'].contains(
                                        (s.job?['error'] as Map?)?['code'],
                                      ) &&
                                      s.job?['modelId'] == m.id
                                  ? '처음부터 다운로드'
                                  : '다운로드만',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget section(String title, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        SelectableText(value),
      ],
    ),
  );
}

double? progress(Map job) {
  if (job['progressKnown'] != true ||
      job['totalBytes'] is! int ||
      (job['totalBytes'] as int) <= 0) {
    return null;
  }
  return ((job['receivedBytes'] as int) / (job['totalBytes'] as int)).clamp(
    0.0,
    1.0,
  );
}

String phaseText(Object? phase) => switch (phase) {
  'queued' => '대기',
  'downloading' => '다운로드 중',
  'paused' => '일시정지',
  'verifying' => '파일 검사 중',
  'downloaded' => '다운로드 완료 · 예약 안 됨',
  'pending_apply' => '다운로드 완료 · 적용 대기',
  'failed' => '다운로드 실패',
  'cancelled' => '다운로드 취소',
  _ => '상태 미확인',
};

String failureText(Map failure, Object? verdict) {
  final thisIgnition = switch (failure['thisIgnition']) {
    'same_model_continues' => '현재 모델 유지',
    'small_model' => '작은 모델 전환',
    final value => '미확인${value is String ? ' ($value)' : ''}',
  };
  final nextIgnition = verdict == 'revert_failed'
      ? '이전 모델 복구 실패 · 예약 상태를 확인해 주세요'
      : switch (failure['nextIgnition']) {
          'previous_model' => '이전 모델로 복구 예정',
          final value => '미확인${value is String ? ' ($value)' : ''}',
        };
  return '이번 시동: $thisIgnition / 다음 시동: $nextIgnition';
}

// Display server evidence only. Ratios never decide the application verdict.
String failureDiagnosticText(Map failure) {
  final code = modelErrorCode(failure['code']);
  final lines = [code == null ? '실패 원인 미확인' : '${reasonText(code)} ($code)'];
  for (final pair in [
    ('frameDropPerc', '프레임 손실'),
    ('slowFramePerc', '50ms 초과 실행'),
  ]) {
    if (!failure.containsKey(pair.$1)) continue;
    final value = failure[pair.$1];
    final valid = value is num && value.isFinite && value >= 0 && value <= 100;
    lines.add('${pair.$2}: ${valid ? "${value.toStringAsFixed(3)}%" : "미확인"}');
  }
  return lines.join('\n');
}

String trialHistoryText(ModelTrialHistory history) {
  final lines = [
    "누적 실패 ${history.failureCount}회 · 최근 ${history.failures.length}건 (오래된 순)",
  ];
  if (history.failures.isEmpty) lines.add("상세 실패 기록 없음");
  for (final failure in history.failures) {
    // Only recognized codes and local prose. Never display backend detail text.
    final code = switch (failure["code"]) {
      "frame_drop" ||
      "load_failed" ||
      "load_timeout" ||
      "sha_mismatch" ||
      "file_missing" ||
      "egpu_absent" => failure["code"],
      _ => null,
    };
    lines.add(modelTime(failure["at"]));
    lines.add(failureDiagnosticText({...failure, "code": code}));
    for (final pair in [
      ("maxExecutionMs", "최대 실행 시간", "ms"),
      ("passedSeconds", "검사한 시간", "초"),
    ]) {
      if (!failure.containsKey(pair.$1)) continue;
      final value = failure[pair.$1];
      final valid = value is num && value.isFinite && value >= 0;
      lines.add("${pair.$2}: ${valid ? "$value${pair.$3}" : "미확인"}");
    }
    lines.add(switch (failure["thisIgnition"]) {
      "same_model_continues" => "당시 동작: 현재 모델 유지",
      "small_model" => "당시 동작: 작은 모델 전환",
      _ => "당시 동작 미확인",
    });
  }
  return lines.join("\n");
}
