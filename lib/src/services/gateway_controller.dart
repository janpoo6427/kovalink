import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:kovalink/src/models/road_geometry_smoother.dart';
import 'package:kovalink/src/models/object_orientation.dart';
import 'package:kovalink/src/models/object_continuity.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/road_travel.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/local_endpoint_policy.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/web_rtc_road_stream.dart';

enum GatewayMode { demo, connecting, live, disconnected, error }

/// Opens a telemetry WebSocket (tests replace the network).
typedef WebSocketConnector = Future<WebSocket> Function(String url);

class GatewayController extends ChangeNotifier {
  GatewayController({
    WebSocketConnector? webSocketConnector,
    WebRtcRoadStream? roadStream,
  }) : roadStream = roadStream ?? WebRtcRoadStream(),
       _connectSocket = webSocketConnector ?? ((url) => WebSocket.connect(url));

  final WebSocketConnector _connectSocket;
  bool _backgroundAttempt = false;

  final WebRtcRoadStream roadStream;

  /// Local development fallback only; production uses the checked CommaLink.
  String? get cameraEndpoint => cameraEndpointFor();

  String? cameraEndpointFor({CommaLink? link}) {
    if (link != null) return link.cameraEndpoint;
    if (mode != GatewayMode.live || connectedEndpoint == null) return null;
    final uri = Uri.tryParse(connectedEndpoint!);
    if (uri == null ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty ||
        !LocalEndpointPolicy.isLoopbackHost(uri.host) ||
        (uri.scheme != 'ws' && uri.scheme != 'wss')) {
      return null;
    }
    return uri
        .replace(
          scheme: uri.scheme == 'wss' ? 'https' : 'http',
          path: '/v1/stream',
        )
        .toString();
  }

  GatewayMode mode = GatewayMode.disconnected;
  RoadScene scene = DemoDriveScenario().sceneAt(Duration.zero);
  String? errorMessage;
  DateTime? lastTelemetryAt;
  String? connectedEndpoint;
  bool gatewayAuthenticated = false;
  GatewaySession? _connectedSession;

  /// Exact session that opened the telemetry socket (not just its address).
  GatewaySession? get connectedSession => _connectedSession;

  /// Demo route currently (or last) played.
  DemoRoute demoRoute = DemoRoute.city;

  static const demoFrameInterval = Duration(milliseconds: 50);

  /// Local receive watchdog; independent of vehicle timestamps and packets.
  static const telemetryTimeout = Duration(seconds: 1);
  Timer? _telemetryTimer;
  Timer? _displayHoldTimer;
  bool telemetryStale = false;
  Timer? _demoTimer;
  DemoDriveScenario? _scenario;

  /// Smooths live model geometry for display (the demo is already smooth).
  final _smoother = RoadGeometrySmoother();
  final _roadTravel = RoadTravel();
  final _objectOrientation = ObjectOrientationTracker();
  final _objectContinuity = ObjectContinuity();
  Duration _demoElapsed = Duration.zero;
  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSubscription;

  /// Only the verified comma session can supply the live bird's-eye display.
  /// Demo, unauthenticated development sockets and expired data are not inputs.
  bool get hasLiveCommaScene =>
      mode == GatewayMode.live &&
      gatewayAuthenticated &&
      !telemetryStale &&
      lastTelemetryAt != null &&
      scene.telemetryFresh;

  bool get canEditSettings => mode == GatewayMode.live && gatewayAuthenticated;

  /// Notifies when the connection changes (mode, error, address, sign-in,
  /// demo route) but not on every telemetry frame. Pages that show the
  /// connection and not the road listen to this instead of the controller.
  Listenable get status => _status;
  final _status = _StatusNotifier();
  Object? _lastStatus;

  @override
  void notifyListeners() {
    super.notifyListeners();
    final now = (
      mode,
      errorMessage,
      connectedEndpoint,
      gatewayAuthenticated,
      telemetryStale,
      demoRoute,
    );
    if (now == _lastStatus) return;
    _lastStatus = now;
    _status.changed();
  }

  /// Elapsed demo time. Advances by exactly one frame interval per tick so
  /// the demo is deterministic (independent of wall-clock jitter).
  Duration get demoElapsed => _demoElapsed;

  /// The scenario being played, or null when the demo is off.
  DemoDriveScenario? get scenario => _scenario;

  /// Plays the built-in demo drive. No network is used.
  void startDemo({DemoRoute? route, int seed = DemoDriveScenario.defaultSeed}) {
    _closeTransport();
    errorMessage = null;
    connectedEndpoint = null;
    gatewayAuthenticated = false;
    mode = GatewayMode.demo;
    demoRoute = route ?? demoRoute;
    final scenario = DemoDriveScenario(route: demoRoute, seed: seed);
    _scenario = scenario;
    _demoElapsed = Duration.zero;
    scene = _objectOrientation.apply(scenario.sceneAt(_demoElapsed));
    _demoTimer = Timer.periodic(demoFrameInterval, (_) {
      _demoElapsed += demoFrameInterval;
      scene = _objectOrientation.apply(scenario.sceneAt(_demoElapsed));
      notifyListeners();
    });
    notifyListeners();
  }

  /// Stops the demo and shows an idle road (no vehicles, standby state).
  void stopDemo() {
    if (mode != GatewayMode.demo) return;
    _closeTransport();
    mode = GatewayMode.disconnected;
    scene = RoadScene.idle;
    notifyListeners();
  }

  /// Opens telemetry at [endpoint]. A comma on Wi-Fi goes through
  /// [session] (pinned client, token); a loopback development gateway is
  /// opened directly.
  Future<String?> connect(String endpoint, {GatewaySession? session}) async {
    final validationError = LocalEndpointPolicy.validate(endpoint);
    if (validationError != null) {
      errorMessage = validationError;
      mode = GatewayMode.error;
      notifyListeners();
      return validationError;
    }

    _closeTransport();
    mode = GatewayMode.connecting;
    errorMessage = null;
    notifyListeners();
    try {
      final socket = await _open(
        endpoint.trim(),
        session,
      ).timeout(const Duration(seconds: 5));
      _attach(
        socket,
        endpoint.trim(),
        authenticated: _authenticated(session),
        session: session,
      );
      return null;
    } on Object {
      _handleDisconnect('차에 연결할 수 없어요. 주소와 네트워크를 확인해 주세요.');
      return errorMessage;
    }
  }

  /// Auto-connect: tries [endpoint] without touching the current state (the
  /// demo keeps playing, no error is shown) and switches to live only when
  /// the socket opens. Returns true when live.
  ///
  /// With a [session] (the registered comma on Wi-Fi) a live socket to
  /// another address is replaced once the new one is open: the comma got a
  /// new IP, and its old socket can stay half-open for a long time after
  /// the old address is gone.
  Future<bool> connectInBackground(
    String endpoint, {
    GatewaySession? session,
  }) async {
    final moved =
        mode == GatewayMode.live &&
        session != null &&
        connectedEndpoint != endpoint.trim();
    if (mode == GatewayMode.live && !moved) return true;
    if (mode == GatewayMode.connecting || _backgroundAttempt) return false;
    if (LocalEndpointPolicy.validate(endpoint) != null) return false;
    _backgroundAttempt = true;
    try {
      final socket = await _open(
        endpoint.trim(),
        session,
      ).timeout(const Duration(seconds: 5));
      if (mode == GatewayMode.connecting ||
          (mode == GatewayMode.live && !moved)) {
        // A manual connection started meanwhile; keep that one.
        unawaited(socket.close());
        return mode == GatewayMode.live;
      }
      _closeTransport(stopCamera: false);
      errorMessage = null;
      _attach(
        socket,
        endpoint.trim(),
        authenticated: _authenticated(session),
        session: session,
      );
      return true;
    } on Object {
      return false;
    } finally {
      _backgroundAttempt = false;
    }
  }

  /// kova_gwlight_1222 (janpoo 12/22 19:06 '2. B'): the telemetry socket asks
  /// the comma for a frame every 0.1 s (`?hz=10`); an older gateway ignores
  /// the parameter and keeps 20 a second. The endpoint the app shows and
  /// remembers stays [url] as it is.
  static String telemetryWireUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.path != telemetryPath || uri.hasQuery) return url;
    return uri.replace(queryParameters: const {'hz': '10'}).toString();
  }

  /// The gateway's telemetry path (KovapilotEndpoints.telemetryPath).
  static const telemetryPath = '/v1/telemetry';

  /// A Wi-Fi URL only opens through a session that checks its certificate.
  Future<WebSocket> _open(String url, GatewaySession? session) {
    final uri = Uri.parse(url);
    final wire = telemetryWireUrl(url);
    if (session != null && !session.isClosed && session.covers(uri)) {
      return session.openWebSocket(wire);
    }
    if (uri.scheme == 'wss' && !LocalEndpointPolicy.isLoopbackHost(uri.host)) {
      return Future.error(const SocketException('no session for this comma'));
    }
    return _connectSocket(wire);
  }

  static bool _authenticated(GatewaySession? session) =>
      session?.wifiAuthentication != null;

  void _attach(
    WebSocket socket,
    String endpoint, {
    bool authenticated = false,
    GatewaySession? session,
  }) {
    _socket = socket;
    _connectedSession = session;
    _smoother.reset();
    connectedEndpoint = endpoint;
    gatewayAuthenticated = authenticated;
    lastTelemetryAt = null;
    scene = RoadScene.unavailable;
    telemetryStale = true;
    mode = GatewayMode.live;
    _socketSubscription = socket.listen(
      _handleMessage,
      onDone: () => _handleDisconnect('차와 연결이 끊겼어요.'),
      onError: (Object error) => _handleDisconnect('차와 연결이 끊겼어요. 다시 연결해 주세요.'),
      cancelOnError: true,
    );
    notifyListeners();
  }

  void disconnect() {
    _closeTransport();
    mode = GatewayMode.disconnected;
    errorMessage = null;
    connectedEndpoint = null;
    gatewayAuthenticated = false;
    notifyListeners();
  }

  void _handleMessage(dynamic value) {
    try {
      final text = switch (value) {
        String data => data,
        List<int> data => utf8.decode(data),
        _ => throw const FormatException('지원하지 않는 WebSocket frame'),
      };
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('telemetry frame은 JSON object여야 합니다.');
      }
      // Validate before mutating travel/filter state.
      final speed = (decoded['speedMps'] as num).toDouble();
      final nanos = (decoded['monotonicTimeNanos'] as num).toDouble();
      if (!speed.isFinite || !nanos.isFinite || nanos < 0) {
        throw const FormatException('Invalid telemetry base values');
      }
      final roadDistance = _roadTravel.update(
        (decoded['monotonicTimeNanos'] as num).toInt(),
        (decoded['speedMps'] as num).toDouble(),
        reported: (decoded['odometerMeters'] as num?)?.toDouble(),
        reverse: decoded['gear'] == 'reverse',
      );
      scene = _objectContinuity.apply(
        _objectOrientation.apply(
          _smoother.apply(
            RoadScene.fromJson(decoded, displayOdometerMeters: roadDistance),
          ),
        ),
      );
      _displayHoldTimer?.cancel();
      final deadlines =
          scene.renderedObjects
              .map((o) => o.displayHoldUntilNanos)
              .whereType<int>()
              .toList()
            ..sort();
      if (deadlines.isNotEmpty) {
        final captured = scene;
        final remaining = (deadlines.first - scene.monotonicTimeNanos).clamp(
          0,
          200000000,
        );
        _displayHoldTimer = Timer(
          Duration(microseconds: (remaining / 1000).ceil()),
          () {
            if (!identical(scene, captured)) return;
            _objectContinuity.reset();
            // A stopped socket must not extend a 200ms ghost to the ordinary
            // telemetry timeout. Conservatively remove all held occupancies.
            scene = scene.withGeometry(
              plannedPath: scene.plannedPath,
              laneLines: scene.laneLines,
              roadEdges: scene.roadEdges,
              displayObjectHeadings: scene.displayObjectHeadings,
              displayObjects: scene.renderedObjects
                  .where((o) => o.displayHoldUntilNanos == null)
                  .toList(growable: false),
            );
            notifyListeners();
          },
        );
      }
      lastTelemetryAt = DateTime.now();
      telemetryStale = false;
      errorMessage = null;
      _telemetryTimer?.cancel();
      _telemetryTimer = Timer(telemetryTimeout, () {
        if (mode != GatewayMode.live) return;
        telemetryStale = true;
        scene = RoadScene.unavailable;
        _smoother.reset();
        _roadTravel.reset();
        _objectOrientation.reset();
        _objectContinuity.reset();
        notifyListeners();
      });
      notifyListeners();
    } on Object {
      errorMessage = '차에서 받은 주행 정보를 읽을 수 없어요.';
      notifyListeners();
    }
  }

  void _handleDisconnect(String message) {
    _closeTransport(closeSocket: false, stopCamera: false);
    mode = GatewayMode.error;
    errorMessage = message;
    connectedEndpoint = null;
    gatewayAuthenticated = false;
    notifyListeners();
  }

  void _closeTransport({bool closeSocket = true, bool stopCamera = true}) {
    // A silent/offroad telemetry socket is not the camera transport. Explicit
    // disconnect/demo switches still close video; telemetry recovery does not.
    if (stopCamera) unawaited(roadStream.disconnect());
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
    _displayHoldTimer?.cancel();
    _displayHoldTimer = null;
    telemetryStale = false;
    scene = RoadScene.unavailable;
    _smoother.reset();
    _roadTravel.reset();
    _objectOrientation.reset();
    _objectContinuity.reset();
    lastTelemetryAt = null;
    _demoTimer?.cancel();
    _demoTimer = null;
    _scenario = null;
    _socketSubscription?.cancel();
    _socketSubscription = null;
    if (closeSocket) _socket?.close();
    _socket = null;
    _connectedSession = null;
  }

  @override
  void dispose() {
    _closeTransport();
    roadStream.dispose();
    _status.dispose();
    super.dispose();
  }
}

class _StatusNotifier extends ChangeNotifier {
  void changed() => notifyListeners();
}
