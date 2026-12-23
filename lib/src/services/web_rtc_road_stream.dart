import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/local_endpoint_policy.dart';

/// Camera signaling is bound to one authenticated gateway and one exact route.
/// Loopback without a session is retained only for local development/tests.
String? cameraEndpointProblem(Uri target, GatewaySession? session) {
  final validation = LocalEndpointPolicy.validateSignaling(target.toString());
  if (validation != null) return validation;
  if (target.path != '/v1/stream' ||
      target.hasQuery ||
      target.hasFragment ||
      target.userInfo.isNotEmpty) {
    return '카메라 주소를 확인해 주세요.';
  }
  if (session == null && LocalEndpointPolicy.isLoopbackHost(target.host)) {
    return null;
  }
  if (session == null ||
      session.isClosed ||
      !session.covers(target) ||
      !session.endpoints.secure ||
      session.wifiAuthentication == null) {
    return '먼저 신뢰할 수 있는 콤마에 연결해 주세요.';
  }
  return null;
}

enum RoadStreamStatus { idle, connecting, streaming, error }

/// Release gate: native crash reproduction is required before public rollout.
const cameraPreviewEnabled = bool.fromEnvironment('KOVALINK_CAMERA_PREVIEW');

Map<String, dynamic> buildKovapilotStreamRequest({
  required String sdp,
  required String camera,
}) => {
  'sdp': sdp,
  'cameras': [camera],
  'enabled': true,
  'bridge_services_in': <String>[],
  'bridge_services_out': <String>[],
  'raw': false,
};

typedef RoadOffer = ({String sdp, String type});
typedef RoadOfferPoster =
    Future<RoadOffer> Function(
      Uri endpoint, {
      required String sdp,
      required String camera,
      GatewaySession? session,
    });

/// Uses the existing pinned/authenticated client without closing that shared
/// client. The deadline covers opening, headers AND body; no response/SDP/token
/// is included in errors. A failed request is aborted, not the telemetry client.
Future<RoadOffer> postKovapilotOffer(
  Uri endpoint, {
  required String sdp,
  required String camera,
  GatewaySession? session,
  Duration timeout = const Duration(seconds: 12),
}) async {
  final problem = cameraEndpointProblem(endpoint, session);
  if (problem != null) throw const FormatException('camera endpoint refused');
  final client =
      session?.client ?? (HttpClient()..findProxy = ((_) => 'DIRECT'));
  HttpClientRequest? request;
  var expired = false;
  Future<RoadOffer> exchange() async {
    final opened = await client.postUrl(endpoint);
    request = opened;
    if (expired) {
      opened.abort();
      throw TimeoutException('camera signaling');
    }
    opened.followRedirects = false;
    session?.authorize(opened);
    opened.headers.contentType = ContentType.json;
    opened.write(
      jsonEncode(buildKovapilotStreamRequest(sdp: sdp, camera: camera)),
    );
    final response = await opened.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      opened.abort();
      throw CameraSignalingException(response.statusCode);
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 256 * 1024) {
        opened.abort();
        throw const FormatException('camera answer too large');
      }
      bytes.addAll(chunk);
    }
    final json = jsonDecode(utf8.decode(bytes));
    if (json is! Map<String, dynamic> ||
        json['sdp'] is! String ||
        (json['sdp'] as String).isEmpty ||
        json['type'] != 'answer') {
      throw const FormatException('invalid camera answer');
    }
    return (sdp: json['sdp'] as String, type: 'answer');
  }

  try {
    return await exchange().timeout(timeout);
  } finally {
    expired = true;
    request?.abort();
    if (session == null) client.close(force: true);
  }
}

/// Status only; never retain server bodies, SDP, addresses or credentials.
class CameraSignalingException extends HttpException {
  CameraSignalingException(this.statusCode)
    : super('signaling HTTP $statusCode');
  final int statusCode;
}

class _Cancelled implements Exception {}

/// One receive-only front stream. All native allocation, attachment and teardown
/// are serialized. Intent revisions invalidate old callbacks immediately, even
/// while the preceding asynchronous operation is still settling.
class WebRtcRoadStream extends ChangeNotifier {
  WebRtcRoadStream({
    RTCVideoRenderer Function()? rendererFactory,
    Future<RTCPeerConnection> Function(Map<String, dynamic>)? peerFactory,
    RoadOfferPoster? offerPoster,
    this.firstFrameTimeout = const Duration(seconds: 15),
    this.nativeDeadline = const Duration(seconds: 12),
    this.sessionLimit = const Duration(seconds: 300),
  }) : _rendererFactory = rendererFactory ?? RTCVideoRenderer.new,
       _peerFactory = peerFactory ?? ((config) => createPeerConnection(config)),
       _offerPoster = offerPoster ?? postKovapilotOffer;

  final RTCVideoRenderer Function() _rendererFactory;
  final Future<RTCPeerConnection> Function(Map<String, dynamic>) _peerFactory;
  final RoadOfferPoster _offerPoster;
  final Duration firstFrameTimeout;
  final Duration nativeDeadline;
  final Duration sessionLimit;
  bool _nativeStalled = false;
  bool _cleanupFailed = false;
  bool get cleanupBlocked => _nativeStalled || _cleanupFailed;
  static const cleanupMessage =
      "카메라 종료를 확인하지 못했어요. 새 연결은 차단됩니다. 앱을 완전히 종료한 뒤 다시 열어 주세요.";
  RTCVideoRenderer? _renderer;
  RTCVideoRenderer get renderer => _renderer!;
  RoadStreamStatus status = RoadStreamStatus.idle;
  String? errorMessage;
  String diagnosticStage = 'idle';
  String camera = 'road';
  RTCPeerConnection? _peerConnection;
  RTCDataChannel? _dataChannel;
  bool _rendererInitialized = false;
  bool _disposed = false;
  int _revision = 0;
  Future<void> _tail = Future<void>.value();
  Timer? _firstFrameTimer;
  Timer? _sessionTimer;

  bool get hasVideo =>
      status == RoadStreamStatus.streaming && _renderer?.srcObject != null;
  Future<void> get settled => _tail;

  bool _current(int revision) => !_disposed && revision == _revision;
  void _check(int revision) {
    if (!_current(revision)) throw _Cancelled();
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  // A deadline reports the stall but NEVER releases the serial queue. Native
  // work is not cancellable: overlapping dispose with it risks a native crash.
  // If it eventually settles, the invalidated intent proceeds only to cleanup.
  Future<T> _native<T>(Future<T> Function() action) async {
    final timer = Timer(nativeDeadline, () {
      _nativeStalled = true;
      ++_revision;
      _cancelTimers();
      _stage('native.stalled');
      _setError(cleanupMessage);
      unawaited(_serialize(_closePeer));
    });
    try {
      return await action();
    } finally {
      timer.cancel();
    }
  }

  void _stage(String stage) {
    diagnosticStage = stage;
    // Fixed labels only: never addresses, tokens, SDP or native exception text.
    debugPrint('KovaLink camera: $stage');
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<String?> connect({
    required String signalingEndpoint,
    String camera = 'road',
    GatewaySession? session,
  }) {
    if (_disposed) return Future.value('카메라 화면이 닫혔어요.');
    if (cleanupBlocked) return Future.value(cleanupMessage);
    final revision = ++_revision;
    _cancelTimers();
    status = RoadStreamStatus.connecting;
    errorMessage = null;
    _notify();
    return _serialize(() async {
      await _closePeer();
      if (cleanupBlocked) {
        _setError(cleanupMessage);
        return cleanupMessage;
      }
      if (!_current(revision)) return null;
      final target = Uri.tryParse(signalingEndpoint.trim());
      final problem = target == null
          ? '카메라 주소를 확인해 주세요.'
          : cameraEndpointProblem(target, session) ??
                (camera != 'road' ? '전방 카메라만 지원해요.' : null);
      if (problem != null || target == null) {
        final message = problem ?? '카메라 주소를 확인해 주세요.';
        _setError(message);
        return message;
      }
      this.camera = camera;
      try {
        _stage('renderer.initialize');
        final renderer = _rendererFactory();
        _renderer = renderer;
        await _native(renderer.initialize);
        _rendererInitialized = true;
        _check(revision);
        renderer.onFirstFrameRendered = () {
          if (!_current(revision) || renderer.srcObject == null) return;
          _firstFrameTimer?.cancel();
          _stage('first-frame');
          status = RoadStreamStatus.streaming;
          _notify();
        };
        _stage('peer.create');
        final peer = await _native(
          () => _peerFactory({
            'iceServers': <Object>[],
            'sdpSemantics': 'unified-plan',
          }),
        );
        _peerConnection = peer;
        _check(revision);
        final gathered = Completer<void>();
        peer.onIceGatheringState = (state) {
          if (_current(revision) &&
              state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
              !gathered.isCompleted) {
            gathered.complete();
          }
        };
        peer.onConnectionState = (state) {
          if (!_current(revision)) return;
          if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
              state ==
                  RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
              state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
            _fail(revision, '카메라 연결이 끊겼어요. 로드뷰에서 다시 시도해 주세요.');
          }
        };
        peer.onTrack = (event) {
          if (!_current(revision) ||
              event.track.kind != 'video' ||
              event.streams.isEmpty) {
            return;
          }
          unawaited(
            _serialize(() async {
              if (!_current(revision)) return;
              try {
                _stage('renderer.attach');
                await _native(
                  () => renderer.setSrcObject(stream: event.streams.first),
                );
              } on Object {
                _fail(revision, '영상을 표시하지 못했어요. 로드뷰로 돌아가 주세요.');
              }
            }),
          );
        };
        _stage('peer.offer');
        _dataChannel = await _native(
          () => peer.createDataChannel('data', RTCDataChannelInit()),
        );
        _check(revision);
        await _native(
          () => peer.addTransceiver(
            kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
            init: RTCRtpTransceiverInit(
              direction: TransceiverDirection.RecvOnly,
            ),
          ),
        );
        _check(revision);
        final offer = await _native(peer.createOffer);
        _check(revision);
        await _native(() => peer.setLocalDescription(offer));
        _check(revision);
        if (peer.iceGatheringState !=
            RTCIceGatheringState.RTCIceGatheringStateComplete) {
          await gathered.future.timeout(const Duration(seconds: 5));
        }
        _check(revision);
        final local = await _native(peer.getLocalDescription);
        _check(revision);
        if (local?.sdp == null) throw const FormatException('missing offer');
        _stage('signaling.post');
        final answer = await _offerPoster(
          target,
          sdp: local!.sdp!,
          camera: camera,
          session: session,
        );
        _check(revision);
        if (session?.isClosed == true) throw _Cancelled();
        _stage('peer.answer');
        await _native(
          () => peer.setRemoteDescription(
            RTCSessionDescription(answer.sdp, answer.type),
          ),
        );
        _check(revision);
        // Match the existing server's bounded viewing policy. This local
        // timer starts after signaling, not at server connection detection.
        // Expiry requires a new explicit tap; never automatically reconnect.
        _sessionTimer = Timer(
          sessionLimit,
          () => _fail(revision, '카메라 시청 시간이 끝났어요. 로드뷰에서 다시 연결해 주세요.'),
        );
        _stage('first-frame.wait');
        _firstFrameTimer = Timer(
          firstFrameTimeout,
          () => _fail(revision, '영상이 도착하지 않았어요. 로드뷰에서 다시 시도해 주세요.'),
        );
        return null;
      } on _Cancelled {
        await _closePeer();
        if (_current(revision) && !cleanupBlocked) {
          status = RoadStreamStatus.idle;
          _notify();
        }
        return null;
      } on Object catch (error) {
        await _closePeer();
        if (cleanupBlocked) {
          _setError(cleanupMessage);
          return cleanupMessage;
        }
        if (!_current(revision)) return null;
        final code = error is CameraSignalingException
            ? error.statusCode
            : null;
        final message = switch (code) {
          409 => '카메라가 사용 중이거나 이전 연결을 정리하고 있어요. 잠시 뒤 버튼을 눌러 다시 연결해 주세요.',
          403 => '이 연결에는 카메라 보기 권한이 없어요.',
          401 => '콤마 인증을 확인한 뒤 다시 연결해 주세요.',
          503 =>
            '콤마 카메라를 준비하지 못했어요. 콤마 전원과 VPN 연결을 확인하고 잠시 뒤 버튼을 눌러 다시 시도해 주세요.',
          _ => '카메라에 연결할 수 없어요. 콤마 전원과 와이파이 또는 VPN 연결을 확인한 뒤 다시 시도해 주세요.',
        };
        _setError(message);
        return message;
      }
    });
  }

  void _fail(int revision, String message) {
    if (!_current(revision)) return;
    final failure = ++_revision;
    _cancelTimers();
    _setError(message);
    unawaited(
      _serialize(() async {
        await _closePeer();
        if (_current(failure)) _notify();
      }),
    );
  }

  Future<void> disconnect() {
    if (_disposed) return _tail;
    final revision = ++_revision;
    _cancelTimers();
    final alreadyIdle = status == RoadStreamStatus.idle && errorMessage == null;
    // A non-idle operation remains visibly stopping until cleanup succeeds.
    if (!alreadyIdle && !cleanupBlocked) {
      status = RoadStreamStatus.error;
      errorMessage = '카메라 연결을 종료하고 있어요.';
      _notify();
    }
    return _serialize(() async {
      await _closePeer();
      if (!_current(revision)) return;
      if (cleanupBlocked) {
        _setError(cleanupMessage);
        return;
      }
      status = RoadStreamStatus.idle;
      errorMessage = null;
      if (!alreadyIdle) _notify();
    });
  }

  void _cancelTimers() {
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
    _sessionTimer?.cancel();
    _sessionTimer = null;
  }

  Future<void> _closePeer() async {
    _cancelTimers();
    final hadResources = _renderer != null || _peerConnection != null;
    if (hadResources) _stage('cleanup.begin');
    final renderer = _renderer;
    final channel = _dataChannel;
    final peer = _peerConnection;
    if (peer != null) {
      peer.onTrack = null;
      peer.onConnectionState = null;
      peer.onIceGatheringState = null;
    }
    if (renderer != null) renderer.onFirstFrameRendered = null;
    Future<bool> attempt(Future<void> Function() action) async {
      try {
        await _native(action);
        return true;
      } on Object {
        _stage('cleanup.error');
        return false;
      }
    }

    if (renderer != null && _rendererInitialized) {
      await attempt(() => renderer.setSrcObject(stream: null));
    }
    final channelClosed = channel == null || await attempt(channel.close);
    if (channelClosed) _dataChannel = null;
    if (peer != null) {
      await attempt(peer.close);
      if (await attempt(peer.dispose)) {
        _peerConnection = null;
        // Vendor peer.dispose drains its owned data-channel registry too.
        _dataChannel = null;
      }
    }
    if (renderer != null && await attempt(renderer.dispose)) {
      _renderer = null;
      _rendererInitialized = false;
    }
    _cleanupFailed =
        _peerConnection != null || _dataChannel != null || _renderer != null;
    // Reaching here proves all outstanding native futures settled. Ownership
    // is released only for individually confirmed disposal, never on timeout.
    _nativeStalled = false;
    if (hadResources && !_cleanupFailed) _stage('cleanup.done');
    if (_cleanupFailed) {
      _setError(cleanupMessage);
    } else if (!_disposed &&
        status == RoadStreamStatus.error &&
        errorMessage == cleanupMessage) {
      status = RoadStreamStatus.idle;
      errorMessage = null;
      _notify();
    }
  }

  void _setError(String message) {
    status = RoadStreamStatus.error;
    errorMessage = message;
    _notify();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_revision;
    _cancelTimers();
    unawaited(_serialize(_closePeer));
    super.dispose();
  }
}
