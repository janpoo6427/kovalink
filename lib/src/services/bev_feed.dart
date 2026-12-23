import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:kovalink/src/models/road_scene.dart';

/// What the native bird's-eye view reports, twice a second.
@immutable
class BevStatus {
  const BevStatus({
    this.live = false,
    this.parked = false,
    this.peer = '',
    this.vision = '',
    this.canSet,
  });

  factory BevStatus.fromMap(Map<Object?, Object?> map) => BevStatus(
    live: map['live'] == true,
    parked: map['park'] == true,
    peer: map['peer'] is String ? map['peer']! as String : '',
    vision: map['vision'] is String ? map['vision']! as String : '',
    canSet: map['canSet'] is bool ? map['canSet']! as bool : null,
  );

  /// A comma frame arrived in the last 1.5 s.
  final bool live;

  /// The car is in P.
  final bool parked;

  /// The comma's address, '' before the first frame.
  final String peer;

  /// Camera recognition on this phone, '' when it does not run.
  final String vision;

  /// The car's CAN signals were analysed once; null = this comma cannot say
  /// (older kovapilot).
  final bool? canSet;

  @override
  bool operator ==(Object other) =>
      other is BevStatus &&
      other.live == live &&
      other.parked == parked &&
      other.peer == peer &&
      other.vision == vision &&
      other.canSet == canSet;

  @override
  int get hashCode => Object.hash(live, parked, peer, vision, canSet);
}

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

/// The native bird's-eye view (android/bev_view). Where it cannot run (iOS,
/// Android before 8) [available] stays false and the app keeps its own road
/// view.
///
/// It draws what the comma worked out (lanes, path, radar) and the car's own
/// CAN signals. A build whose module can also recognise the comma's camera
/// video on this phone says so ([canRecognize]).
/// Display only: nothing here is sent to the car.
class BevFeed extends ChangeNotifier {
  BevFeed({
    this._calls = const MethodChannel('kovalink/bev'),
    this._status = const EventChannel('kovalink/bev/status'),
  });

  final MethodChannel _calls;
  final EventChannel _status;

  /// Keeps the view through a short gap; it says itself that data stopped.
  static const hold = Duration(seconds: 5);

  bool _available = false;
  bool _canRecognize = false;
  bool _enabled = false;
  bool _recognize = true;
  bool _showing = false;
  bool _disposed = false;
  BevStatus _value = const BevStatus();
  StreamSubscription<Object?>? _events;
  Timer? _gap;
  Map<String, Object>? _guide;

  bool get available => _available;

  /// This build can recognise the camera video on the phone.
  bool get canRecognize => _canRecognize;
  BevStatus get value => _value;

  /// The drive screen should draw the bird's-eye view.
  bool get showing => _showing;

  Future<void> load() async {
    _available = await _ask('isAvailable');
    _canRecognize = _available && await _ask('canRecognize');
    if (_disposed) return;
    _apply();
    if (_available) notifyListeners();
  }

  Future<bool> _ask(String method) async {
    try {
      return await _calls.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Guidance to draw ([bevGuide]), null to clear it.
  void setGuide(Map<String, Object>? guide) {
    if (!_available || _same(guide, _guide)) return;
    _guide = guide;
    unawaited(
      _calls.invokeMethod<void>('setGuide', guide).catchError((Object _) {}),
    );
  }

  static bool _same(Map<String, Object>? a, Map<String, Object>? b) =>
      identical(a, b) ||
      a != null &&
          b != null &&
          a.length == b.length &&
          a.entries.every(
            (e) => switch ((e.value, b[e.key])) {
              (final List<int> x, final List<int> y) => listEquals(x, y),
              (final x, final y) => x == y,
            },
          );

  /// Follows the settings: [enabled] shows the view, [recognize] runs the
  /// camera recognition on this phone.
  void configure({required bool enabled, required bool recognize}) {
    if (_enabled == enabled && _recognize == recognize) return;
    _enabled = enabled;
    _recognize = recognize;
    _apply();
  }

  void _apply() {
    if (!_available) return;
    unawaited(
      _calls
          .invokeMethod<void>('setRecognize', _recognize)
          .catchError((Object _) {}),
    );
    if (_enabled) {
      _events ??= _status.receiveBroadcastStream().listen(
        (event) => _take(event is Map ? BevStatus.fromMap(event) : null),
        onError: (Object _) => _take(null),
      );
    } else if (_events case final events?) {
      _events = null;
      unawaited(events.cancel());
      _gap?.cancel();
      _gap = null;
      _set(const BevStatus(), false);
    }
  }

  void _take(BevStatus? next) {
    if (_disposed || !_enabled) return;
    final value = next ?? const BevStatus();
    if (value.live) {
      _gap?.cancel();
      _gap = null;
      _set(value, true);
      return;
    }
    if (_showing) {
      _gap ??= Timer(hold, () {
        _gap = null;
        _set(_value, false);
      });
    }
    _set(value, _showing);
  }

  void _set(BevStatus value, bool showing) {
    if (_disposed || (value == _value && showing == _showing)) return;
    _value = value;
    _showing = showing;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _gap?.cancel();
    unawaited(_events?.cancel() ?? Future<void>.value());
    super.dispose();
  }
}
