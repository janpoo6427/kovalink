// State for the kovapilot version screen: current checkout, fetched origin
// branches, HEAD history pages, switch/reset previews, and applying a
// previewed change when the comma allows it. After an apply the status is
// read again every few seconds while the comma downloads, until the change
// is staged (moves on the next start) or fails. 콤마 다시 켜기 asks the comma
// to restart and reads the status until it went away and answers again.
//
// A reset only ever goes back inside the branch the comma is on: the
// history the gateway gives is that branch's (HEAD), so a commit of another
// branch is reached by switching to that branch first and picking from its
// history after the next read.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kovalink/src/kovapilot_git/git_client.dart';
import 'package:kovalink/src/kovapilot_git/git_models.dart';

typedef KovaGitClientFactory = KovaGitClient? Function(String endpoint);

enum KovaGitLoad { idle, loading, ready, failed }

/// Why the history cannot be used for a reset right now.
enum KovaGitResetBlock {
  /// HEAD is detached: there is no current branch to stay inside.
  detached,

  /// The current branch is not among the fetched origin branches, so the
  /// comma has nothing to check a reset against.
  notFetched,
}

/// Words for the branch-first rule. Kept together so the screen and the
/// tests agree.
abstract final class KovaGitBranchText {
  /// A reset preview refused with 400: the commit is not in [branch]'s
  /// history on the comma (for example a commit made only on the comma).
  static String notInBranch(String branch) =>
      '이 커밋은 ‘$branch’ 브랜치 기록에 없어서 되돌릴 수 없어요.';

  static const detached = '지금 콤마는 브랜치 없이 커밋에 고정돼 있어서 여기서 되돌릴 수 없어요.';

  static String notFetched(String branch) =>
      '지금 브랜치 ‘$branch’는 콤마가 받아 둔 브랜치 목록에 없어서 여기서 되돌릴 수 없어요.';

  static const switchFirst = '먼저 브랜치로 바꿔 주세요.';

  static String resetInside(String branch) => '지금 브랜치 ‘$branch’ 안에서 되돌려요.';

  static String pickAfterSwitch(String branch) =>
      '바꾼 뒤 ‘$branch’의 커밋 기록에서 되돌릴 커밋을 고를 수 있어요.';

  static const otherBranchCommits =
      '다른 브랜치의 커밋으로 가려면 먼저 그 브랜치로 바꾼 뒤, 그 브랜치의 커밋 기록에서 골라요.';

  static String historyTitle(String? branch) =>
      branch == null ? '커밋 기록' : '‘$branch’ 커밋 기록';

  static String historyOnly(String branch) => '지금 브랜치 ‘$branch’의 커밋만 보여요.';

  static const historyDetached = '지금 고정된 커밋까지의 기록이에요.';

  static const showBranches = '브랜치 목록 보기';
}

/// Where a restart from this phone is.
enum KovaGitRestart {
  idle,

  /// The request is on its way.
  sending,

  /// The comma took it; waiting for it to go away and answer again.
  restarting,

  /// It answered again after going away.
  back,

  /// It did not answer again within [KovaGitController.restartTimeout].
  lost,
}

/// Result of a preview: either a plan or a failure line.
class KovaGitPreview {
  const KovaGitPreview.plan(KovaGitPlan this.plan) : failure = null;
  const KovaGitPreview.failed(KovaGitException this.failure) : plan = null;
  final KovaGitPlan? plan;
  final KovaGitException? failure;
}

class KovaGitController extends ChangeNotifier {
  KovaGitController({
    KovaGitClientFactory? clientFactory,
    this.pageSize = 20,
    this.followInterval = const Duration(seconds: 3),
    this.restartTimeout = const Duration(minutes: 4),
  }) : _clientFactory = clientFactory ?? KovaGitClient.tryCreate;

  final KovaGitClientFactory _clientFactory;
  final int pageSize;

  /// How often the status is read while the comma downloads an applied
  /// change.
  final Duration followInterval;
  Timer? _follow;
  bool _following = false;

  /// An apply request is on its way to the comma.
  bool sending = false;

  /// How long a restart may take before the screen says it is not back.
  final Duration restartTimeout;
  KovaGitRestart restartState = KovaGitRestart.idle;
  Timer? _restartTimer;
  int _restartTicks = 0;
  bool _restartSawDown = false;
  bool _restartReading = false;

  bool get restartBusy =>
      restartState == KovaGitRestart.sending ||
      restartState == KovaGitRestart.restarting;

  KovaGitClient? _client;
  String? _endpoint;
  int _generation = 0;
  bool _disposed = false;

  KovaGitLoad load = KovaGitLoad.idle;
  KovaGitException? failure;
  KovaGitStatus? status;
  List<KovaGitBranch> branches = const [];
  List<KovaGitLogEntry> log = const [];
  int? nextCursor;
  bool loadingMore = false;
  KovaGitException? logFailure;
  String query = '';

  /// The origin branch whose history is shown, or null for the comma's
  /// own (HEAD). Only a kovapilot that changes in place
  /// ([KovaGitStatus.inPlace]) shows another branch's history, so an older
  /// commit of it is reached in one change (janpoo6427 2026-11-30).
  String? historyBranch;

  /// Bumped when the screen should ask to restart after an in-place change:
  /// the change just finished, or the server enabled restart with it waiting.
  int restartAsk = 0;

  String? get endpoint => _endpoint;
  bool get hasMoreLog => nextCursor != null;

  /// Branches matching [query] (case-insensitive substring), the tracked
  /// branch first, then by name.
  List<KovaGitBranch> get visibleBranches {
    final needle = query.trim().toLowerCase();
    final tracked = status?.upstreamBranch;
    final list = [
      for (final branch in branches)
        if (needle.isEmpty || branch.name.toLowerCase().contains(needle))
          branch,
    ];
    list.sort((a, b) {
      if (a.name == tracked) return -1;
      if (b.name == tracked) return 1;
      return a.name.compareTo(b.name);
    });
    return list;
  }

  /// The origin branch that matches the checkout: the tracked branch, else
  /// the local branch name when origin has it, else null.
  String? get defaultResetBranch {
    final names = {for (final b in branches) b.name};
    final tracked = status?.upstreamBranch;
    if (tracked != null && names.contains(tracked)) return tracked;
    final local = status?.branch;
    if (local != null && names.contains(local)) return local;
    return null;
  }

  /// The only branch a reset is checked against: the branch whose history is
  /// shown on a comma that changes in place, else the current branch
  /// ([defaultResetBranch]) while HEAD is on one, null when HEAD is detached
  /// or origin does not have it ([resetBlock] says which).
  String? get resetBranch {
    final current = status;
    if (current == null) return null;
    if (current.inPlace && historyBranch != null) return historyBranch;
    if (current.detached) return null;
    return defaultResetBranch;
  }

  /// Why a commit of the history cannot be previewed as a reset, or null
  /// when it can (or nothing is loaded yet).
  KovaGitResetBlock? get resetBlock {
    final current = status;
    if (current == null) return null;
    if (current.inPlace && historyBranch != null) return null;
    if (current.detached) return KovaGitResetBlock.detached;
    if (defaultResetBranch == null) return KovaGitResetBlock.notFetched;
    return null;
  }

  /// Reset preview request for [commit] inside [resetBranch], or null
  /// while [resetBlock] is set.
  KovaGitPlanRequest? resetRequest(String commit) {
    final branch = resetBranch;
    if (branch == null) return null;
    return KovaGitPlanRequest.resetTo(branch: branch, commit: commit);
  }

  /// Shows the history of the fetched origin [branch] (null: the comma's
  /// own). Only on a comma that changes in place.
  Future<void> showHistoryOf(String? branch) async {
    if (branch == historyBranch) return;
    if (branch != null && !(status?.inPlace ?? false)) return;
    historyBranch = branch;
    await _reloadLog();
  }

  Future<void> _reloadLog() async {
    final client = _client;
    if (client == null) return;
    final generation = ++_generation;
    loadingMore = true;
    logFailure = null;
    _notify();
    try {
      final page = await client.log(limit: pageSize, branch: historyBranch);
      if (generation != _generation || _disposed) return;
      log = List.unmodifiable(page.entries);
      nextCursor = page.nextCursor;
    } on KovaGitException catch (error) {
      if (generation != _generation || _disposed) return;
      log = const [];
      nextCursor = null;
      logFailure = error;
    } finally {
      if (generation == _generation && !_disposed) {
        loadingMore = false;
        _notify();
      }
    }
  }

  /// True when [branch] is what the comma runs now.
  bool isCurrent(KovaGitBranch branch) {
    final current = status;
    if (current == null) return false;
    return branch.commit == current.head &&
        (branch.name == current.upstreamBranch ||
            branch.name == current.branch);
  }

  void setQuery(String value) {
    if (value == query) return;
    query = value;
    _notify();
  }

  /// Reads status, branches and the first history page from [endpoint].
  Future<void> open(String endpoint) async {
    if (_endpoint != endpoint || _client == null) {
      _client?.close();
      _endpoint = endpoint;
      _client = _clientFactory(endpoint);
    }
    await refresh();
  }

  Future<void> refresh() async {
    final client = _client;
    final generation = ++_generation;
    if (client == null) {
      load = KovaGitLoad.failed;
      failure = const KovaGitException(
        KovaGitFailure.transport,
        KovaGitText.transport,
      );
      _notify();
      return;
    }
    load = KovaGitLoad.loading;
    failure = null;
    if (restartState == KovaGitRestart.back ||
        restartState == KovaGitRestart.lost) {
      restartState = KovaGitRestart.idle;
    }
    _notify();
    try {
      // The gateway runs one inspection at a time (`git_busy` otherwise),
      // so the three reads go one after another.
      final nextStatus = await client.status();
      final nextBranches = await client.branches();
      if (!nextStatus.inPlace ||
          (historyBranch != null &&
              !nextBranches.any((b) => b.name == historyBranch))) {
        historyBranch = null;
      }
      final page = await client.log(limit: pageSize, branch: historyBranch);
      if (generation != _generation || _disposed) return;
      _noteRestartAsk(status, nextStatus);
      status = nextStatus;
      branches = List.unmodifiable(nextBranches);
      log = List.unmodifiable(page.entries);
      nextCursor = page.nextCursor;
      logFailure = null;
      load = KovaGitLoad.ready;
    } on KovaGitException catch (error) {
      if (generation != _generation || _disposed) return;
      failure = error;
      load = KovaGitLoad.failed;
    }
    _syncFollow();
    _notify();
  }

  /// True while the comma is downloading an applied change: worth reading
  /// the status again soon.
  bool get downloading =>
      status?.maintenance?.phase == KovaGitMaintenancePhase.queued;

  /// An in-place change waits for a restart or is checked after one: read
  /// the status again soon to see restart permission and the result.
  bool get _watchingInPlace {
    final current = status;
    if (current == null || !current.inPlace) return false;
    final phase = current.maintenance?.phase;
    return phase == KovaGitMaintenancePhase.staged ||
        phase == KovaGitMaintenancePhase.verifying;
  }

  void _noteRestartAsk(KovaGitStatus? before, KovaGitStatus after) {
    final m = after.maintenance;
    if (before == null ||
        !after.inPlace ||
        m == null ||
        m.phase != KovaGitMaintenancePhase.staged) {
      return;
    }
    final prior = before.maintenance;
    final wasStaged =
        prior?.phase == KovaGitMaintenancePhase.staged &&
        prior?.commit == m.commit &&
        prior?.branch == m.branch;
    final enabled = after.restartEnabled;
    if (!wasStaged || (enabled && !before.restartEnabled)) {
      restartAsk++;
    }
  }

  void _syncFollow() {
    if (_disposed || !(downloading || _watchingInPlace)) {
      _follow?.cancel();
      _follow = null;
      return;
    }
    _follow ??= Timer.periodic(followInterval, (_) => _followOnce());
  }

  /// One status read while downloading. A failed read keeps the last status;
  /// one that will not get better (not a timeout or a busy comma) stops.
  Future<void> _followOnce() async {
    final client = _client;
    if (client == null || _following || _disposed) return;
    final generation = _generation;
    _following = true;
    try {
      final next = await client.status();
      if (generation != _generation || _disposed) return;
      final wasDownloading = downloading;
      final before = status;
      _noteRestartAsk(before, next);
      status = next;
      if ((wasDownloading && !downloading) ||
          before?.maintenance?.phase != next.maintenance?.phase) {
        // Staged, failed or already installed: read everything once more.
        unawaited(refresh());
        return;
      }
      _syncFollow();
      _notify();
    } on KovaGitException catch (error) {
      if (!error.retryable) {
        _follow?.cancel();
        _follow = null;
      }
    } finally {
      _following = false;
    }
  }

  /// Applies [plan], the comma's preview of [request]. Null when the comma
  /// took it (the status then follows the download), else why not. Only
  /// one at a time.
  Future<KovaGitException?> apply(
    KovaGitPlanRequest request,
    KovaGitPlan plan,
  ) async {
    final client = _client;
    if (client == null) {
      return const KovaGitException(
        KovaGitFailure.transport,
        KovaGitText.transport,
      );
    }
    if (sending) {
      return const KovaGitException(KovaGitFailure.busy, KovaGitText.busy);
    }
    sending = true;
    _notify();
    try {
      // Never reuse stale permission, including for a same-branch pull.
      final current = await client.status();
      if (_disposed || client != _client) {
        return const KovaGitException(
          KovaGitFailure.transport,
          KovaGitText.transport,
        );
      }
      status = current;
      if (!current.mutationEnabled || !plan.mutationEnabled) {
        return const KovaGitException(
          KovaGitFailure.mutationDisabled,
          KovaGitText.mutationDisabled,
        );
      }
      await client.apply(plan.planDigest, request: request);
    } on KovaGitException catch (error) {
      return error;
    } finally {
      sending = false;
      _notify();
    }
    if (!_disposed) await refresh();
    return null;
  }

  /// Asks the comma to restart. Null when it took it (the status is then
  /// read until the comma went away and answers again), else why not.
  Future<KovaGitException?> restartComma() async {
    final client = _client;
    if (client == null) {
      return const KovaGitException(
        KovaGitFailure.transport,
        KovaGitText.transport,
      );
    }
    if (restartBusy) {
      return const KovaGitException(KovaGitFailure.busy, KovaGitText.busy);
    }
    restartState = KovaGitRestart.sending;
    _notify();
    try {
      // Check again after confirmation; missing/failed reads stay closed.
      final current = await client.status();
      if (_disposed || client != _client) {
        throw const KovaGitException(
          KovaGitFailure.transport,
          KovaGitText.transport,
        );
      }
      status = current;
      if (!current.restartEnabled) {
        throw const KovaGitException(
          KovaGitFailure.restartBlocked,
          KovaGitText.restartBlocked,
        );
      }
      await client.restart();
    } on KovaGitException catch (error) {
      restartState = KovaGitRestart.idle;
      _notify();
      return error;
    }
    if (_disposed) return null;
    restartState = KovaGitRestart.restarting;
    _restartTicks = 0;
    _restartSawDown = false;
    _follow?.cancel();
    _follow = null;
    _restartTimer?.cancel();
    _restartTimer = Timer.periodic(followInterval, (_) => _restartOnce());
    _notify();
    return null;
  }

  /// One status read while restarting. Back once a read works after one
  /// failed (the comma went away), or when the staged update shows up as
  /// installed.
  Future<void> _restartOnce() async {
    final client = _client;
    if (client == null || _restartReading || _disposed) return;
    _restartTicks++;
    if (followInterval * _restartTicks > restartTimeout) {
      _restartTimer?.cancel();
      _restartTimer = null;
      restartState = KovaGitRestart.lost;
      _notify();
      return;
    }
    _restartReading = true;
    try {
      final next = await client.status();
      if (_disposed || restartState != KovaGitRestart.restarting) return;
      final installed =
          status?.maintenance?.phase == KovaGitMaintenancePhase.staged &&
          next.maintenance?.phase == KovaGitMaintenancePhase.installed;
      if (!_restartSawDown && !installed) return;
      _restartTimer?.cancel();
      _restartTimer = null;
      await refresh();
      if (_disposed) return;
      restartState = KovaGitRestart.back;
      _notify();
    } on KovaGitException {
      _restartSawDown = true;
    } finally {
      _restartReading = false;
    }
  }

  Future<void> loadMore() async {
    final client = _client;
    final cursor = nextCursor;
    if (client == null || cursor == null || loadingMore) return;
    final generation = _generation;
    loadingMore = true;
    logFailure = null;
    _notify();
    try {
      final page = await client.log(
        limit: pageSize,
        cursor: cursor,
        branch: historyBranch,
      );
      if (generation != _generation || _disposed) return;
      final known = {for (final e in log) e.commit};
      log = List.unmodifiable([
        ...log,
        for (final entry in page.entries)
          if (known.add(entry.commit)) entry,
      ]);
      nextCursor = page.nextCursor;
    } on KovaGitException catch (error) {
      if (generation != _generation || _disposed) return;
      logFailure = error;
    } finally {
      if (generation == _generation && !_disposed) {
        loadingMore = false;
        _notify();
      }
    }
  }

  /// Asks the comma what a switch or reset would do. Never applies it.
  /// A reset the comma refuses (400) is a commit outside that branch's
  /// history and says so; every other failure keeps its own line.
  Future<KovaGitPreview> preview(KovaGitPlanRequest request) async {
    final client = _client;
    if (client == null) {
      return const KovaGitPreview.failed(
        KovaGitException(KovaGitFailure.transport, KovaGitText.transport),
      );
    }
    try {
      return KovaGitPreview.plan(await client.plan(request));
    } on KovaGitException catch (error) {
      if (request.operation == KovaGitOperation.reset &&
          error.kind == KovaGitFailure.invalidRequest) {
        return KovaGitPreview.failed(
          KovaGitException(
            error.kind,
            KovaGitBranchText.notInBranch(request.branch),
            statusCode: error.statusCode,
            code: error.code,
          ),
        );
      }
      return KovaGitPreview.failed(error);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _follow?.cancel();
    _follow = null;
    _restartTimer?.cancel();
    _restartTimer = null;
    _generation++;
    _client?.close();
    _client = null;
    super.dispose();
  }
}
