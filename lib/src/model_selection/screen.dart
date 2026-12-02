import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'client.dart';
import 'controller.dart';
import 'models.dart';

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
      subtitle: const Text('현재 모델 · 배포 목록 · 다운로드와 다음 시동 적용'),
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
              child: const Text('돌아가기'),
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
        schedule ? "다음 시동에 ${m.name} 사용" : "${m.name} 받기만",
        schedule
            ? "이번 주행 모델은 바뀌지 않습니다. 파일 검증 후 다음 시동에 적용합니다. 실패 시 이전 모델로 복귀할 수 있습니다."
            : "받기만 하며 적용 예약은 하지 않습니다. 현재 모델을 유지합니다.",
      )) {
        return;
      }
      if (!mounted) return;
      final failedTrial = m.needsTrialConfirmation;
      if (failedTrial &&
          !await confirm("실패 이력이 있는 모델 다시 선택", failedTrialWarning)) {
        return;
      }
      if (!mounted) return;
      final metered = m.meteredConsentAllowed;
      if (metered &&
          !await confirm(
            "데이터 요금 망 사용 동의",
            "모델 다운로드에 데이터 요금이 발생할 수 있습니다. 이 요청에 한해 요금 망 사용을 허락하시겠습니까?",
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
          ? '다운로드를 중단하고 조각 파일을 지웁니다. 기존 적용 예약은 유지합니다.'
          : action == 'unschedule'
          ? '다음 시동 예약만 취소합니다. 받은 파일은 남깁니다.'
          : '실패한 작업을 다시 요청합니다. 가능한 경우 이어 받습니다.',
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
          const Text(
            '운전자가 변경하기 전까지 적용된 모델을 유지합니다. 다운로드·예약·실제 적용은 서로 다른 상태입니다.',
          ),
          if (c == null) const Text('먼저 등록한 콤마에 연결해 주세요.'),
          if (c != null)
            TextButton.icon(
              onPressed: c!.busy ? null : c!.refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('상태 새로 읽기'),
            ),
          if (c?.error != null)
            Text(c!.error!, key: const ValueKey('model-error')),
          if (c?.pending != null) ...[
            const Text('앞 요청의 응답을 확인하지 못했습니다. 새 변경은 보내지 않습니다.'),
            TextButton(
              onPressed: c!.busy ? null : c!.resend,
              child: const Text('같은 요청 결과 다시 확인'),
            ),
          ],
          if (s != null) ...[
            if (!c!.fresh)
              const Text('연결 상태 미확인 · 아래는 마지막 조회 정보입니다. 조작할 수 없습니다.'),
            section(
              '현재 실행 모델',
              s.current['evidence'] == 'verified' &&
                      s.current['state'] == 'running'
                  ? '${s.current['displayName'] ?? '이름 미확인'} (${s.current['target'] ?? '대상 미확인'})'
                  : s.current['state'] == 'none'
                  ? '미실행 · 시동이 꺼져 있어도 선택된 모델을 초기화하지 않습니다.'
                  : '실행 모델 확인 대기',
            ),
            if (s.current['fallback'] != null)
              section(
                '이번 시동',
                '작은 모델로 전환됨 · ${reasonText((s.current['fallback'] as Map)['reason'])}',
              ),
            section(
              '다음 시동 모델',
              s.next == null
                  ? '예약 없음'
                  : '${s.next!['displayName'] ?? s.next!['modelId']} · ${s.next!['kind'] == 'revert' ? '이전 모델 복귀 예정' : '변경 예약'}',
            ),
            if (s.data['previous'] case final Map previous)
              section(
                '이전 모델',
                '${previous['displayName'] ?? previous['modelId'] ?? '미확인'}',
              ),
            section('적용 판정', verdictText(s.apply['verdict'])),
            if (s.apply['trial'] case final Map trial)
              Text(
                '검사 ${trial['passedSeconds']} / ${trial['requiredSeconds']}초 · ${trial['ignitions']}회 시동',
              ),
            if (s.apply['failure'] case final Map failure) ...[
              section('실패 원인', failureDiagnosticText(failure)),
              section('실패 후 동작', failureText(failure, s.apply['verdict'])),
            ],
            Text('로드 시각: ${modelTime(s.apply['loadedAt'])}'),
            if (s.job case final job?) ...[
              section('다운로드', phaseText(job['phase'])),
              if (job['pause'] case final Map pause)
                Text(
                  '${reasonText(pause['reason'])} · ${pause['autoResume'] == true ? '조건 해소 시 자동 재개' : '자동 재개 안 함'}',
                ),
              LinearProgressIndicator(value: progress(job)),
              Text(
                '${job['receivedBytes']} / ${job['totalBytes'] ?? '전체 크기 미확인'} bytes',
              ),
              if (job['error'] case final Map error)
                Text(reasonText(error['code'])),
            ],
            Wrap(
              spacing: 8,
              children: [
                for (final pair in [
                  ('cancel', '받기 중단'),
                  ('retry', s.job?['resumable'] == true ? '이어 받기' : '재시도'),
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
                  ModelAction(s.actions[action]).reason != null)
                Text(
                  '$action: ${reasonText(ModelAction(s.actions[action]).reason)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            section(
              '저장 공간',
              '사용 가능 ${s.data['storage']['freeBytes']} bytes / 필요 ${s.data['storage']['requiredBytes']} bytes / 보존 ${s.data['storage']['reserveBytes']} bytes',
            ),
            const Divider(),
            const Text('배포 모델 목록'),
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
                        '${m.data['target']} · ${m.data['version'] ?? ''} · ${m.data['sizeBytes'] ?? '크기 미확인'} bytes',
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
                              m.stored ? '다음 시동 적용 예약' : '받고 다음 시동 적용',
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
                                  ? '처음부터 받기'
                                  : '받기만',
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
  'downloading' => '받는 중',
  'paused' => '일시정지 · 실패 아님',
  'verifying' => '확인값 검사 중',
  'downloaded' => '받기 완료 · 예약 안 됨',
  'pending_apply' => '받기 완료 · 적용 대기',
  'failed' => '받기 실패',
  'cancelled' => '받기 취소됨',
  _ => '상태 미확인',
};

String failureText(Map failure, Object? verdict) {
  final thisIgnition = switch (failure['thisIgnition']) {
    'same_model_continues' => '현재 모델 유지',
    'small_model' => '작은 모델 전환',
    final value => '미확인${value is String ? ' ($value)' : ''}',
  };
  final nextIgnition = verdict == 'revert_failed'
      ? '복귀 실패 · 예약 상태를 확인하세요'
      : switch (failure['nextIgnition']) {
          'previous_model' => '이전 모델 복귀 예정',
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
      "same_model_continues" => "당시 시동: 현재 모델 유지",
      "small_model" => "당시 시동: 작은 모델 전환",
      _ => "당시 시동 동작 미확인",
    });
  }
  return lines.join("\n");
}
