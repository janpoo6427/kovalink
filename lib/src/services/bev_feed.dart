import 'dart:async';
import 'dart:convert';
import 'native_bev_frame.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

/// Turn guidance of the comma's navigation in the numbers the native view
/// draws (Tmap turn codes, android/bev_view Guide.java); null = none.
Map<String, Object>? bevGuide(RoadScene scene) {
  final tbt = scene.tbt;
  final lanes = scene.laneGuidance;
  if (tbt == null && lanes.isEmpty) return null;
  int code(TbtManeuver maneuver) => switch (maneuver) {
    TbtManeuver.straight => 51,
    TbtManeuver.turnLeft => 12,
    TbtManeuver.turnRight => 13,
    TbtManeuver.slightLeft => 7,
    TbtManeuver.slightRight => 6,
    TbtManeuver.uTurn => 14,
    TbtManeuver.arrive => 201,
    TbtManeuver.unknown => 0,
  };
  int bit(LaneDirection direction) => switch (direction) {
    LaneDirection.uTurn => 1,
    LaneDirection.left => 2,
    LaneDirection.straight => 8,
    LaneDirection.right => 32,
  };
  return {
    if (tbt != null) ...{
      'type': code(tbt.maneuver),
      'dist': tbt.distanceMeters.round(),
      'text': ?(tbt.mainText ?? tbt.roadName),
      if (tbt.nextManeuver case final next?) 'nextType': code(next),
      if (tbt.nextDistanceMeters case final next? when next.isFinite)
        'nextDist': next.round(),
      if (tbt.remainingDistanceMeters case final left? when left.isFinite)
        'goDist': left.round(),
      'goTime': ?tbt.remainingSeconds,
    },
    if (lanes.isNotEmpty) ...{
      'lanes': Int32List.fromList([
        for (final lane in lanes)
          lane.directions.fold(0, (bits, d) => bits | bit(d)),
      ]),
      'lanesRec': Int32List.fromList([
        for (final lane in lanes) lane.recommended ? 1 : 0,
      ]),
    },
  };
}

enum BevPhase { unavailable, unbound, waiting, live, stale, incompatible }

/// PR4 native renderer fed by the current verified gateway. No Flutter fallback, phone vision or camera start.
class BevFeed extends ChangeNotifier {
  // Public injectable channels keep bridge tests independent of platform plugins.
  BevFeed({
    MethodChannel calls = const MethodChannel('kovalink/bev'),
    EventChannel status = const EventChannel('kovalink/bev/status'),
  }) : _calls = calls, // ignore: prefer_initializing_formals
       _status = status; // ignore: prefer_initializing_formals
  final MethodChannel _calls;
  final EventChannel _status;
  bool available = false;
  bool _disposed = false, _active = false, _seenLive = false;
  String? peer;
  Object? _identity;
  RoadScene? _lastScene;
  bool _gatewayLive = false;
  int _frameRevision = 0;
  BevPhase phase = BevPhase.unavailable;
  bool parked = false;
  StreamSubscription<Object?>? _events;
  Timer? _watchdog;
  int _generation = 0;

  Future<void> _pending = Future<void>.value();
  String get message => switch (phase) {
    BevPhase.unavailable => '네이티브 BEV 사용 불가 · Android 8(API 26) 이상 필요',
    BevPhase.unbound => '네이티브 BEV · 확인된 콤마 연결 대기',
    BevPhase.waiting => '네이티브 BEV · 현재 콤마 주행 데이터 대기',
    BevPhase.live => '네이티브 BEV · 콤마 $peer',
    BevPhase.stale => '네이티브 BEV · 데이터 끊김',
    BevPhase.incompatible => '네이티브 BEV · 수신 오류 또는 호환되지 않는 데이터',
  };
  Future<void> load() async {
    try {
      available = await _calls.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      available = false;
    } on PlatformException {
      available = false;
    }
    if (_disposed) return;
    _active = false;
    peer = null;
    _identity = null;
    phase = available ? BevPhase.unbound : BevPhase.unavailable;
    notifyListeners();
  }

  /// Uses the health-checked, pinned selected link; a raw gateway flag alone
  /// never selects a source. Scene and guidance must share that session.
  void sync({
    required GatewayController gateway,
    CommaLink? link,
    required bool active,
  }) {
    final endpoint = link?.cameraEndpoint;
    final host = endpoint == null ? null : Uri.tryParse(endpoint)?.host;
    final next = active ? host : null;
    final identity = next == null ? null : link?.session;
    if (_active != active || peer != next || !identical(identity, _identity)) {
      _active = active;
      peer = next;
      _identity = identity;
      _seenLive = false;
      _lastScene = null;
      _gatewayLive = false;
      parked = false;

      _watchdog?.cancel();
      phase = !available
          ? BevPhase.unavailable
          : next == null
          ? BevPhase.unbound
          : BevPhase.waiting;
      final generation = ++_generation;
      _pending = _pending.then((_) async {
        await _events?.cancel();
        _events = null;
        if (!available) return;
        await _call('setGuide', null);
        await _call('setGatewayPeer', null);
        if (_disposed || generation != _generation || next == null) return;
        await _call('setGatewayPeer', next);
        _lastScene = null;
        if (_disposed || generation != _generation) return;
        _events = _status.receiveBroadcastStream().listen(
          (event) {
            if (!_disposed && generation == _generation) _take(event);
          },
          onError: (Object _) {
            if (!_disposed && generation == _generation) _take(null);
          },
        );
      });
      // sync is also called by parent builds; notification isn't needed here.
    }
    final sameSession =
        next != null &&
        gateway.connectedEndpoint != null &&
        identical(link?.sessionFor(gateway.connectedEndpoint!), identity) &&
        identical(gateway.connectedSession, identity);
    final fresh =
        available &&
        sameSession &&
        gateway.hasLiveCommaScene &&
        gateway.lastTelemetryAt != null &&
        !DateTime.now().difference(gateway.lastTelemetryAt!).isNegative &&
        DateTime.now().difference(gateway.lastTelemetryAt!) <
            GatewayController.telemetryTimeout;
    final guide = fresh ? bevGuide(gateway.scene) : null;
    if (fresh && !identical(_lastScene, gateway.scene)) {
      _lastScene = gateway.scene;
      _gatewayLive = true;
      final generation = _generation;
      final revision = ++_frameRevision;
      final payload = jsonEncode(nativeBevFrame(gateway.scene));
      _pending = _pending.then((_) async {
        if (_disposed ||
            generation != _generation ||
            revision != _frameRevision) {
          return;
        }
        await _call('setFrame', payload);
        if (!_disposed &&
            generation == _generation &&
            revision == _frameRevision) {
          await _call('setGuide', guide);
        }
      });
    } else if (!fresh && _gatewayLive) {
      ++_frameRevision;
      _gatewayLive = false;
      _lastScene = null;
      phase = _seenLive ? BevPhase.stale : BevPhase.waiting;
      unawaited(_call('setFrame', null));
      unawaited(_call('setGuide', null));
    }
  }

  Future<void> _call(String method, Object? args) async {
    try {
      await _calls.invokeMethod<void>(method, args);
    } on MissingPluginException {
      /* unsupported host */
    } on PlatformException {
      if (!_disposed) {
        phase = BevPhase.incompatible;
        notifyListeners();
      }
    }
  }

  void _take(Object? event) {
    _watchdog?.cancel();
    final m = event is Map ? event : const {};
    final live = _gatewayLive && m['live'] == true && m['peer'] == peer;
    final error = m['error'];
    if (live) _seenLive = true;
    parked = live && m['park'] == true;
    phase = error is String && error.isNotEmpty || event == null
        ? BevPhase.incompatible
        : live
        ? BevPhase.live
        : _seenLive
        ? BevPhase.stale
        : BevPhase.waiting;
    if (!live) {
      unawaited(_call('setGuide', null));
    }
    _watchdog = Timer(const Duration(milliseconds: 1500), () {
      if (_disposed) return;
      phase = _seenLive ? BevPhase.stale : BevPhase.waiting;
      parked = false;

      unawaited(_call('setGuide', null));
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _watchdog?.cancel();
    unawaited(
      _pending.then((_) async {
        await _events?.cancel();
        await _call('setGuide', null);
        await _call('setGatewayPeer', null);
      }),
    );
    super.dispose();
  }
}
