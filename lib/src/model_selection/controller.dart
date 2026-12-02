import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'client.dart';
import 'models.dart';

String newModelRequestId() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final s = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

class ModelsController extends ChangeNotifier {
  ModelsController(
    this.client, {
    this.poll = true,
    String Function()? requestId,
  }) : requestId = requestId ?? newModelRequestId;
  final ModelsClient client;
  final bool poll;
  final String Function() requestId;
  ModelSnapshot? snapshot;
  String? error;
  bool fresh = false, busy = false, _disposed = false, _suspended = false;
  int _epoch = 0;
  Timer? _timer;
  ({String action, Map<String, dynamic> body})? pending;
  bool get canAct => fresh && !busy && pending == null;
  void changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    // Resume intent must survive a write still in flight. Its completion reads
    // fresh state and restarts polling rather than leaving us suspended.
    _suspended = false;
    if (busy) return;
    _timer?.cancel();
    final epoch = ++_epoch;
    try {
      final value = await client.status();
      if (_disposed || epoch != _epoch) return;
      snapshot = value;
      fresh = true;
      error = null;
    } on Object catch (e) {
      if (_disposed || epoch != _epoch) return;
      fresh = false;
      error = e is ModelApiException ? e.toString() : reasonText('format');
    }
    changed();
    if (poll && !_disposed && epoch == _epoch) {
      _timer = Timer(
        Duration(seconds: snapshot?.active == true ? 3 : 30),
        refresh,
      );
    }
  }

  Future<void> request(
    ModelChoice choice, {
    required bool schedule,
    bool allowMetered = false,
    bool confirmFailedTrial = false,
  }) async {
    if (!canAct) return;
    final current = snapshot!.models
        .where((m) => m.id == choice.id && m.sha256 == choice.sha256)
        .firstOrNull;
    if (current == null) return;
    if (current.needsTrialConfirmation && !confirmFailedTrial) return;
    if (allowMetered ? !current.meteredConsentAllowed : !current.allowed) {
      return;
    }
    await _begin('request', {
      'modelId': current.id,
      'sha256': current.sha256,
      'schedule': schedule,
      'allowMetered': allowMetered,
    });
  }

  Future<void> action(String action) async {
    if (!canAct ||
        !['cancel', 'retry', 'unschedule'].contains(action) ||
        !snapshot!.permits(action)) {
      return;
    }
    if (action == 'unschedule' && snapshot!.next?['kind'] == 'revert') return;
    if ((action == 'retry' || action == 'cancel') &&
        snapshot!.job?['jobId'] is! String) {
      return;
    }
    await _begin(action, {
      if (action != 'unschedule') 'jobId': snapshot!.job!['jobId'],
    });
  }

  Future<void> _begin(String action, Map<String, dynamic> body) async {
    pending = (
      action: action,
      body: Map.unmodifiable({
        ...body,
        'requestId': requestId(),
        'expectedRevision': snapshot!.revision,
      }),
    );
    await resend();
  }

  /// Only a user click retries an ambiguous write, with the EXACT old ID/body.
  Future<void> resend() async {
    if (_disposed || _suspended || busy || pending == null) return;
    _timer?.cancel();
    ++_epoch;
    busy = true;
    error = null;
    changed();
    final operation = pending!;
    try {
      await client.call('/${operation.action}', operation.body);
      if (_disposed) return;
      pending = null;
    } on Object catch (e) {
      if (_disposed) return;
      if (e is! ModelApiException || !e.uncertain) pending = null;
      error = e is ModelApiException ? e.toString() : reasonText('format');
    }
    if (_disposed) return;
    final writeError = error;
    busy = false;
    fresh = false;
    if (!_suspended) {
      await refresh(); // never automatically reissues an action on 409
    }
    if (!_disposed && writeError != null) error = writeError;
    changed();
  }

  void suspend() {
    _suspended = true;
    _timer?.cancel();
    ++_epoch;
    fresh = false;
    changed();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_epoch;
    _timer?.cancel();
    super.dispose();
  }
}
