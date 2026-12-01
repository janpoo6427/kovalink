import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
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

/// Separate app-private file: sanitized names/IDs, runtime states, time and pin.
class FileVehicleSupportStore implements VehicleSupportStore {
  FileVehicleSupportStore(this.storageRoot);
  final Future<Directory> Function() storageRoot;
  static const maxCacheBytes = 1024 * 1024;
  Future<File> _file() async =>
      File('${(await storageRoot()).path}/vehicle_support.json');
  @override
  Future<Object?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;
    if (await file.length() > maxCacheBytes) {
      throw const FormatException('Oversized vehicle cache');
    }
    // Bound the actual read too, even if the file changes after stat.
    final bytes = <int>[];
    await for (final chunk in file.openRead()) {
      if (bytes.length + chunk.length > maxCacheBytes) {
        throw const FormatException('Oversized vehicle cache');
      }
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }

  @override
  Future<void> write(Map<String, Object?> value) async {
    final bytes = utf8.encode(jsonEncode(value));
    if (bytes.length > maxCacheBytes) {
      throw const FormatException('Oversized vehicle cache');
    }
    final file = await _file();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(file.path);
  }
}

/// One decisive observation per connection. Legacy settings need complete
/// evidence; valid API observations replace previous data even when unknown.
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
    final snapshot = VehicleSupportSnapshot(
      featureIds: support.featureIds,
      checkedAt: checkedAt ?? _clock(),
      identity: identity,
    );
    _save(snapshot, epoch);
  }

  void _save(VehicleSupportSnapshot snapshot, Object epoch) {
    _observedEpoch = epoch;
    _revision++;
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

  /// Every valid API response is authoritative, including unknown fields.
  /// In particular it replaces (rather than merges) previous runtime names.
  void observeVehicleInfo({
    required String identity,
    required Object epoch,
    required VehicleInfoSnapshot info,
    DateTime? checkedAt,
  }) {
    if (_disposed || identity != _identity || _observedEpoch == epoch) return;
    _save(
      VehicleSupportSnapshot(
        featureIds: const [],
        checkedAt: checkedAt ?? _clock(),
        identity: identity,
        fullyKnown: info.fullyKnown,
        vehicleInfo: info,
      ),
      epoch,
    );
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
  bool _demo = false;
  int _lifecycleRevision = 0;
  bool _hadTelemetry = false;
  int? _settingsEpoch;
  int _epoch = 0;
  int _minimumRead = 0;
  int? _apiEpoch;
  int? _legacyEpoch;
  int _identityRevision = 0;
  String? _selectedIdentity;

  void _selectIdentity(String? identity) {
    if (identity != null && identity != _selectedIdentity) {
      _selectedIdentity = identity;
      _identityRevision++;
    }
    cache.selectIdentity(identity);
  }

  void _onIdentity() {
    if (_disposed) return;
    final session = link.session;
    // A newly selected registration wins over an old session/read that is
    // still finishing. Never identify a comma by IP or a vehicle by its pin.
    _selectIdentity(
      settings.value.registeredComma?.pin.hex ??
          (session?.credentials?.pin ?? session?.localNetworkPin)?.hex ??
          params.connectionIdentity,
    );
    _onParams();
  }

  void _onGateway() {
    if (_disposed) return;
    final demo = gateway.mode == GatewayMode.demo;
    // Demo entry permanently invalidates pending work, including a round-trip
    // back to disconnected before its response arrives. Keep _apiEpoch intact:
    // leaving demo is not a new HTTP connection or an excuse to poll again.
    if (demo && !_demo) _lifecycleRevision++;
    _demo = demo;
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
    _selectIdentity(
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
    if (identity != _selectedIdentity) return;
    if (_legacyEpoch == _epoch) {
      cache.observe(
        identity: identity,
        epoch: _epoch,
        document: document,
        checkedAt: params.lastReadAt,
      );
      return;
    }
    if (_apiEpoch == _epoch) return;
    _apiEpoch = _epoch;
    unawaited(
      _fetchInfo(
        identity,
        _epoch,
        params.connectionEpoch,
        _identityRevision,
        _lifecycleRevision,
      ),
    );
  }

  Future<void> _fetchInfo(
    String identity,
    int epoch,
    int settingsEpoch,
    int identityRevision,
    int lifecycleRevision,
  ) async {
    bool current() =>
        !_disposed &&
        epoch == _epoch &&
        settingsEpoch == params.connectionEpoch &&
        identityRevision == _identityRevision &&
        lifecycleRevision == _lifecycleRevision &&
        identity == _selectedIdentity &&
        identity == params.connectionIdentity &&
        gateway.mode != GatewayMode.demo &&
        params.status == KovaLinkStatus.connected;
    try {
      final info = await params.fetchVehicleInfo();
      if (!current()) return;
      if (info != null) {
        cache.observeVehicleInfo(identity: identity, epoch: epoch, info: info);
      } else {
        _legacyEpoch = epoch;
        _onParams();
      }
    } on KovaParamsException {
      // Preserve the last timestamped observation, without retrying on polls.
      // A new connection is the next opportunity; errors are not legacy proof.
    }
  }

  void dispose() {
    _disposed = true;
    params.removeListener(_onParams);
    gateway.status.removeListener(_onGateway);
    settings.removeListener(_onIdentity);
    link.removeListener(_onIdentity);
  }
}
