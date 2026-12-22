import 'package:kovalink/src/widgets/comma_connection_note.dart';
import 'package:kovalink/src/app/kova_theme.dart';
import 'package:kovalink/src/model_selection/screen.dart';
// 설정 → kovapilot → kovapilot 버전: what the comma runs (branch, commit,
// tracked branch, modified files, updater), the branches it has fetched and
// the commit history, plus switch/reset previews. 적용 in a preview hands
// that change to the comma's updater when the comma allows it (registered
// phone, fully stopped or offroad, updater idle); otherwise it stays off
// with its reason. Every apply, including a pull, uses mutationEnabled.
// The comma downloads the change and moves to it on its next start; the
// screen follows the download and says when to restart. 콤마 다시 켜기 asks
// the comma to restart when restartEnabled is true and follows it
// until it answers again.
//
// Branch first: the history is the current branch's, and a reset stays
// inside it. A commit of another branch is reached by switching to that
// branch first; on a detached HEAD the history only copies commit numbers.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/features/connect/kovaweb_card.dart';
import 'package:kovalink/src/kovapilot_git/git_client.dart';
import 'package:kovalink/src/kovapilot_git/git_controller.dart';
import 'package:kovalink/src/kovapilot_git/git_models.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/widgets/readable_width.dart';

const _muted = KovaTheme.muted;
const _warn = KovaTheme.warning;
const _accent = KovaTheme.accentText;

/// Two columns (branches and status | history) from this width up.
const double kovapilotVersionWideWidth = 840;

/// Plain words for the updater's Params text.
String kovaUpdaterStateLabel(String? state) => switch (state) {
  null => '상태 미확인',
  'idle' => '대기 중',
  'checking...' => '새 버전 확인 중',
  'downloading...' => '새 버전 다운로드 중',
  'finalizing update...' => '새 버전 준비 중',
  final other => other,
};

/// `11월 25일 15:11` in this year, `2025년 3월 2일` otherwise.
String kovaCommitTimeLabel(DateTime? time, {DateTime? now}) {
  if (time == null) return '';
  final local = time.toLocal();
  final today = (now ?? DateTime.now()).toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  if (local.year != today.year) {
    return '${local.year}년 ${local.month}월 ${local.day}일';
  }
  return '${local.month}월 ${local.day}일 ${two(local.hour)}:${two(local.minute)}';
}

/// Why the comma does not allow 적용 now, from its `mutationBlock`.
String kovaMutationBlockText(String? block) => switch (block) {
  'authorization' => '등록한 휴대폰에서만 변경할 수 있어요.',
  // Current servers use this for either vehicle state or updater busy.
  'updaterBusy' => '완전히 정차하고 진행 중인 업데이트나 변경이 끝나면 다시 확인해 주세요.',
  'parkedOrUpdaterBusy' =>
    'P단에서 완전히 정차하고 조향·가감속 주행보조를 해제해 주세요. 진행 중인 업데이트가 없어야 변경할 수 있어요.',
  // A kovapilot before 2026-11-27 takes a change only with the car off.
  'offroadOrUpdaterBusy' =>
    '시동을 끄고 업데이트가 끝난 뒤 다시 시도해 주세요. 시동을 켠 채 변경하려면 정차 중 변경을 지원하는 kovapilot 버전이 필요해요.',
  _ => KovaGitText.mutationDisabled,
};

/// Why 적용 is off for [plan] (or for the screen when [plan] is null), or
/// null when it can be pressed.
String? kovaApplyBlockReason(KovaGitStatus? status, KovaGitPlan? plan) {
  if (status?.applying ?? false) return '다른 버전 변경이 진행 중이에요.';
  final enabled =
      (status?.mutationEnabled ?? false) && (plan?.mutationEnabled ?? true);
  if (!enabled) return kovaMutationBlockText(status?.mutationBlock);
  if (plan == null) return null;
  if (plan.inPlace) {
    // Local edits are removed by the change (janpoo6427 2026-11-30); the
    // same commit with local edits puts the folder back to it.
    if (plan.isNoOp && !plan.dirty && plan.dirtyKnown) {
      return '이미 적용된 커밋이에요.';
    }
    return null;
  }
  if (plan.isNoOp) return '이미 적용된 커밋이에요.';
  if (!plan.dirtyKnown) return '수정된 파일이 있는지 확인하지 못해 변경할 수 없어요.';
  if (plan.dirty) return '콤마에 수정된 파일이 있어 변경할 수 없어요.';
  return null;
}

/// Restart permission comes from the server, never from Park alone.
String? kovaRestartBlockReason(KovaGitStatus status) {
  if (status.restartEnabled) return null;
  if (status.mutationBlock == 'authorization') {
    return '등록한 휴대폰에서만 재부팅할 수 있어요.';
  }
  return KovaGitText.restartBlocked;
}

/// Why the updater stopped, from the maintenance `reason`.
String kovaApplyFailureText(String? reason) => switch (reason) {
  'checkoutChanged' => '다운로드 중 콤마 버전이 변경되어 중단됐어요.',
  'stagingMissing' => '다운로드한 버전이 없어 중단됐어요. 다시 적용해 주세요.',
  'workingTreeChanged' => '콤마에 수정된 파일이 생겨 중단됐어요.',
  'stagingFailed' => '새 버전을 다운로드하지 못했어요. 콤마의 인터넷 연결을 확인해 주세요.',
  // In place (kovapilot from 2026-11-30).
  'fetchFailed' => '다운로드에 실패했어요. 콤마 파일은 변경되지 않았어요. 인터넷 연결을 확인해 주세요.',
  'submoduleFetchFailed' =>
    '필수 구성 파일을 다운로드하지 못했어요. 콤마 파일은 변경되지 않았어요. 인터넷 연결을 확인해 주세요.',
  'targetMissing' => '선택한 커밋이 브랜치에 없어요. 콤마 파일은 변경되지 않았어요. 목록을 새로고침해 주세요.',
  'switchFailed' => '변경에 실패해 원래 버전으로 복구했어요. 다시 시도해 주세요.',
  'restoreFailed' => '변경과 복구에 실패했어요. 재부팅 후 실행 준비에 실패하면 이전 버전으로 복구를 시도해요.',
  'interrupted' => '변경 중 콤마가 꺼지거나 멈췄어요. 재부팅 후 실행 준비에 실패하면 이전 버전으로 복구를 시도해요.',
  'rollbackFailed' => '이전 버전으로 복구하지 못했어요. SSH 접속으로 점검이 필요해요.',
  _ => '버전 변경이 중단됐어요. 다시 시도해 주세요.',
};

/// Why the comma went back to the previous commit (`rolledBack`).
String kovaRollbackText(KovaGitMaintenance m) {
  final why = switch (m.reason) {
    'buildFailed' => '새 버전의 실행 준비에 실패해',
    'startTimeout' =>
      m.detail.isEmpty || m.detail.first == 'managerState'
          ? '새 버전이 3분 안에 정상 실행되지 않아'
          : '새 버전이 3분 안에 정상 실행되지 않아 (멈춘 프로그램: ${m.detail.join(', ')})',
    _ => '새 버전에 문제가 있어',
  };
  final from = m.rolledBackFrom;
  return from == null
      ? '$why 이전 버전으로 복구했어요.'
      : '$why 이전 버전으로 복구했어요. 실패한 버전: ${shortCommit(from)}';
}

/// `master / 1a2b3c4d5`.
String kovaBranchCommitText(KovaGitMaintenance m) {
  final commit = m.commit;
  return commit == null ? m.branch : '${m.branch} / ${shortCommit(commit)}';
}

/// `‘master’ 브랜치의 1a2b3c4d5 커밋` (no commit: `…의 새 버전`). Both take 을/으로.
String kovaApplyTargetText(KovaGitMaintenance m) {
  final commit = m.commit;
  return commit == null
      ? '‘${m.branch}’ 브랜치의 새 버전'
      : '‘${m.branch}’ 브랜치의 ${shortCommit(commit)} 커밋';
}

/// Copies [sha] and says so in one line.
Future<void> _copyCommit(BuildContext context, String sha) async {
  await Clipboard.setData(ClipboardData(text: sha));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('커밋 번호 ${shortCommit(sha)}를 복사했어요.'),
        duration: const Duration(seconds: 2),
      ),
    );
}

class KovapilotVersionScreen extends StatefulWidget {
  const KovapilotVersionScreen({
    required this.endpoint,
    this.controller,
    this.now,
    this.sessionFor,
    this.readOnly = false,
    super.key,
  });

  /// kova_kovaweb_1216: the app's screen reads only - the branch and commit
  /// change and the restart are on kovaweb (the comma refuses them from
  /// KovaLink). False keeps the older screen. kovalink_review_fixes (L2): read
  /// only, it never asks to restart or sends a restart, even when an older
  /// comma says restartEnabled.
  final bool readOnly;

  /// The comma's gateway origin (`http://<address>:8082`), or null when
  /// KovaLink has not found one yet.
  final String? endpoint;

  /// Injected by tests and captures; otherwise the screen owns one.
  final KovaGitController? controller;

  /// Clock for the commit times (captures).
  final DateTime? now;

  /// The open session to the comma at an address: a comma on Wi-Fi is read
  /// through it (same certificate check and token as settings).
  final GatewaySession? Function(String address)? sessionFor;

  static Route<void> route({
    required String? endpoint,
    KovaGitController? controller,
    GatewaySession? Function(String address)? sessionFor,
  }) => KovaPageRoute(
    name: KovaRoutes.kovapilotVersion,
    builder: (context) => KovaPage(
      title: "kovapilot 버전",
      subtitle: endpoint == null
          ? null
          : _KovapilotVersionScreenState._hostLabel(endpoint),
      backTooltip: KovaRoutes.backToSettings,
      child: KovapilotVersionScreen(
        endpoint: endpoint,
        controller: controller,
        sessionFor: sessionFor,
        readOnly: true,
      ),
    ),
  );

  @override
  State<KovapilotVersionScreen> createState() => _KovapilotVersionScreenState();
}

class _KovapilotVersionScreenState extends State<KovapilotVersionScreen> {
  late final KovaGitController _git =
      widget.controller ??
      KovaGitController(
        clientFactory: (endpoint) => KovaGitClient.tryCreate(
          endpoint,
          transport: widget.sessionFor?.call(endpoint)?.transport,
        ),
      );
  final _search = TextEditingController();
  final _branchesKey = GlobalKey(debugLabel: 'git-branches-section');
  int _restartAsked = 0;

  @override
  void initState() {
    super.initState();
    _search.text = _git.query;
    _restartAsked = _git.restartAsk;
    _git.addListener(_maybeAskRestart);
    final endpoint = widget.endpoint;
    if (endpoint != null &&
        (_git.load == KovaGitLoad.idle || _git.endpoint != endpoint)) {
      // After this frame: opening notifies listeners right away.
      Future.microtask(() {
        if (mounted) _git.open(endpoint);
      });
    }
  }

  @override
  void dispose() {
    _git.removeListener(_maybeAskRestart);
    if (widget.controller == null) _git.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Ask again when restartEnabled becomes true, including D+brake.
  void _maybeAskRestart() {
    if (!mounted || _git.restartAsk == _restartAsked) return;
    _restartAsked = _git.restartAsk;
    // kovalink_review_fixes (L2): read only, restarting is on kovaweb - an
    // older comma that still allows it is not asked from here.
    if (widget.readOnly) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _askRestartAfterChange();
    });
  }

  Future<void> _askRestartAfterChange() async {
    if (widget.readOnly) return;
    final m = _git.status?.maintenance;
    if (m == null || m.phase != KovaGitMaintenancePhase.staged) return;
    final enabled = _git.status?.restartEnabled ?? false;
    final canRestart =
        enabled &&
        !_git.restartBusy &&
        kovaRestartBlockReason(_git.status!) == null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('git-changed-dialog'),
        title: Text('변경 완료: ${kovaBranchCommitText(m)}'),
        content: Text(
          canRestart
              ? '새 버전을 실행하려면 재부팅이 필요해요. 재부팅 중 1~2분간 연결이 끊겨요.'
              : enabled
              ? '콤마를 재부팅하면 새 버전이 실행돼요.'
              : '완전히 정차한 뒤 재부팅해 주세요. 재부팅이 가능해지면 다시 안내해요.',
          key: const ValueKey('git-changed-text'),
          style: const TextStyle(height: 1.45),
        ),
        actions: [
          if (canRestart)
            TextButton(
              key: const ValueKey('git-changed-later'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('나중에'),
            ),
          FilledButton(
            key: const ValueKey('git-changed-ok'),
            onPressed: () => Navigator.of(context).pop(canRestart),
            child: Text(canRestart ? '지금 재부팅' : '확인'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // The screen may have become read-only while asking: nothing is sent.
    if (widget.readOnly) {
      _onKovaweb();
      return;
    }
    // Ask the comma once more right before: it may have started moving.
    await _git.refresh();
    if (!mounted) return;
    // A failed read retains the previous status; it is not fresh permission.
    if (_git.load != KovaGitLoad.ready) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('상태를 확인하지 못해 재부팅하지 않았어요. 연결을 확인해 주세요.')),
        );
      return;
    }
    if (_git.status?.restartEnabled != true) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('지금은 재부팅할 수 없어요. 완전히 정차한 뒤 다시 시도해 주세요.'),
          ),
        );
      return;
    }
    if (widget.readOnly) {
      _onKovaweb();
      return;
    }
    final failure = await _git.restartComma();
    if (!mounted || failure == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(failure.message)));
  }

  Future<void> _preview(KovaGitPlanRequest request) => showDialog<void>(
    context: context,
    builder: (context) =>
        KovaGitPreviewDialog(controller: _git, initial: request),
  );

  void _onKovaweb() {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('버전 변경과 재부팅은 콤마 설정 웹(kovaweb)에서 해 주세요.')),
      );
  }

  void _previewSwitch(KovaGitBranch branch) {
    if (widget.readOnly) return _onKovaweb();
    _preview(KovaGitPlanRequest.switchTo(branch.name));
  }

  void _previewReset(KovaGitLogEntry entry) {
    if (widget.readOnly) return _onKovaweb();
    // Only inside the current branch; while blocked the history card says
    // why and does not call this.
    final request = _git.resetRequest(entry.commit);
    if (request != null) _preview(request);
  }

  /// Scrolls the branch list into view, just under the back button. A list
  /// far above may not be built (lists only build what is near the
  /// screen), so go to the top first.
  Future<void> _showBranches(BuildContext from) async {
    if (_branchesKey.currentContext == null) {
      final position = Scrollable.maybeOf(from)?.position;
      position?.jumpTo(position.minScrollExtent);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    await _revealBranches();
  }

  Future<void> _revealBranches() async {
    final target = _branchesKey.currentContext;
    if (target == null) return;
    final scrollable = Scrollable.maybeOf(target);
    final box = target.findRenderObject();
    final viewport = scrollable?.context.findRenderObject();
    if (scrollable == null || box is! RenderBox || viewport is! RenderBox) {
      return;
    }
    final position = scrollable.position;
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    await position.animateTo(
      (position.pixels + top - 8).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _git,
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final body = _body();
        if (body != null) {
          return ReadableListView(children: [body]);
        }
        final current = _git.status!;
        final canRestart =
            !widget.readOnly &&
            !_git.restartBusy &&
            kovaRestartBlockReason(current) == null;
        final kovaweb = widget.readOnly
            ? KovawebCard(gateway: widget.endpoint)
            : null;
        final status = _StatusCard(
          status: current,
          onRefresh: _git.refresh,
          refreshing:
              _git.load == KovaGitLoad.loading ||
              _git.restartState == KovaGitRestart.restarting,
          onRestart: canRestart ? _restart : null,
          restarting: _git.restartBusy,
        );
        final branches = _BranchesCard(
          key: _branchesKey,
          readOnly: widget.readOnly,
          controller: _git,
          search: _search,
          onPick: _previewSwitch,
        );
        final history = _HistoryCard(
          readOnly: widget.readOnly,
          controller: _git,
          now: widget.now,
          onPick: _previewReset,
          onShowBranches: _showBranches,
        );
        final restartCard = _git.restartState == KovaGitRestart.idle
            ? null
            : _RestartCard(
                state: _git.restartState,
                staged:
                    current.maintenance?.phase ==
                    KovaGitMaintenancePhase.staged,
                onRefresh: _git.refresh,
              );
        final notice =
            widget.readOnly || current.applying || restartCard != null
            ? null
            : _ApplyNotice(status: current, readOnly: widget.readOnly);
        final maintenance = current.maintenance;
        final progress = maintenance == null
            ? null
            : _MaintenanceCard(
                maintenance: maintenance,
                updaterState: current.updaterState,
                inPlace: current.inPlace,
                restartEnabled: current.restartEnabled,
                onRestart: canRestart ? _restart : null,
              );
        if (box.maxWidth < kovapilotVersionWideWidth) {
          return ReadableListView(
            children: [
              ?kovaweb,
              ?restartCard,
              ?notice,
              ?progress,
              status,
              branches,
              history,
            ],
          );
        }
        // Tablets and phones on their side: status and branches on the
        // left, history on the right, each scrolling on its own.
        final width = math.min(box.maxWidth - 40, 1160.0);
        final bottom = 32 + MediaQuery.paddingOf(context).bottom;
        return Center(
          child: SizedBox(
            width: width,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ListView(
                    key: const ValueKey('git-left-column'),
                    padding: EdgeInsets.fromLTRB(0, 8, 0, bottom),
                    children: [
                      ?kovaweb,
                      ?restartCard,
                      ?notice,
                      ?progress,
                      status,
                      branches,
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: ListView(
                    key: const ValueKey('git-right-column'),
                    padding: EdgeInsets.fromLTRB(0, 8, 0, bottom),
                    children: [const SizedBox(height: 2), history],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  /// Asks first: the connection drops while the comma restarts.
  Future<void> _restart() async {
    final phase = _git.status?.maintenance?.phase;
    final inPlace = _git.status?.inPlace ?? false;
    final staged = phase == KovaGitMaintenancePhase.staged;
    final downloading = phase == KovaGitMaintenancePhase.queued;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('git-restart-dialog'),
        title: const Text('콤마를 재부팅할까요?'),
        content: Text(
          inPlace && staged
              ? '새 버전으로 재부팅해요. 실행 준비에 실패하거나 3분 안에 정상 실행되지 않으면 이전 버전으로 복구해요. 재부팅 중 1~2분간 연결이 끊겨요.'
              : inPlace && downloading
              ? '버전 변경 중이에요. 재부팅하면 변경이 중단되며, 실행 준비에 실패하면 이전 버전으로 복구해요. 재부팅 중 1~2분간 연결이 끊겨요.'
              : staged
              ? '다운로드한 새 버전으로 재부팅해요. 재부팅 중 1~2분간 연결이 끊겨요.'
              : downloading
              ? '재부팅 후 새 버전을 처음부터 다시 다운로드해요. 재부팅 중 1~2분간 연결이 끊겨요.'
              : '재부팅 중 1~2분간 연결이 끊겨요.',
          style: const TextStyle(height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const ValueKey('git-restart-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('재부팅'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // kovalink_review_fixes (L2): never sent once the screen reads only.
    if (widget.readOnly) {
      _onKovaweb();
      return;
    }
    final failure = await _git.restartComma();
    if (!mounted || failure == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(failure.message)));
  }

  /// Loading, failure or not-connected content; null once loaded.
  Widget? _body() {
    if (widget.endpoint == null) {
      return const Padding(
        key: ValueKey('git-no-endpoint'),
        padding: EdgeInsets.all(12),
        child: CommaConnectionNote(),
      );
    }
    final failure = _git.failure;
    if (_git.load == KovaGitLoad.failed && failure != null) {
      return _FailureCard(failure: failure, onRetry: _git.refresh);
    }
    if (_git.status == null) {
      return const _StateCard(
        key: ValueKey('git-loading'),
        icon: null,
        title: 'kovapilot 버전 확인 중',
      );
    }
    return null;
  }

  static String _hostLabel(String endpoint) {
    final uri = Uri.tryParse(endpoint);
    if (uri == null || uri.host.isEmpty) return endpoint;
    return uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  }
}

class _StateCard extends StatelessWidget {
  const _StateCard({
    required this.icon,
    required this.title,
    this.detail,
    this.action,
    this.tone,
    super.key,
  });

  /// Null shows a spinner.
  final IconData? icon;
  final String title;
  final String? detail;
  final Widget? action;
  final Color? tone;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 26,
                height: 26,
                child: icon == null
                    ? const Padding(
                        padding: EdgeInsets.all(3),
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                    : Icon(icon, color: tone ?? _muted),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15.5,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          if (detail != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 38),
              child: Text(
                detail!,
                style: const TextStyle(color: _muted, height: 1.45),
              ),
            ),
          ],
          if (action != null) ...[
            const SizedBox(height: 12),
            Padding(padding: const EdgeInsets.only(left: 38), child: action),
          ],
        ],
      ),
    ),
  );
}

class _FailureCard extends StatelessWidget {
  const _FailureCard({required this.failure, required this.onRetry});

  final KovaGitException failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (icon, detail) = switch (failure.kind) {
      KovaGitFailure.localOnly => (
        Icons.phonelink_lock_outlined,
        KovaGitText.localOnlyDetail,
      ),
      KovaGitFailure.transport => (Icons.wifi_off_rounded, null),
      KovaGitFailure.timeout => (Icons.hourglass_empty_rounded, null),
      KovaGitFailure.busy => (Icons.hourglass_top_rounded, null),
      KovaGitFailure.unsupported => (
        Icons.system_update_outlined,
        '콤마의 kovapilot 업데이트가 필요해요.',
      ),
      _ => (Icons.error_outline_rounded, null),
    };
    return _StateCard(
      key: ValueKey('git-failure-${failure.kind.name}'),
      icon: icon,
      tone: failure.kind == KovaGitFailure.localOnly ? _warn : null,
      title: failure.message,
      detail: detail,
      action: OutlinedButton.icon(
        onPressed: onRetry,
        icon: const Icon(Icons.refresh_rounded, size: 18),
        label: const Text('다시 시도'),
      ),
    );
  }
}

/// One line saying whether a preview can be applied, and why not.
class _ApplyNotice extends StatelessWidget {
  const _ApplyNotice({required this.status, required this.readOnly});

  final KovaGitStatus status;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final reason = kovaApplyBlockReason(status, null);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        key: const ValueKey('git-apply-notice'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: _accent.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _accent.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            Icon(
              reason == null
                  ? Icons.system_update_alt_rounded
                  : Icons.visibility_outlined,
              size: 18,
              color: _accent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                readOnly
                    ? '버전 변경과 재부팅은 콤마 설정 웹(kovaweb)에서 해 주세요.'
                    : status.inPlace && reason == null
                    ? '완전히 정차한 상태에서 적용하면 파일이 즉시 변경되고, 재부팅 후 새 버전이 실행돼요.'
                    : reason == null
                    ? '선택한 버전은 다운로드 후 재부팅할 때 적용돼요.'
                    : '지금은 미리보기만 할 수 있어요. $reason',
                style: const TextStyle(fontSize: 13, height: 1.4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A restart from this phone: sending, waiting, back, or not back.
class _RestartCard extends StatelessWidget {
  const _RestartCard({
    required this.state,
    required this.staged,
    required this.onRefresh,
  });

  final KovaGitRestart state;
  final bool staged;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final (
      IconData? icon,
      Color? tone,
      String title,
      String? detail,
    ) = switch (state) {
      KovaGitRestart.idle ||
      KovaGitRestart.sending => (null, null, '재부팅 요청 중', null),
      KovaGitRestart.restarting => (
        null,
        null,
        '콤마 재부팅 중',
        staged
            ? '새 버전으로 재부팅해요. 1~2분 뒤 연결되면 자동으로 새로고침해요.'
            : '1~2분 뒤 연결되면 자동으로 새로고침해요.',
      ),
      KovaGitRestart.back => (
        Icons.check_circle_outline_rounded,
        _accent,
        '콤마 재부팅 완료',
        null,
      ),
      KovaGitRestart.lost => (
        Icons.portable_wifi_off_rounded,
        _warn,
        '콤마 재연결 대기 중',
        '콤마 전원과 같은 와이파이·핫스팟 연결을 확인한 뒤 새로고침해 주세요.',
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: _StateCard(
        key: ValueKey('git-restart-${state.name}'),
        icon: icon,
        tone: tone,
        title: title,
        detail: detail,
        action: state == KovaGitRestart.lost
            ? OutlinedButton.icon(
                key: const ValueKey('git-restart-refresh'),
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('새로고침'),
              )
            : null,
      ),
    );
  }
}

/// How far the last 적용 got on the comma.
class _MaintenanceCard extends StatelessWidget {
  const _MaintenanceCard({
    required this.maintenance,
    this.updaterState,
    this.inPlace = false,
    this.restartEnabled = false,
    this.onRestart,
  });

  final KovaGitMaintenance maintenance;
  final String? updaterState;

  /// A kovapilot that changes its folder in place (2026-11-30).
  final bool inPlace;
  final bool restartEnabled;

  /// Restarts the comma now (staged only); null when it cannot.
  final VoidCallback? onRestart;

  @override
  Widget build(BuildContext context) {
    final target = kovaApplyTargetText(maintenance);
    final changed = kovaBranchCommitText(maintenance);
    final (
      IconData? icon,
      Color? tone,
      String title,
      String detail,
    ) = switch (maintenance.phase) {
      KovaGitMaintenancePhase.queued when inPlace => (
        null,
        null,
        '$target으로 변경 중',
        '화면을 닫아도 변경은 계속돼요. 완료되면 재부팅을 안내해요.',
      ),
      KovaGitMaintenancePhase.staged when inPlace => (
        Icons.restart_alt_rounded,
        _accent,
        '변경 완료: $changed',
        restartEnabled
            ? '재부팅하면 새 버전이 실행돼요.'
            : '완전히 정차한 뒤 재부팅하면 새 버전이 실행돼요. 재부팅이 가능해지면 다시 안내해요.',
      ),
      KovaGitMaintenancePhase.verifying => (
        null,
        null,
        '$changed 실행 확인 중',
        '실행 준비에 실패하거나 3분 안에 정상 실행되지 않으면 이전 버전으로 복구해요.',
      ),
      KovaGitMaintenancePhase.rolledBack => (
        Icons.history_rounded,
        _warn,
        '이전 버전 복구: $changed',
        kovaRollbackText(maintenance),
      ),
      KovaGitMaintenancePhase.queued => (
        null,
        null,
        '$target 다운로드 중',
        '화면을 닫아도 다운로드는 계속돼요. 완료 후 재부팅하면 적용돼요.',
      ),
      KovaGitMaintenancePhase.staged => (
        Icons.restart_alt_rounded,
        _accent,
        '$target 다운로드 완료',
        onRestart != null
            ? '재부팅하면 적용돼요.'
            : '재부팅하면 적용돼요. 콤마의 업데이트 알림에서 재부팅할 수 있어요.',
      ),
      KovaGitMaintenancePhase.installed => (
        Icons.check_circle_outline_rounded,
        _accent,
        '$target 적용 완료',
        '마지막으로 적용한 버전이에요.',
      ),
      KovaGitMaintenancePhase.failed => (
        Icons.error_outline_rounded,
        _warn,
        '$target 변경 실패',
        kovaApplyFailureText(maintenance.reason),
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: _StateCard(
        key: ValueKey('git-maintenance-${maintenance.phase.name}'),
        icon: icon,
        tone: tone,
        title: title,
        detail: detail,
        action:
            maintenance.phase == KovaGitMaintenancePhase.staged &&
                onRestart != null
            ? FilledButton.icon(
                key: const ValueKey('git-restart-staged'),
                onPressed: onRestart,
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('지금 재부팅'),
              )
            : null,
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8, top: 14),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: _muted, fontWeight: FontWeight.w700),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Short SHA in a fixed-width face; long press copies the full SHA.
class KovaCommitChip extends StatelessWidget {
  const KovaCommitChip(this.sha, {this.emphasis = false, super.key});

  final String sha;
  final bool emphasis;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: '길게 눌러 커밋 번호 복사',
    triggerMode: TooltipTriggerMode.manual,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => _copyCommit(context, sha),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: emphasis
              ? KovaTheme.accentTint
              : Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          shortCommit(sha),
          style: TextStyle(
            fontFamily: 'monospace',
            fontFamilyFallback: const ['RobotoMono', 'Menlo', 'Roboto'],
            fontSize: 12.5,
            letterSpacing: 0.3,
            fontWeight: emphasis ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    ),
  );
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value, this.note});

  final String label;
  final Widget value;
  final String? note;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 104,
          child: Text(
            label,
            style: const TextStyle(color: _muted, height: 1.5),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              value,
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    note!,
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.status,
    required this.onRefresh,
    required this.refreshing,
    this.onRestart,
    this.restarting = false,
  });

  final KovaGitStatus status;
  final VoidCallback onRefresh;
  final bool refreshing;

  /// Restarts the comma; null while it cannot.
  final VoidCallback? onRestart;
  final bool restarting;

  @override
  Widget build(BuildContext context) {
    final branch = status.branch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          '현재 버전',
          trailing: SizedBox(
            height: 28,
            child: refreshing
                ? const Padding(
                    padding: EdgeInsets.all(5),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    key: const ValueKey('git-refresh'),
                    tooltip: '새로고침',
                    padding: EdgeInsets.zero,
                    iconSize: 20,
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
          ),
        ),
        Card(
          key: const ValueKey('git-status-card'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              children: [
                _Fact(
                  label: '브랜치',
                  value: Text(
                    branch ?? '브랜치 없이 커밋 고정',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: branch == null ? _muted : null,
                      height: 1.5,
                    ),
                  ),
                ),
                _Fact(
                  label: '커밋',
                  value: Align(
                    alignment: Alignment.centerLeft,
                    child: KovaCommitChip(status.head, emphasis: true),
                  ),
                ),
                _Fact(
                  label: '업데이트 기준',
                  value: Text(
                    status.upstream ?? '없어요',
                    style: TextStyle(
                      color: status.upstream == null ? _muted : null,
                      height: 1.5,
                    ),
                  ),
                ),
                _Fact(
                  label: '수정된 파일',
                  value: Text(
                    !status.dirtyKnown && status.applying
                        ? '변경 중에는 확인 안 함'
                        : !status.dirtyKnown
                        ? '확인하지 못했어요'
                        : status.dirty
                        ? '있음'
                        : '없음',
                    key: const ValueKey('git-dirty'),
                    style: TextStyle(
                      color: status.dirty && !status.applying ? _warn : null,
                      fontWeight: status.dirty && !status.applying
                          ? FontWeight.w700
                          : null,
                      height: 1.5,
                    ),
                  ),
                  note: status.dirtyKnown && status.dirty
                      ? '버전을 변경하기 전에 수정된 파일을 확인해 주세요.'
                      : null,
                ),
                _Fact(
                  label: '업데이트',
                  value: Text(
                    kovaUpdaterStateLabel(status.updaterState),
                    style: const TextStyle(height: 1.5),
                  ),
                ),
                if (status.pinned)
                  _Fact(
                    label: '자동 업데이트',
                    value: Wrap(
                      key: const ValueKey('git-pinned'),
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          '고정됨:',
                          style: TextStyle(
                            color: _warn,
                            fontWeight: FontWeight.w700,
                            height: 1.5,
                          ),
                        ),
                        KovaCommitChip(status.pinnedCommit!),
                        const Text(
                          '· 자동 업데이트 중지',
                          style: TextStyle(
                            color: _warn,
                            fontWeight: FontWeight.w700,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                    note:
                        '재부팅해도 이 커밋이 유지돼요. ${status.pinnedBranch ?? '브랜치'}의 최신 커밋을 선택하면 자동 업데이트가 재개돼요.',
                  ),
                if (status.restartSupported) _restartRow(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

extension on _StatusCard {
  Widget _restartRow() {
    final reason = restarting ? null : kovaRestartBlockReason(status);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('git-restart'),
            onPressed: onRestart,
            icon: restarting
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.restart_alt_rounded, size: 18),
            label: Text(restarting ? '재부팅 중' : '콤마 재부팅'),
          ),
          if (reason != null) ...[
            const SizedBox(height: 6),
            Text(
              reason,
              key: const ValueKey('git-restart-reason'),
              style: const TextStyle(color: _muted, fontSize: 13, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

class _BranchesCard extends StatelessWidget {
  const _BranchesCard({
    required this.readOnly,
    required this.controller,
    required this.search,
    required this.onPick,
    super.key,
  });

  final bool readOnly;
  final KovaGitController controller;
  final TextEditingController search;
  final void Function(KovaGitBranch branch) onPick;

  @override
  Widget build(BuildContext context) {
    final all = controller.branches;
    final visible = controller.visibleBranches;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle('브랜치 ${all.length}개'),
        Card(
          key: const ValueKey('git-branches-card'),
          child: Column(
            children: [
              if (all.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                  child: TextField(
                    key: const ValueKey('git-branch-search'),
                    controller: search,
                    onChanged: controller.setQuery,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      hintText: '브랜치 검색',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      suffixIcon: controller.query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '지우기',
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                search.clear();
                                controller.setQuery('');
                              },
                            ),
                    ),
                  ),
                ),
              if (all.isEmpty)
                const _EmptyLine('콤마가 받아 둔 브랜치가 없어요.')
              else if (visible.isEmpty)
                _EmptyLine('‘${controller.query.trim()}’ 브랜치가 없어요.')
              else
                for (final (index, branch) in visible.indexed) ...[
                  if (index > 0) const Divider(height: 1, indent: 52),
                  ListTile(
                    key: ValueKey('git-branch-${branch.name}'),
                    leading: Icon(
                      Icons.call_split_rounded,
                      color: controller.isCurrent(branch) ? _accent : _muted,
                    ),
                    title: Text(
                      branch.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          KovaCommitChip(branch.commit),
                          if (controller.isCurrent(branch)) const _Tag('사용 중'),
                        ],
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => onPick(branch),
                    onLongPress: () => _copyCommit(context, branch.commit),
                  ),
                ],
              const SizedBox(height: 4),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            readOnly
                ? '길게 누르면 커밋 번호를 복사해요.'
                : (controller.status?.inPlace ?? false)
                ? '브랜치를 선택해 변경 내용을 확인하세요. '
                      '다른 브랜치의 이전 커밋은 커밋 기록에서 선택할 수 있어요.'
                : '브랜치를 선택해 변경 내용을 확인하세요. '
                      '${KovaGitBranchText.otherBranchCommits}',
            key: const ValueKey('git-branches-note'),
            style: const TextStyle(color: _muted, fontSize: 12, height: 1.4),
          ),
        ),
      ],
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.readOnly,
    required this.controller,
    required this.onPick,
    required this.onShowBranches,
    this.now,
  });

  final bool readOnly;
  final KovaGitController controller;
  final void Function(KovaGitLogEntry entry) onPick;
  final void Function(BuildContext from) onShowBranches;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final log = controller.log;
    final head = controller.status?.head;
    final inPlace = controller.status?.inPlace ?? false;
    final shown = controller.historyBranch;
    final branch = shown ?? controller.status?.branch;
    final failure = controller.logFailure;
    final block = controller.resetBlock;
    final note = [
      if (shown != null)
        '‘$shown’ 브랜치의 커밋 기록'
      else if (block == KovaGitResetBlock.detached)
        KovaGitBranchText.historyDetached
      else if (branch != null)
        KovaGitBranchText.historyOnly(branch),
      if (!readOnly && block == null) '커밋을 선택해 변경 내용을 확인하세요.',
      '길게 누르면 커밋 번호를 복사해요.',
    ].join(' ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(KovaGitBranchText.historyTitle(branch)),
        if (inPlace && controller.branches.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: DropdownButton<String?>(
              key: const ValueKey('git-history-branch'),
              isExpanded: true,
              value: shown,
              onChanged: controller.loadingMore
                  ? null
                  : (value) => controller.showHistoryOf(value),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('현재 버전 기록'),
                ),
                for (final b in controller.branches)
                  DropdownMenuItem<String?>(
                    key: ValueKey('git-history-branch-${b.name}'),
                    value: b.name,
                    child: Text('‘${b.name}’ 브랜치 기록'),
                  ),
              ],
            ),
          ),
        if (block != null)
          _ResetBlockedNotice(
            reason: switch (block) {
              KovaGitResetBlock.detached => KovaGitBranchText.detached,
              KovaGitResetBlock.notFetched => KovaGitBranchText.notFetched(
                branch ?? '',
              ),
            },
            onShowBranches: onShowBranches,
          ),
        Card(
          key: const ValueKey('git-history-card'),
          child: Column(
            children: [
              if (log.isEmpty) const _EmptyLine('커밋 기록이 없어요.'),
              for (final (index, entry) in log.indexed) ...[
                if (index > 0) const Divider(height: 1, indent: 16),
                ListTile(
                  key: ValueKey('git-commit-${entry.commit}'),
                  title: Text(
                    entry.subject.isEmpty ? '설명 없는 커밋' : entry.subject,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      color: entry.subject.isEmpty ? _muted : null,
                    ),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        KovaCommitChip(entry.commit),
                        if (entry.authorTime != null)
                          Text(
                            kovaCommitTimeLabel(entry.authorTime, now: now),
                            style: const TextStyle(color: _muted, fontSize: 12),
                          ),
                        if (entry.isMerge) const _Tag('병합 커밋', muted: true),
                        if (entry.commit == head) const _Tag('사용 중'),
                      ],
                    ),
                  ),
                  onTap: block == null ? () => onPick(entry) : null,
                  onLongPress: () => _copyCommit(context, entry.commit),
                ),
              ],
              if (failure != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Text(
                    failure.message,
                    style: const TextStyle(color: _warn, fontSize: 12.5),
                  ),
                ),
              if (controller.hasMoreLog || failure != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      key: const ValueKey('git-log-more'),
                      onPressed: controller.loadingMore
                          ? null
                          : controller.loadMore,
                      child: controller.loadingMore
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(failure != null ? '다시 시도' : '더 보기'),
                    ),
                  ),
                )
              else
                const SizedBox(height: 4),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            note,
            key: const ValueKey('git-history-note'),
            style: const TextStyle(color: _muted, fontSize: 12, height: 1.4),
          ),
        ),
      ],
    );
  }
}

/// Above the history while a reset cannot be previewed: why, what to do and
/// a way to the branch list.
class _ResetBlockedNotice extends StatelessWidget {
  const _ResetBlockedNotice({
    required this.reason,
    required this.onShowBranches,
  });

  final String reason;
  final void Function(BuildContext from) onShowBranches;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('git-reset-blocked'),
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
    decoration: BoxDecoration(
      color: _warn.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: _warn.withValues(alpha: 0.35)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.info_outline_rounded, size: 18, color: _warn),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '$reason ${KovaGitBranchText.switchFirst}',
                style: const TextStyle(fontSize: 13, height: 1.45),
              ),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const ValueKey('git-show-branches'),
            onPressed: () => onShowBranches(context),
            icon: const Icon(Icons.call_split_rounded, size: 18),
            label: const Text(KovaGitBranchText.showBranches),
          ),
        ),
      ],
    ),
  );
}

class _EmptyLine extends StatelessWidget {
  const _EmptyLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
    child: Row(
      children: [
        const Icon(Icons.inbox_outlined, size: 18, color: _muted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(color: _muted)),
        ),
      ],
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.muted = false});

  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: (muted ? _muted : _accent).withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: muted ? _muted : _accent,
      ),
    ),
  );
}

/// What a switch or reset would do, asked from the comma. 적용 hands it to
/// the comma's updater when nothing blocks it; otherwise it is off and the
/// reason is shown.
class KovaGitPreviewDialog extends StatefulWidget {
  const KovaGitPreviewDialog({
    required this.controller,
    required this.initial,
    super.key,
  });

  final KovaGitController controller;
  final KovaGitPlanRequest initial;

  @override
  State<KovaGitPreviewDialog> createState() => _KovaGitPreviewDialogState();
}

class _KovaGitPreviewDialogState extends State<KovaGitPreviewDialog> {
  KovaGitPreview? _preview;
  int _asked = 0;
  bool _sending = false;
  KovaGitException? _applyFailure;

  /// Fixed: a reset stays inside the current branch, so there is nothing to
  /// pick here.
  KovaGitPlanRequest get _request => widget.initial;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) _ask();
    });
  }

  Future<void> _ask() async {
    final ticket = ++_asked;
    setState(() {
      _preview = null;
      _applyFailure = null;
    });
    // Re-preview also refreshes permission after stopping or a refusal.
    await widget.controller.refresh();
    if (!mounted || ticket != _asked) return;
    if (widget.controller.load != KovaGitLoad.ready) {
      setState(
        () => _preview = KovaGitPreview.failed(
          widget.controller.failure ??
              const KovaGitException(
                KovaGitFailure.transport,
                KovaGitText.transport,
              ),
        ),
      );
      return;
    }
    final preview = await widget.controller.preview(_request);
    if (!mounted || ticket != _asked) return;
    setState(() => _preview = preview);
  }

  bool get _isReset => _request.operation == KovaGitOperation.reset;

  Future<void> _apply(KovaGitPlan plan) async {
    setState(() {
      _sending = true;
      _applyFailure = null;
    });
    final failure = await widget.controller.apply(_request, plan);
    if (!mounted) return;
    if (failure == null) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(plan.inPlace ? '버전 변경을 시작했어요.' : '새 버전 다운로드를 시작했어요.'),
            duration: const Duration(seconds: 3),
          ),
        );
      return;
    }
    setState(() {
      _sending = false;
      _applyFailure = failure;
    });
  }

  /// A switch to a branch other than the current one: after it, that
  /// branch's history is where its commits are picked.
  bool get _isOtherBranch =>
      !_isReset &&
      !(widget.controller.status?.inPlace ?? false) &&
      _request.branch != widget.controller.resetBranch;

  /// An older commit of a branch the comma is not on, in one change.
  bool get _otherBranchCommit =>
      _isReset &&
      (widget.controller.status?.inPlace ?? false) &&
      _request.branch != widget.controller.status?.branch;

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final plan = preview?.plan;
    final status = widget.controller.status;
    // Before the preview answers only the comma-wide reason can be known.
    final blocked = kovaApplyBlockReason(status, plan);
    final applyFailure = _applyFailure;
    return AlertDialog(
      key: const ValueKey('git-preview-dialog'),
      title: Text(_isReset ? '커밋 변경 미리보기' : '브랜치 변경 미리보기'),
      scrollable: true,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_isReset) ...[
              _DialogNote(
                key: const ValueKey('git-reset-branch-fixed'),
                icon: Icons.call_split_rounded,
                text: _otherBranchCommit
                    ? '‘${_request.branch}’ 브랜치의 선택한 커밋으로 변경해요.'
                    : KovaGitBranchText.resetInside(_request.branch),
              ),
              const SizedBox(height: 6),
            ],
            if (preview == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                    SizedBox(width: 12),
                    Expanded(child: Text('변경 내용 확인 중')),
                  ],
                ),
              )
            else if (preview.failure case final failure?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline_rounded, color: _warn),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        failure.message,
                        key: const ValueKey('git-preview-failure'),
                        style: const TextStyle(height: 1.45),
                      ),
                    ),
                  ],
                ),
              )
            else if (plan != null)
              _PlanFacts(plan: plan),
            if (_isOtherBranch) ...[
              const SizedBox(height: 10),
              _DialogNote(
                key: const ValueKey('git-switch-then-pick'),
                icon: Icons.history_rounded,
                text: KovaGitBranchText.pickAfterSwitch(_request.branch),
              ),
            ],
            if (applyFailure != null) ...[
              const SizedBox(height: 12),
              Row(
                key: const ValueKey('git-apply-failure'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.error_outline_rounded, color: _warn),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      applyFailure.message,
                      style: const TextStyle(height: 1.45),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            if (blocked != null)
              Row(
                key: const ValueKey('git-apply-locked'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    size: 16,
                    color: _muted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      blocked,
                      style: const TextStyle(color: _muted, fontSize: 12.5),
                    ),
                  ),
                ],
              )
            else if (plan != null)
              _DialogNote(
                key: const ValueKey('git-apply-ready'),
                icon: Icons.system_update_alt_rounded,
                text: plan.inPlace
                    ? '완전히 정차한 상태에서 적용하면 파일이 즉시 변경돼요. 재부팅 후 실행 준비에 실패하거나 3분 안에 정상 실행되지 않으면 이전 버전으로 복구해요.'
                    : '다운로드한 버전은 재부팅할 때 적용돼요.',
              ),
          ],
        ),
      ),
      actions: [
        if (preview?.failure != null || applyFailure != null || blocked != null)
          TextButton(
            onPressed: _sending ? null : _ask,
            child: const Text('다시 확인'),
          ),
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: const Text('닫기'),
        ),
        FilledButton(
          key: const ValueKey('git-apply'),
          onPressed:
              plan == null ||
                  blocked != null ||
                  _sending ||
                  applyFailure != null
              ? null
              : () => _apply(plan),
          child: _sending
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('적용'),
        ),
      ],
    );
  }
}

/// One quiet line with an icon at the top or bottom of a preview.
class _DialogNote extends StatelessWidget {
  const _DialogNote({required this.icon, required this.text, super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 1),
        child: Icon(icon, size: 17, color: _accent),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(text, style: const TextStyle(fontSize: 13.5, height: 1.4)),
      ),
    ],
  );
}

/// A warning box in a preview.
class _Warning extends StatelessWidget {
  const _Warning({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _warn.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: _warn.withValues(alpha: 0.4)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.warning_amber_rounded, color: _warn, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(height: 1.45))),
      ],
    ),
  );
}

class _PlanFacts extends StatelessWidget {
  const _PlanFacts({required this.plan});

  final KovaGitPlan plan;

  @override
  Widget build(BuildContext context) {
    Widget where(String? branch, String commit) => Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          branch ?? '브랜치 없음',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: branch == null ? _muted : null,
          ),
        ),
        KovaCommitChip(commit),
      ],
    );

    return Column(
      key: const ValueKey('git-plan'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Fact(label: '현재', value: where(plan.beforeBranch, plan.beforeHead)),
        _Fact(
          label: '변경 후',
          value: where(plan.branch, plan.commit),
          note:
              plan.operation == KovaGitOperation.reset && plan.behindBranchHead
              ? '${plan.branch}의 이전 커밋으로 변경해요.'
              : null,
        ),
        _Fact(
          label: plan.dirtyKnown ? '변경 파일' : '커밋 간 변경 파일',
          value: Text(
            plan.isNoOp ? '없어요' : '${plan.changedFileCount}개',
            key: const ValueKey('git-plan-files'),
            style: const TextStyle(fontWeight: FontWeight.w700, height: 1.5),
          ),
        ),
        if (plan.requiresRestart && !plan.isNoOp)
          _Fact(
            label: '재부팅',
            value: Text(
              plan.inPlace ? '새 버전 실행에 필요해요.' : '적용하려면 재부팅이 필요해요.',
              style: const TextStyle(height: 1.5),
            ),
          ),
        if (plan.inPlace && plan.pins && !plan.isNoOp)
          _Fact(
            label: '자동 업데이트',
            value: const Text(
              '이 커밋으로 고정되며 자동 업데이트가 중지돼요.',
              key: ValueKey('git-plan-pins'),
              style: TextStyle(fontWeight: FontWeight.w700, height: 1.5),
            ),
            note: '재부팅해도 유지돼요. ${plan.branch}의 최신 커밋을 선택하면 고정이 해제돼요.',
          ),
        if (plan.inPlace && plan.pins && !plan.pinHonored)
          _Warning(
            key: const ValueKey('git-plan-pin-unknown'),
            text:
                '이 버전은 커밋 고정을 지원하지 않아요. 시동을 끈 동안 자동 업데이트되어 다음 시동에 최신 버전으로 바뀔 수 있어요.',
          ),
        if (plan.inPlace && !plan.guarded)
          _Warning(
            key: const ValueKey('git-plan-unguarded'),
            text:
                '이 버전은 문제 발생 시 자동 복구를 지원하지 않아요. 앱에서 변경하지 못할 수 있으며, 복구에 SSH 접속이 필요할 수 있어요.',
          ),
        if (plan.inPlace && (plan.dirty || !plan.dirtyKnown))
          _Warning(
            key: const ValueKey('git-plan-dirty'),
            text: !plan.dirtyKnown
                ? '수정된 파일을 확인하지 못했어요. 수정 내용이 있으면 변경 시 삭제되며 보관되지 않아요.'
                : '직접 수정한 파일 ${plan.dirtyCount ?? plan.dirtyFiles.length}개의 수정 내용이 삭제돼요(보관되지 않음)'
                      '${plan.dirtyFiles.isEmpty ? '.' : ': ${plan.dirtyFiles.take(5).join(', ')}${(plan.dirtyCount ?? 0) > 5 ? ' …' : ''}'}',
          ),
        if (!plan.inPlace && (!plan.dirtyKnown || plan.dirty))
          Container(
            key: const ValueKey('git-plan-dirty'),
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _warn.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _warn.withValues(alpha: 0.4)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.warning_amber_rounded, color: _warn, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    plan.dirtyKnown
                        ? '수정된 파일이 있어요. 버전 변경 시 수정 내용이 사라질 수 있으니 먼저 확인해 주세요.'
                        : '콤마에서 직접 수정한 파일이 있는지 확인하지 못했어요.',
                    style: const TextStyle(height: 1.45),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 설정 → kovapilot tab: the way into [KovapilotVersionScreen].
class KovapilotVersionEntry extends StatelessWidget {
  const KovapilotVersionEntry({
    required this.endpoint,
    this.sessionFor,
    super.key,
  });

  /// The comma's gateway origin the screen will read from.
  final String? endpoint;

  /// See [KovapilotVersionScreen.sessionFor].
  final GatewaySession? Function(String address)? sessionFor;

  void _openGit(BuildContext context) => KovaRoutes.open(
    context,
    KovapilotVersionScreen.route(endpoint: endpoint, sessionFor: sessionFor),
  );

  void _openModels(BuildContext context) => KovaRoutes.open(
    context,
    KovaPageRoute<void>(
      name: '/settings/kovapilot/models',
      builder: (_) =>
          ModelSelectionScreen(endpoint: endpoint, sessionFor: sessionFor),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final stacked =
          box.maxWidth < 340 || MediaQuery.textScalerOf(context).scale(14) > 20;
      final modelButton = IconButton(
        key: const ValueKey('model-selection-entry'),
        tooltip: '주행 모델 목록·다운로드',
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        icon: const Icon(Icons.memory),
        onPressed: () => _openModels(context),
      );
      return Card(
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    key: const ValueKey('kovapilot-version-entry'),
                    onTap: () => _openGit(context),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.commit_rounded),
                              Spacer(),
                              Icon(Icons.chevron_right_rounded),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'kovapilot 버전',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          const Text('브랜치와 커밋 기록'),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        modelButton,
                        const SizedBox(width: 4),
                        const Expanded(child: Text('주행 모델 목록·다운로드')),
                      ],
                    ),
                  ),
                ],
              )
            : ListTile(
                key: const ValueKey('kovapilot-version-entry'),
                leading: const Icon(Icons.commit_rounded),
                title: const Text('kovapilot 버전'),
                subtitle: const Text('브랜치와 커밋 기록'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    modelButton,
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
                onTap: () => _openGit(context),
              ),
      );
    },
  );
}
