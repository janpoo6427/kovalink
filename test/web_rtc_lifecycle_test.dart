import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kovalink/src/services/web_rtc_road_stream.dart';

class FakeRenderer extends RTCVideoRenderer {
  FakeRenderer(this.events);
  final List<String> events;
  MediaStream? source;
  Completer<void>? initializing;
  Completer<void>? attaching;
  bool failInitialize = false;
  @override
  Future<void> initialize() async {
    events.add('initialize');
    if (failInitialize) throw StateError('native init');
    await initializing?.future;
  }

  @override
  MediaStream? get srcObject => source;
  @override
  Future<void> setSrcObject({MediaStream? stream, String? trackId}) async {
    events.add(stream == null ? 'detach' : 'attach');
    if (stream != null) await attaching?.future;
    source = stream;
  }

  @override
  Future<void> dispose() async {
    events.add('renderer.dispose');
    await super.dispose();
  }
}

class FakeChannel extends Fake implements RTCDataChannel {
  FakeChannel(this.events);
  final List<String> events;
  bool failClose = false;
  @override
  Future<void> close() async {
    events.add('channel.close');
    if (failClose) throw StateError('close');
  }
}

class FakeTransceiver extends Fake implements RTCRtpTransceiver {}

class FakeMedia extends Fake implements MediaStream {}

class FakeTrack extends Fake implements MediaStreamTrack {
  @override
  String get kind => 'video';
}

class FakePeer extends Fake implements RTCPeerConnection {
  FakePeer(this.events) : channel = FakeChannel(events);
  final List<String> events;
  final FakeChannel channel;
  bool failClose = false;
  bool failDispose = false;
  Completer<void>? remotePending;
  @override
  void Function(RTCTrackEvent)? onTrack;
  @override
  void Function(RTCPeerConnectionState)? onConnectionState;
  @override
  void Function(RTCIceGatheringState)? onIceGatheringState;
  @override
  RTCIceGatheringState get iceGatheringState =>
      RTCIceGatheringState.RTCIceGatheringStateComplete;
  @override
  Future<RTCDataChannel> createDataChannel(
    String label,
    RTCDataChannelInit dataChannelDict,
  ) async => channel;
  @override
  Future<RTCRtpTransceiver> addTransceiver({
    MediaStreamTrack? track,
    RTCRtpMediaType? kind,
    RTCRtpTransceiverInit? init,
  }) async {
    expect(kind, RTCRtpMediaType.RTCRtpMediaTypeVideo);
    expect(init!.direction, TransceiverDirection.RecvOnly);
    return FakeTransceiver();
  }

  @override
  Future<RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) async => RTCSessionDescription('offer', 'offer');
  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {}
  @override
  Future<RTCSessionDescription?> getLocalDescription() async =>
      RTCSessionDescription('offer', 'offer');
  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    events.add('answer');
    await remotePending?.future;
  }

  @override
  Future<void> close() async {
    events.add('peer.close');
    if (failClose) throw StateError('close');
  }

  @override
  Future<void> dispose() async {
    events.add('peer.dispose');
    if (failDispose) throw StateError('dispose');
  }

  void track() =>
      onTrack?.call(RTCTrackEvent(streams: [FakeMedia()], track: FakeTrack()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> events;
  late List<FakeRenderer> renderers;
  late List<FakePeer> peers;
  WebRtcRoadStream make({RoadOfferPoster? poster, Duration? timeout}) =>
      WebRtcRoadStream(
        rendererFactory: () {
          final r = FakeRenderer(events);
          renderers.add(r);
          return r;
        },
        peerFactory: (_) async {
          final p = FakePeer(events);
          peers.add(p);
          return p;
        },
        offerPoster:
            poster ??
            (uri, {required sdp, required camera, session}) async {
              expect(camera, 'road');
              return (sdp: 'answer', type: 'answer');
            },
        firstFrameTimeout: timeout ?? const Duration(seconds: 15),
      );
  const endpoint = 'http://127.0.0.1:8082/v1/stream';
  setUp(() {
    events = [];
    renderers = [];
    peers = [];
  });

  test('track is not playing; first rendered frame is required', () async {
    final s = make();
    await s.connect(signalingEndpoint: endpoint);
    peers.single.track();
    await s.settled;
    expect(s.status, RoadStreamStatus.connecting);
    expect(s.hasVideo, isFalse);
    renderers.single.onFirstFrameRendered!();
    expect(s.status, RoadStreamStatus.streaming);
    expect(s.hasVideo, isTrue);
    await s.disconnect();
    expect(events.sublist(events.indexOf('detach')), [
      'detach',
      'channel.close',
      'peer.close',
      'peer.dispose',
      'renderer.dispose',
    ]);
    s.dispose();
    await s.settled;
  });

  test(
    'cancel during answer ignores late answer and stale callbacks',
    () async {
      final answer = Completer<RoadOffer>();
      final posted = Completer<void>();
      final s = make(
        poster: (uri, {required sdp, required camera, session}) {
          posted.complete();
          return answer.future;
        },
      );
      final connection = s.connect(signalingEndpoint: endpoint);
      await posted.future;
      final staleTrack = peers.single.onTrack!;
      final staleFrame = renderers.single.onFirstFrameRendered!;
      final stopping = s.disconnect();
      staleTrack(RTCTrackEvent(streams: [FakeMedia()], track: FakeTrack()));
      staleFrame();
      answer.complete((sdp: 'late', type: 'answer'));
      await connection;
      await stopping;
      expect(events, isNot(contains('answer')));
      expect(events, isNot(contains('attach')));
      expect(s.status, RoadStreamStatus.idle);
      s.dispose();
      await s.settled;
    },
  );

  test(
    'latest rapid connect owns one peer; superseded work never allocates',
    () async {
      final s = make();
      final a = s.connect(signalingEndpoint: endpoint);
      final b = s.connect(signalingEndpoint: endpoint);
      await Future.wait([a, b]);
      expect(peers, hasLength(1));
      await s.disconnect();
      s.dispose();
      await s.settled;
    },
  );

  test(
    'dispose during renderer initialization waits and never creates peer',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final r = FakeRenderer(events)..initializing = release;
      final s = WebRtcRoadStream(
        rendererFactory: () {
          started.complete();
          return r;
        },
        peerFactory: (_) async {
          fail('peer after dispose');
        },
      );
      final pending = s.connect(signalingEndpoint: endpoint);
      await started.future;
      s.dispose();
      release.complete();
      await pending;
      await s.settled;
      expect(events, ['initialize', 'detach', 'renderer.dispose']);
    },
  );

  test(
    'cancel during native attach waits and ignores stale first frame',
    () async {
      final s = make();
      await s.connect(signalingEndpoint: endpoint);
      final renderer = renderers.single..attaching = Completer<void>();
      final staleFrame = renderer.onFirstFrameRendered!;
      peers.single.track();
      await Future<void>.delayed(Duration.zero);
      expect(events, contains('attach'));
      final stop = s.disconnect();
      staleFrame();
      expect(s.hasVideo, isFalse);
      expect(events, isNot(contains('detach')));
      expect(events, isNot(contains('peer.dispose')));
      renderer.attaching!.complete();
      await stop;
      await s.settled;
      expect(
        events,
        containsAllInOrder([
          'attach',
          'detach',
          'peer.dispose',
          'renderer.dispose',
        ]),
      );
      expect(s.status, RoadStreamStatus.idle);
      s.dispose();
      await s.settled;
    },
  );

  test('initialization error is recoverable with a fresh renderer', () async {
    var first = true;
    final s = WebRtcRoadStream(
      rendererFactory: () {
        final r = FakeRenderer(events)..failInitialize = first;
        first = false;
        return r;
      },
      peerFactory: (_) async => FakePeer(events),
      offerPoster: (uri, {required sdp, required camera, session}) async =>
          (sdp: 'answer', type: 'answer'),
    );
    expect(await s.connect(signalingEndpoint: endpoint), isNotNull);
    expect(s.status, RoadStreamStatus.error);
    expect(await s.connect(signalingEndpoint: endpoint), isNull);
    expect(s.status, RoadStreamStatus.connecting);
    await s.disconnect();
    s.dispose();
    await s.settled;
  });

  test('close failure does not skip peer and renderer disposal', () async {
    final s = make();
    await s.connect(signalingEndpoint: endpoint);
    peers.single.channel.failClose = true;
    await s.disconnect();
    expect(
      events,
      containsAllInOrder([
        'channel.close',
        'peer.close',
        'peer.dispose',
        'renderer.dispose',
      ]),
    );
    s.dispose();
    await s.settled;
  });

  test('first-frame timeout closes stream and offers explicit retry', () async {
    final s = make(timeout: const Duration(milliseconds: 10));
    await s.connect(signalingEndpoint: endpoint);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await s.settled;
    expect(s.status, RoadStreamStatus.error);
    expect(events, contains('peer.dispose'));
    s.dispose();
    await s.settled;
  });

  test('viewing limit closes camera without automatic retry', () async {
    var requests = 0;
    final s = WebRtcRoadStream(
      sessionLimit: const Duration(milliseconds: 20),
      rendererFactory: () => FakeRenderer(events),
      peerFactory: (_) async => FakePeer(events),
      offerPoster: (uri, {required sdp, required camera, session}) async {
        requests++;
        return (sdp: 'answer', type: 'answer');
      },
    );
    await s.connect(signalingEndpoint: endpoint);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await s.settled;
    expect(s.status, RoadStreamStatus.error);
    expect(s.errorMessage, contains('시청 시간이 끝났어요'));
    expect(events, contains('peer.dispose'));
    expect(requests, 1);
    s.dispose();
    await s.settled;
  });

  test('non-front camera rejected before native initialization', () async {
    final s = make();
    expect(
      await s.connect(signalingEndpoint: endpoint, camera: 'driver'),
      isNotNull,
    );
    expect(renderers, isEmpty);
    s.dispose();
    await s.settled;
  });

  test(
    'remote target without active pinned session never initializes native',
    () async {
      final s = make();
      expect(
        await s.connect(
          signalingEndpoint: 'https://192.168.0.2:8082/v1/stream',
        ),
        isNotNull,
      );
      expect(renderers, isEmpty);
      s.dispose();
      await s.settled;
    },
  );

  test(
    'hung native answer blocks allocation, keeps queue, then cleans up',
    () async {
      final p = FakePeer(events)..remotePending = Completer<void>();
      final s = WebRtcRoadStream(
        nativeDeadline: const Duration(milliseconds: 15),
        rendererFactory: () => FakeRenderer(events),
        peerFactory: (_) async => p,
        offerPoster: (uri, {required sdp, required camera, session}) async =>
            (sdp: 'answer', type: 'answer'),
      );
      final connecting = s.connect(signalingEndpoint: endpoint);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(s.cleanupBlocked, isTrue);
      expect(s.status, RoadStreamStatus.error);
      expect(
        await s.connect(signalingEndpoint: endpoint),
        WebRtcRoadStream.cleanupMessage,
      );
      expect(events, isNot(contains('peer.close')));
      final closing = s.disconnect();
      expect(s.status, RoadStreamStatus.error);
      p.remotePending!.complete();
      await connecting;
      await closing;
      await s.settled;
      expect(events, contains('peer.dispose'));
      expect(s.cleanupBlocked, isFalse);
      s.dispose();
      await s.settled;
    },
  );

  test(
    'failed close plus dispose retains ownership and blocks new peer',
    () async {
      final s = make();
      await s.connect(signalingEndpoint: endpoint);
      final p = peers.single
        ..failClose = true
        ..failDispose = true;
      await s.disconnect();
      expect(s.status, RoadStreamStatus.error);
      expect(s.cleanupBlocked, isTrue);
      expect(
        await s.connect(signalingEndpoint: endpoint),
        WebRtcRoadStream.cleanupMessage,
      );
      expect(peers, hasLength(1));
      p.failClose = p.failDispose = false;
      await s.disconnect();
      expect(events.where((e) => e == 'peer.dispose'), hasLength(2));
      expect(s.cleanupBlocked, isFalse);
      expect(s.status, RoadStreamStatus.idle);
      s.dispose();
      await s.settled;
    },
  );

  test('already idle disconnect is notification-idempotent', () async {
    final s = make();
    var notifications = 0;
    s.addListener(() => notifications++);
    await s.disconnect();
    await s.disconnect();
    expect(notifications, 0);
    s.dispose();
    await s.settled;
  });

  test(
    'busy response releases local peer and never retries automatically',
    () async {
      var requests = 0;
      final s = make(
        poster: (uri, {required sdp, required camera, session}) async {
          requests++;
          throw CameraSignalingException(409);
        },
      );
      expect(
        await s.connect(signalingEndpoint: endpoint),
        contains('사용 중이거나 이전 연결을 정리'),
      );
      expect(s.status, RoadStreamStatus.error);
      expect(s.hasVideo, isFalse);
      expect(
        events,
        containsAllInOrder(['peer.close', 'peer.dispose', 'renderer.dispose']),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await s.settled;
      expect(requests, 1);
      expect(peers, hasLength(1));
      await s.connect(signalingEndpoint: endpoint);
      expect(requests, 2, reason: 'only explicit user retry starts a request');
      s.dispose();
      await s.settled;
    },
  );

  test(
    'HTTP redirect is rejected without following another endpoint',
    () async {
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var requests = 0;
      server.listen((request) async {
        requests++;
        request.response.statusCode = 307;
        request.response.headers.set(HttpHeaders.locationHeader, '/other');
        await request.response.close();
      });
      try {
        await expectLater(
          postKovapilotOffer(
            Uri.parse('http://127.0.0.1:${server.port}/v1/stream'),
            sdp: 'offer',
            camera: 'road',
          ),
          throwsA(
            isA<CameraSignalingException>().having(
              (e) => e.statusCode,
              'status',
              307,
            ),
          ),
        );
        expect(requests, 1);
      } finally {
        await server.close(force: true);
      }
    },
  );

  test('HTTP error never exposes response body', () async {
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.statusCode = 403;
      request.response.write('SECRET response body');
      await request.response.close();
    });
    try {
      await expectLater(
        postKovapilotOffer(
          Uri.parse('http://127.0.0.1:${server.port}/v1/stream'),
          sdp: 'offer',
          camera: 'road',
        ),
        throwsA(
          isA<HttpException>().having(
            (e) => e.message,
            'redacted',
            'signaling HTTP 403',
          ),
        ),
      );
    } finally {
      await server.close(force: true);
    }
  });

  test('whole response body has a deadline', () async {
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.write('{');
      await request.response.flush();
    });
    try {
      await expectLater(
        postKovapilotOffer(
          Uri.parse('http://127.0.0.1:${server.port}/v1/stream'),
          sdp: 'offer',
          camera: 'road',
          timeout: const Duration(milliseconds: 40),
        ),
        throwsA(isA<TimeoutException>()),
      );
    } finally {
      await server.close(force: true);
    }
  });
}
