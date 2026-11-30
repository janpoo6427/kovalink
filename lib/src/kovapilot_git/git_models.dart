// Typed view of the kovapilot gateway Git maintenance API
// (kovapilot `docs/kovapilot/KOVALINK_GATEWAY.md`; apply at
// `master@bccedd3ab`). The gateway inspects the device checkout and
// previews a branch switch or a reset. When it says `mutationEnabled`
// (registered phone, Park and disengaged or offroad, updater idle), `POST /v1/git/apply`
// hands the previewed change to the comma's updater, which downloads and
// stages it; the comma moves to it on its next start.

final RegExp _fullSha = RegExp(r'^[0-9a-f]{40}$');
final RegExp _digest = RegExp(r'^[0-9a-f]{64}$');

/// True for a full 40-character lowercase commit SHA, the only form the
/// gateway accepts for a reset target.
bool isFullCommitSha(Object? value) =>
    value is String && _fullSha.hasMatch(value);

/// Short form shown on screen; the full SHA is what gets copied.
String shortCommit(String sha, {int length = 9}) =>
    sha.length <= length ? sha : sha.substring(0, length);

/// A Git answer that does not match the contract. The reason is for
/// developers and tests; screens show one plain line instead.
class KovaGitFormatException implements Exception {
  const KovaGitFormatException(this.reason);
  final String reason;

  @override
  String toString() => 'KovaGitFormatException: $reason';
}

Map<String, dynamic> _object(Object? json, String what) {
  if (json is Map<String, dynamic>) return json;
  if (json is Map) return json.cast<String, dynamic>();
  throw KovaGitFormatException('$what must be a JSON object');
}

String _sha(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (!isFullCommitSha(value)) {
    throw KovaGitFormatException('$key must be a full commit SHA');
  }
  return value as String;
}

String? _optionalString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String) throw KovaGitFormatException('$key must be a string');
  return value.isEmpty ? null : value;
}

String _string(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw KovaGitFormatException('$key must be a non-empty string');
  }
  return value;
}

bool _bool(Map<String, dynamic> json, String key, {bool? fallback}) {
  final value = json[key];
  if (value is bool) return value;
  if (value == null && fallback != null) return fallback;
  throw KovaGitFormatException('$key must be a boolean');
}

enum KovaGitMaintenancePhase {
  /// The updater has the request and is downloading it (a kovapilot from
  /// 2026-11-30: the comma is changing its folder now).
  queued,

  /// Downloaded and ready; the comma moves to it on its next start (from
  /// 2026-11-30: the folder is changed, a restart runs it).
  staged,

  /// Started after an in-place change; the comma checks it comes up.
  verifying,

  /// The comma now runs the requested commit.
  installed,

  /// The updater stopped; [KovaGitMaintenance.reason] says where.
  failed,

  /// It did not build or come up; the previous commit is back
  /// ([KovaGitMaintenance.reason] says why).
  rolledBack;

  static KovaGitMaintenancePhase? fromWire(Object? value) {
    for (final phase in values) {
      if (phase.name == value) return phase;
    }
    return null;
  }
}

/// The last change asked through `POST /v1/git/apply`, as the gateway
/// describes it (`maintenance` in status and in the apply answer).
class KovaGitMaintenance {
  const KovaGitMaintenance({
    required this.phase,
    required this.branch,
    this.commit,
    this.reason,
    this.rolledBackFrom,
    this.detail = const [],
  });

  factory KovaGitMaintenance.fromJson(Object? json) {
    final map = _object(json, 'maintenance');
    final phase = KovaGitMaintenancePhase.fromWire(map['phase']);
    if (phase == null) {
      throw const KovaGitFormatException('maintenance phase is unknown');
    }
    final commit = map['commit'];
    final from = map['rolledBackFrom'];
    final detail = map['detail'];
    return KovaGitMaintenance(
      phase: phase,
      branch: _string(map, 'branch'),
      commit: isFullCommitSha(commit) ? commit as String : null,
      reason: _optionalString(map, 'reason'),
      rolledBackFrom: isFullCommitSha(from) ? from as String : null,
      detail: detail is List
          ? List.unmodifiable(detail.whereType<String>())
          : const [],
    );
  }

  final KovaGitMaintenancePhase phase;
  final String branch;
  final String? commit;

  /// Why it failed (`checkoutChanged`, `stagingMissing`,
  /// `workingTreeChanged`, `stagingFailed`; in place: `fetchFailed`,
  /// `submoduleFetchFailed`, `targetMissing`, `switchFailed`,
  /// `restoreFailed`, `interrupted`; rolled back: `buildFailed`,
  /// `startTimeout`), or null.
  final String? reason;

  /// The commit that did not come up (rolled back only).
  final String? rolledBackFrom;

  /// Processes that died while it came up (rolled back only).
  final List<String> detail;

  /// Still with the updater: nothing else can be applied meanwhile.
  bool get active =>
      phase == KovaGitMaintenancePhase.queued ||
      phase == KovaGitMaintenancePhase.staged ||
      phase == KovaGitMaintenancePhase.verifying;
}

/// `maintenance` of a `POST /v1/git/apply` answer.
KovaGitMaintenance parseKovaGitApply(Object? json) {
  final map = _object(json, 'apply response');
  return KovaGitMaintenance.fromJson(map['maintenance']);
}

/// `GET /v1/git/status`.
class KovaGitStatus {
  const KovaGitStatus({
    required this.head,
    this.branch,
    this.upstream,
    this.dirty = false,
    this.dirtyKnown = true,
    this.updaterState,
    this.mutationEnabled = false,
    this.mutationBlock,
    this.maintenance,
    this.restartEnabled = false,
    this.restartSupported = false,
    this.pullEnabled = false,
    this.pullSupported = false,
    this.inPlace = false,
    this.parked,
    this.dirtyCount,
    this.dirtyFiles = const [],
    this.pinnedCommit,
    this.pinnedBranch,
  });

  factory KovaGitStatus.fromJson(Object? json) {
    final map = _object(json, 'status');
    // UpdaterState is a free-form Params string on the device; anything that
    // is not a string is treated as unknown rather than failing the screen.
    final updater = map['updaterState'];
    final files = map['dirtyFiles'];
    final count = map['dirtyCount'];
    final pin = map['pinned'];
    final pinCommit =
        pin is Map &&
            pin['commit'] is String &&
            _fullSha.hasMatch(pin['commit'] as String)
        ? pin['commit'] as String
        : null;
    return KovaGitStatus(
      head: _sha(map, 'head'),
      branch: _optionalString(map, 'branch'),
      upstream: _optionalString(map, 'upstream'),
      dirty: _bool(map, 'dirty'),
      dirtyKnown: _bool(map, 'dirtyKnown', fallback: true),
      updaterState: updater is String && updater.trim().isNotEmpty
          ? updater.trim()
          : null,
      mutationEnabled: _bool(map, 'mutationEnabled', fallback: false),
      mutationBlock: map['mutationBlock'] is String
          ? map['mutationBlock'] as String
          : null,
      // An entry this app cannot read is shown as none rather than failing
      // the whole screen.
      maintenance: _maintenanceOrNull(map['maintenance']),
      restartEnabled: map['restartEnabled'] == true,
      restartSupported: map['restartEnabled'] is bool,
      pullEnabled: map['pullEnabled'] == true,
      pullSupported: map['pullEnabled'] is bool,
      inPlace: map['inPlace'] == true,
      parked: map['parked'] is bool ? map['parked'] as bool : null,
      dirtyCount: count is int && count >= 0 ? count : null,
      dirtyFiles: files is List
          ? List.unmodifiable(files.whereType<String>())
          : const [],
      pinnedCommit: pinCommit,
      pinnedBranch: pinCommit != null && pin is Map && pin['branch'] is String
          ? pin['branch'] as String
          : null,
    );
  }

  static KovaGitMaintenance? _maintenanceOrNull(Object? json) {
    if (json == null) return null;
    try {
      return KovaGitMaintenance.fromJson(json);
    } on KovaGitFormatException {
      return null;
    }
  }

  /// Current local branch, or null when HEAD is detached.
  final String? branch;
  final String head;

  /// Tracked remote branch such as `origin/master`, or null.
  final String? upstream;

  /// True when the device checkout has modified or untracked files.
  final bool dirty;
  final bool dirtyKnown;
  final String? updaterState;
  final bool mutationEnabled;

  /// Why apply is off: `authorization` (not the registered phone),
  /// `parkedOrUpdaterBusy` (not stopped in Park with control released, updates
  /// off, or the updater busy; `offroadOrUpdaterBusy` from a kovapilot before
  /// 2026-11-27, which needs the car off), or null (on, or a gateway without
  /// apply).
  final String? mutationBlock;

  /// The last apply request and how far it got, or null.
  final KovaGitMaintenance? maintenance;

  /// The comma takes a restart from this phone now (registered phone; a
  /// kovapilot before 2026-11-27 also needs the car off and no update being
  /// written).
  final bool restartEnabled;

  /// This kovapilot has the restart API (it reports `restartEnabled`).
  final bool restartSupported;

  /// The comma takes a pull (the newest commit of the branch it is on) now,
  /// at any vehicle state (janpoo6427 2026-11-28): registered phone, updates
  /// on, no update waiting, updater idle.
  final bool pullEnabled;

  /// This kovapilot takes a pull while driving (it reports `pullEnabled`).
  final bool pullSupported;

  /// A kovapilot from 2026-11-30 (janpoo6427): a change from here runs in
  /// the comma's folder right away, at any vehicle state, and removes local
  /// edits; the comma runs it after a restart and goes back to the previous
  /// commit by itself when it does not build or come up.
  final bool inPlace;

  /// Offroad, or stopped in Park with openpilot released; null when the
  /// comma does not say. A restart after a change is offered only then.
  final bool? parked;

  /// How many files the comma has changed or added (null: not reported).
  final int? dirtyCount;

  /// Up to 20 of them.
  final List<String> dirtyFiles;

  /// An older commit picked from KovaLink (not the head of its branch): the
  /// comma does not update by itself until the head is picked again
  /// (janpoo6427 2026-11-30, decision B). Null: not pinned or not reported.
  final String? pinnedCommit;
  final String? pinnedBranch;

  bool get pinned => pinnedCommit != null;

  /// A change is with the updater right now (in place: being changed or
  /// checked after a restart; a changed folder waiting for a restart can be
  /// changed again).
  bool get applying {
    final phase = maintenance?.phase;
    if (!inPlace) return maintenance?.active ?? false;
    return phase == KovaGitMaintenancePhase.queued ||
        phase == KovaGitMaintenancePhase.verifying;
  }

  bool get detached => branch == null;

  /// The tracked branch without its `origin/` prefix (the name used by
  /// `/v1/git/branches` and plan requests), or null.
  String? get upstreamBranch {
    final value = upstream;
    if (value == null || !value.startsWith('origin/')) return null;
    final name = value.substring('origin/'.length);
    return name.isEmpty ? null : name;
  }
}

/// One entry of `GET /v1/git/branches`: a fetched `origin/<name>` ref.
class KovaGitBranch {
  const KovaGitBranch({required this.name, required this.commit});

  factory KovaGitBranch.fromJson(Object? json) {
    final map = _object(json, 'branch');
    return KovaGitBranch(
      name: _string(map, 'name'),
      commit: _sha(map, 'commit'),
    );
  }

  final String name;
  final String commit;

  @override
  bool operator ==(Object other) =>
      other is KovaGitBranch && other.name == name && other.commit == commit;

  @override
  int get hashCode => Object.hash(name, commit);

  @override
  String toString() => 'KovaGitBranch($name ${shortCommit(commit)})';
}

List<KovaGitBranch> parseKovaGitBranches(Object? json) {
  final map = _object(json, 'branches response');
  final list = map['branches'];
  if (list is! List) {
    throw const KovaGitFormatException('branches must be a list');
  }
  return [for (final item in list) KovaGitBranch.fromJson(item)];
}

/// One commit of `GET /v1/git/log` (current HEAD history).
class KovaGitLogEntry {
  const KovaGitLogEntry({
    required this.commit,
    required this.parents,
    required this.subject,
    this.authorTime,
  });

  factory KovaGitLogEntry.fromJson(Object? json) {
    final map = _object(json, 'log entry');
    final parents = map['parents'];
    if (parents is! List || !parents.every(isFullCommitSha)) {
      throw const KovaGitFormatException('parents must be commit SHAs');
    }
    final subject = map['subject'];
    if (subject is! String) {
      throw const KovaGitFormatException('subject must be a string');
    }
    final time = map['authorTime'];
    return KovaGitLogEntry(
      commit: _sha(map, 'commit'),
      parents: List.unmodifiable(parents.cast<String>()),
      subject: subject,
      authorTime: time is String ? DateTime.tryParse(time) : null,
    );
  }

  final String commit;
  final List<String> parents;
  final String subject;

  /// Author time from the device, or null when missing or unreadable.
  final DateTime? authorTime;

  bool get isMerge => parents.length > 1;
}

/// A page of history plus the cursor for the next page (null at the end).
class KovaGitLogPage {
  const KovaGitLogPage({required this.entries, this.nextCursor});

  factory KovaGitLogPage.fromJson(Object? json) {
    final map = _object(json, 'log response');
    final list = map['entries'];
    if (list is! List) {
      throw const KovaGitFormatException('entries must be a list');
    }
    final next = map['nextCursor'];
    if (next != null && (next is! int || next < 0)) {
      throw const KovaGitFormatException('nextCursor must be an offset');
    }
    return KovaGitLogPage(
      entries: [for (final item in list) KovaGitLogEntry.fromJson(item)],
      nextCursor: next as int?,
    );
  }

  final List<KovaGitLogEntry> entries;
  final int? nextCursor;
}

enum KovaGitOperation {
  /// Move to the head of another fetched origin branch.
  switchBranch('switch'),

  /// Go back to an exact commit inside a fetched origin branch's history.
  reset('reset');

  const KovaGitOperation(this.wireName);
  final String wireName;

  static KovaGitOperation? fromWire(Object? value) {
    for (final operation in values) {
      if (operation.wireName == value) return operation;
    }
    return null;
  }
}

/// Body of `POST /v1/git/plan`. A switch never carries a commit; a reset
/// always carries a full SHA.
class KovaGitPlanRequest {
  const KovaGitPlanRequest.switchTo(this.branch)
    : operation = KovaGitOperation.switchBranch,
      commit = null;

  const KovaGitPlanRequest.resetTo({
    required this.branch,
    required String this.commit,
  }) : operation = KovaGitOperation.reset;

  final KovaGitOperation operation;
  final String branch;
  final String? commit;

  Map<String, Object> toJson() => {
    'operation': operation.wireName,
    'branch': branch,
    'commit': ?commit,
  };
}

/// Answer of `POST /v1/git/plan`: what would change. Its [planDigest] is
/// what `POST /v1/git/apply` checks before anything changes.
class KovaGitPlan {
  const KovaGitPlan({
    required this.operation,
    required this.branch,
    required this.commit,
    required this.branchHead,
    required this.beforeHead,
    required this.dirty,
    required this.requiresRestart,
    required this.changedFileCount,
    required this.planDigest,
    this.beforeBranch,
    this.dirtyKnown = true,
    this.mutationEnabled = false,
    this.inPlace = false,
    this.guarded = true,
    this.pins = false,
    this.pinHonored = true,
    this.dirtyCount,
    this.dirtyFiles = const [],
  });

  factory KovaGitPlan.fromJson(Object? json) {
    final map = _object(json, 'plan');
    final operation = KovaGitOperation.fromWire(map['operation']);
    if (operation == null) {
      throw const KovaGitFormatException('operation must be switch or reset');
    }
    final count = map['changedFileCount'];
    if (count is! int || count < 0) {
      throw const KovaGitFormatException('changedFileCount must be a count');
    }
    final digest = map['planDigest'];
    if (digest is! String || !_digest.hasMatch(digest)) {
      throw const KovaGitFormatException('planDigest must be a SHA-256 hex');
    }
    final files = map['dirtyFiles'];
    final dirtyCount = map['dirtyCount'];
    return KovaGitPlan(
      operation: operation,
      branch: _string(map, 'branch'),
      commit: _sha(map, 'commit'),
      branchHead: _sha(map, 'branchHead'),
      beforeHead: _sha(map, 'beforeHead'),
      beforeBranch: _optionalString(map, 'beforeBranch'),
      dirty: _bool(map, 'dirty'),
      dirtyKnown: _bool(map, 'dirtyKnown', fallback: true),
      requiresRestart: _bool(map, 'requiresRestart'),
      mutationEnabled: _bool(map, 'mutationEnabled', fallback: false),
      changedFileCount: count,
      planDigest: digest,
      inPlace: map['inPlace'] == true,
      guarded: map['guarded'] != false,
      pins: map['pins'] == true,
      pinHonored: map['pinHonored'] != false,
      dirtyCount: dirtyCount is int && dirtyCount >= 0 ? dirtyCount : null,
      dirtyFiles: files is List
          ? List.unmodifiable(files.whereType<String>())
          : const [],
    );
  }

  final KovaGitOperation operation;
  final String branch;

  /// Target commit (the branch head for a switch).
  final String commit;
  final String branchHead;
  final String beforeHead;
  final String? beforeBranch;
  final bool dirty;
  final bool dirtyKnown;
  final bool requiresRestart;
  final bool mutationEnabled;
  final int changedFileCount;
  final String planDigest;

  /// Applied in the comma's folder right away (a kovapilot from 2026-11-30).
  final bool inPlace;

  /// The target goes back to the previous commit by itself when it does not
  /// come up. False: an older commit without that (and without changing from
  /// KovaLink in place, so getting back needs SSH).
  final bool guarded;

  /// Not the head of the branch: after it the comma stops updating by itself
  /// until the head is picked again (decision B).
  final bool pins;

  /// False: that commit does not know the pin and updates itself as before.
  final bool pinHonored;
  final int? dirtyCount;
  final List<String> dirtyFiles;

  /// Equal content is not a no-op when branch tracking or dirty files change.
  bool get isNoOp =>
      commit == beforeHead &&
      changedFileCount == 0 &&
      beforeBranch == branch &&
      dirtyKnown &&
      !dirty;

  /// A reset to an older commit than the branch head.
  bool get behindBranchHead => commit != branchHead;

  /// A pull: the newest commit of the branch the comma is on. A kovapilot
  /// that reports `pullEnabled` takes it at any vehicle state.
  bool get isPull =>
      operation == KovaGitOperation.switchBranch &&
      beforeBranch != null &&
      branch == beforeBranch;
}
