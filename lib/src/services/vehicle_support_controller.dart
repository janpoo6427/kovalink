import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';

abstract class VehicleSupportStore {
  Future<Object?> read();
  Future<void> write(Map<String, Object?> value);
}

class MemoryVehicleSupportStore implements VehicleSupportStore {
  MemoryVehicleSupportStore([this.data]);
  Object? data;
  int writes = 0;
  @override
  Future<Object?> read() async => data;
  @override
  Future<void> write(Map<String, Object?> value) async {
    writes++;
    data = jsonDecode(jsonEncode(value));
  }
}

/// Separate app-private file: sanitized support IDs, time and pin only.
class FileVehicleSupportStore implements VehicleSupportStore {
  FileVehicleSupportStore(this.storageRoot);
  final Future<Directory> Function() storageRoot;
  Future<File> _file() async =>
      File('${(await storageRoot()).path}/vehicle_support.json');
  @override
  Future<Object?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;
    return jsonDecode(await file.readAsString());
  }

  @override
  Future<void> write(Map<String, Object?> value) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(value), flush: true);
    await temporary.rename(file.path);
  }
}

/// One decisive observation per connection. Unknown reads never replace
/// the previous snapshot or consume the opportunity to confirm this epoch.
class VehicleSupportController extends ValueNotifier<VehicleSupportSnapshot?> {
  VehicleSupportController({required this.store, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      super(null);
  final VehicleSupportStore store;
  final DateTime Function() _clock;
  String? storageError;

  void _storageResult(String? error) {
    if (_disposed || storageError == error) return;
    storageError = error;
    notifyListeners();
  }

  String? _identity;
  bool _disposed = false;
  int _revision = 0;
  Object? _observedEpoch;
  Future<void>? _loading;
  Future<void> _writes = Future.value();

  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    final revision = _revision;
    try {
      final raw = await store.read();
      final saved = VehicleSupportSnapshot.fromJson(raw);
      if (_disposed || revision != _revision) return;
      if (raw != null && saved == null) {
        _storageResult('저장된 지원 정보를 읽지 못했어요.');
      }
      if (saved != null && (_identity == null || _identity == saved.identity)) {
        value = saved;
      }
    } on Object {
      _storageResult('저장된 지원 정보를 읽지 못했어요.');
    }
  }

  /// Null retains last offline information. Selecting another pin hides the
  /// previous comma immediately, even while the new document is loading.
  void selectIdentity(String? identity) {
    if (_disposed ||
        identity == null ||
        _identity == identity ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(identity)) {
      return;
    }
    _identity = identity;
    _observedEpoch = null;
    if (value != null && value!.identity != identity) value = null;
  }

  void observe({
    required String identity,
    required Object epoch,
    required KovaParamsDocument document,
    DateTime? checkedAt,
    bool demo = false,
  }) {
    if (_disposed || demo || identity != _identity || _observedEpoch == epoch) {
      return;
    }
    final support = extractVehicleSupport(document);
    if (!support.fullyKnown) return;
    _observedEpoch = epoch;
    _revision++;
    final snapshot = VehicleSupportSnapshot(
      featureIds: support.featureIds,
      checkedAt: checkedAt ?? _clock(),
      identity: identity,
    );
    value = snapshot;
    // Serialize writes so an older write cannot replace a newer one.
    _writes = _writes.then((_) async {
      try {
        await store.write(snapshot.toJson());
        _storageResult(null);
      } on Object {
        _storageResult('지원 정보를 저장하지 못했어요.');
      }
    });
  }

  Future<void> get persisted => _writes;

  void observeSettings(KovaParamsController params, {bool demo = false}) {
    final document = params.document;
    final identity = params.connectionIdentity;
    if (params.status != KovaLinkStatus.connected ||
        document == null ||
        identity == null ||
        params.lastReadAt == null) {
      return;
    }
    observe(
      identity: identity,
      epoch: params.connectionEpoch,
      document: document,
      checkedAt: params.lastReadAt,
      demo: demo,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Joins settings reads with actual telemetry connection edges. A settings
/// poll does not start an epoch. A telemetry reconnect on the same HTTP
/// session does, and must wait for a NEW read begun after that edge.
class VehicleSupportBinding {
  VehicleSupportBinding({
    required this.cache,
    required this.params,
    required this.gateway,
    required this.settings,
    required this.link,
  }) {
    params.addListener(_onParams);
    gateway.status.addListener(_onGateway);
    settings.addListener(_onIdentity);
    link.addListener(_onIdentity);
    _onIdentity();
    _onGateway();
    _onParams();
  }

  final VehicleSupportController cache;
  final KovaParamsController params;
  final GatewayController gateway;
  final SettingsController settings;
  final CommaLink link;
  bool _disposed = false;
  bool _live = false;
  bool _hadTelemetry = false;
  int? _settingsEpoch;
  int _epoch = 0;
  int _minimumRead = 0;

  void _onIdentity() {
    if (_disposed) return;
    final session = link.session;
    // A newly selected registration wins over an old session/read that is
    // still finishing. Never identify a comma by IP or a vehicle by its pin.
    cache.selectIdentity(
      settings.value.registeredComma?.pin.hex ??
          (session?.credentials?.pin ?? session?.localNetworkPin)?.hex ??
          params.connectionIdentity,
    );
    _onParams();
  }

  void _onGateway() {
    if (_disposed) return;
    final live = gateway.mode == GatewayMode.live;
    // Initial HTTP + telemetry attachment is one connection, regardless of
    // which result arrives first. Only subsequent live edges require a new
    // observation when the HTTP session itself has not changed.
    if (live && !_live && _hadTelemetry) {
      _epoch++;
      _minimumRead = params.readRequestSequence + 1;
      if (params.status == KovaLinkStatus.connected ||
          params.status == KovaLinkStatus.stale) {
        unawaited(params.refresh());
      }
    }
    if (live) _hadTelemetry = true;
    _live = live;
    _onParams();
  }

  void _onParams() {
    if (_disposed) return;
    if (_settingsEpoch != params.connectionEpoch) {
      _settingsEpoch = params.connectionEpoch;
      _epoch++;
      _hadTelemetry = gateway.mode == GatewayMode.live;
      // connect clears the document before notifying. Its subsequent read
      // is authoritative even when telemetry is not opened manually.
      _minimumRead =
          params.readRequestSequence + (params.document == null ? 1 : 0);
    }
    final session = link.session;
    cache.selectIdentity(
      settings.value.registeredComma?.pin.hex ??
          (session?.credentials?.pin ?? session?.localNetworkPin)?.hex ??
          params.connectionIdentity,
    );
    final identity = params.connectionIdentity;
    final document = params.document;
    if (gateway.mode == GatewayMode.demo ||
        identity == null ||
        document == null ||
        params.status != KovaLinkStatus.connected ||
        params.documentReadSequence < _minimumRead) {
      return;
    }
    cache.observe(
      identity: identity,
      epoch: _epoch,
      document: document,
      checkedAt: params.lastReadAt,
    );
  }

  void dispose() {
    _disposed = true;
    params.removeListener(_onParams);
    gateway.status.removeListener(_onGateway);
    settings.removeListener(_onIdentity);
    link.removeListener(_onIdentity);
  }
}
