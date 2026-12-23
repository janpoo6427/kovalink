import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
// App policy/lifecycle fixtures only: no real VPN tunnel or camera hardware.
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/connect/connect_screen.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/kovapilot_endpoints.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/web_rtc_road_stream.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'camera_home_test.dart' show FakeStream;
import 'web_rtc_lifecycle_test.dart' show FakePeer, FakeRenderer;
import 'support/fake_wifi_gateway.dart';

class CheckedLink extends CommaLink {
  CheckedLink({required super.settings, required super.tokens});
  @override
  Future<GatewayCheck> check(GatewaySession session) async => (
    problem: null,
    health: KovaGatewayHealth(
      status: 'ok',
      schemaVersion: 1,
      bindScope: session.expectedScope,
      authentication: session.wifiAuthentication,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final pin = fixturePin(pinDeviceA);
  late SettingsController settings;
  late CheckedLink link;
  setUp(() {
    settings = SettingsController(
      store: MemorySettingsStore(),
      initial: AppSettings(
        registeredComma: RegisteredComma(
          pin: pin,
          host: '192.168.0.2',
          vpnHost: '100.90.80.70',
        ),
      ),
    );
    link = CheckedLink(settings: settings, tokens: MemoryCommaTokenStore());
  });
  tearDown(() {
    link.dispose();
    settings.dispose();
  });
  Future<void> open([String host = '100.90.80.70']) async {
    expect(
      await link.open(
        KovaDevice(
          host: host,
          port: 8083,
          secure: true,
          pin: pin,
          bindScope: 'tailnet',
          localNetwork: true,
        ),
      ),
      isNull,
    );
  }

  Finder toggle() => find.byKey(const ValueKey('road-view-mode-button'));
  RoadViewMode mode(WidgetTester tester) =>
      tester.widget<RoadViewModeButton>(toggle()).mode;
  Future<({FakeStream stream, GatewayController gateway})> mount(
    WidgetTester tester,
  ) async {
    await open();
    final stream = FakeStream();
    final gateway = GatewayController(roadStream: stream);
    expect(gateway.lastTelemetryAt, isNull);
    await tester.pumpWidget(
      MaterialApp(
        home: KovaLinkHome(
          controller: gateway,
          link: link,
          cameraEnabled: true,
          gpuSurfaceBuilder: (_, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pump();
    return (stream: stream, gateway: gateway);
  }

  Future<void> finish(WidgetTester tester, GatewayController gateway) async {
    await tester.pumpWidget(const SizedBox());
    gateway.dispose();
    await tester.pump();
  }

  test(
    'saved registration alone never enables camera; checked VPN does',
    () async {
      expect(link.cameraEndpoint, isNull);
      await open();
      expect(link.cameraEndpoint, 'https://100.90.80.70:8083/v1/stream');
      final gateway = GatewayController();
      expect(gateway.mode, GatewayMode.disconnected);
      expect(gateway.cameraEndpointFor(link: link), link.cameraEndpoint);
      link.session!.close();
      expect(link.cameraEndpoint, isNull);
      gateway.dispose();
    },
  );

  test('unregistered VPN and mismatched health never enable camera', () async {
    await settings.update((s) => s.withoutComma(s.registeredComma!));
    await open();
    expect(link.cameraEndpoint, isNull);
    await settings.update(
      (s) => s.copyWith(
        registeredComma: RegisteredComma(pin: pin, host: '192.168.0.2'),
      ),
    );
    expect(link.cameraEndpoint, isNotNull);
    link.health = const KovaGatewayHealth(
      status: 'ok',
      schemaVersion: 1,
      bindScope: 'wifi',
      authentication: 'localNetwork',
    );
    expect(link.cameraEndpoint, isNull);
  });

  test(
    'registered pinned VPN session reaches offer with no telemetry',
    () async {
      await open();
      final events = <String>[];
      var requests = 0;
      final stream = WebRtcRoadStream(
        rendererFactory: () => FakeRenderer(events),
        peerFactory: (_) async => FakePeer(events),
        offerPoster: (uri, {required sdp, required camera, session}) async {
          requests++;
          expect(uri.toString(), link.cameraEndpoint);
          expect(identical(session, link.session), isTrue);
          expect(session!.localNetworkPin, pin);
          expect(camera, 'road');
          return (sdp: 'answer', type: 'answer');
        },
      );
      expect(stream.sessionLimit, const Duration(seconds: 300));
      expect(
        await stream.connect(
          signalingEndpoint: link.cameraEndpoint!,
          session: link.session,
        ),
        isNull,
      );
      expect(requests, 1);
      expect(stream.hasVideo, isFalse);
      await stream.disconnect();
      stream.dispose();
      await stream.settled;
    },
  );

  test(
    'public, mismatched, malformed and closed targets fail before native or HTTP',
    () async {
      await open();
      final valid = link.cameraEndpoint!;
      final targets = [
        'https://8.8.8.8:8083/v1/stream',
        'https://example.com:8083/v1/stream',
        'https://100.90.80.71:8083/v1/stream',
        'https://100.90.80.70:8082/v1/stream',
        'http://100.90.80.70:8083/v1/stream',
        'https://user@100.90.80.70:8083/v1/stream',
        '$valid?token=private',
        '$valid#fragment',
        'https://100.90.80.70:8083/v1/health',
      ];
      final stream = WebRtcRoadStream(
        rendererFactory: () => throw StateError('native must not run'),
      );
      for (final target in targets) {
        expect(
          await stream.connect(
            signalingEndpoint: target,
            session: link.session,
          ),
          isNotNull,
          reason: target,
        );
        await expectLater(
          postKovapilotOffer(
            Uri.parse(target),
            sdp: 'offer',
            camera: 'road',
            session: link.session,
          ),
          throwsFormatException,
        );
      }
      expect(await stream.connect(signalingEndpoint: valid), isNotNull);
      link.session!.close();
      expect(
        await stream.connect(signalingEndpoint: valid, session: link.session),
        isNotNull,
      );
      stream.dispose();
      await stream.settled;
    },
  );

  test(
    'bearer pinned VPN remains accepted without leaking token in errors',
    () {
      final session = GatewaySession(
        endpoints: const KovapilotEndpoints(
          host: '100.90.80.70',
          port: 8083,
          secure: true,
        ),
        credentials: GatewayCredentials(pin: pin, token: testToken),
      );
      expect(
        cameraEndpointProblem(Uri.parse(session.endpoints.signaling), session),
        isNull,
      );
      final denied = cameraEndpointProblem(
        Uri.parse('https://100.90.80.71:8083/v1/stream'),
        session,
      )!;
      expect(denied, isNot(contains(testToken)));
      session.close();
    },
  );

  testWidgets(
    'offroad/no telemetry starts manually, waits first frame, then closes',
    (tester) async {
      final x = await mount(tester);
      await tester.tap(toggle());
      await tester.pump();
      expect(x.stream.starts, 1);
      expect(x.stream.endpoint, 'https://100.90.80.70:8083/v1/stream');
      expect(x.gateway.mode, GatewayMode.disconnected);
      expect(x.gateway.lastTelemetryAt, isNull);
      expect(mode(tester), RoadViewMode.scene);
      expect(find.text('카메라 연결 중'), findsOneWidget);
      x.gateway.telemetryStale = true;
      x.gateway.notifyListeners();
      await tester.pump();
      expect(x.stream.stops, 0);
      x.stream.publish(RoadStreamStatus.streaming);
      await tester.pump();
      expect(mode(tester), RoadViewMode.camera);
      final hud = tester.widget<DriveHud>(find.byType(DriveHud));
      expect(hud.scene.telemetryFresh, isFalse);
      expect(hud.scene.engagementKnown, isFalse);
      expect(hud.scene.objects, isEmpty);
      await tester.tap(toggle());
      await tester.pump();
      expect(mode(tester), RoadViewMode.scene);
      expect(x.stream.stops, 1);
      expect(x.gateway.mode, GatewayMode.disconnected);
      await finish(tester, x.gateway);
    },
  );

  testWidgets(
    'showroom and road selection work without camera frame or telemetry',
    (tester) async {
      final x = await mount(tester);
      final showroom = find.byKey(const ValueKey('road-showroom-toggle'));
      final road = tester.widget<RoadViewScreen>(find.byType(RoadViewScreen));
      expect(road.displayController!.showroom, isTrue);
      await tester.tap(showroom);
      await tester.pumpAndSettle();
      expect(road.displayController!.showroom, isFalse);
      await tester.tap(showroom);
      await tester.pumpAndSettle();
      expect(road.displayController!.showroom, isTrue);
      await tester.tap(toggle());
      await tester.pump();
      expect(mode(tester), RoadViewMode.scene);
      expect(road.displayController!.showroom, isFalse);
      await tester.tap(showroom);
      await tester.pumpAndSettle();
      expect(road.displayController!.showroom, isTrue);
      expect(
        x.stream.stops,
        1,
        reason: 'only the explicit manual start needs stopping',
      );
      x.stream.publish(RoadStreamStatus.streaming);
      await tester.pump();
      expect(
        mode(tester),
        RoadViewMode.scene,
        reason: 'late frame cannot steal showroom',
      );
      expect(
        x.stream.starts,
        1,
        reason: 'only explicit camera tap starts video',
      );
      await finish(tester, x.gateway);
    },
  );

  testWidgets(
    'VPN session replacement cancels; never follows new address automatically',
    (tester) async {
      final x = await mount(tester);
      await tester.tap(toggle());
      await tester.pump();
      await open('100.90.80.71');
      await tester.pump();
      expect(x.stream.stops, 1);
      expect(x.stream.starts, 1);
      expect(mode(tester), RoadViewMode.scene);
      x.stream.publish(RoadStreamStatus.streaming);
      await tester.pump();
      expect(mode(tester), RoadViewMode.scene);
      await tester.tap(toggle());
      await tester.pump();
      expect(x.stream.starts, 2);
      expect(x.stream.endpoint, 'https://100.90.80.71:8083/v1/stream');
      await finish(tester, x.gateway);
    },
  );

  testWidgets('registration removal cancels camera even with same session', (
    tester,
  ) async {
    final x = await mount(tester);
    await tester.tap(toggle());
    await tester.pump();
    unawaited(settings.update((s) => s.withoutComma(s.registeredComma!)));
    await tester.pump();
    expect(x.stream.stops, 1);
    expect(link.session!.isClosed, isFalse);
    await tester.tap(toggle());
    await tester.pump();
    expect(x.stream.starts, 1);
    await finish(tester, x.gateway);
  });

  testWidgets('VPN background closes; foreground requires new explicit tap', (
    tester,
  ) async {
    final x = await mount(tester);
    await tester.tap(toggle());
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(x.stream.stops, 1);
    expect(x.stream.starts, 1);
    expect(mode(tester), RoadViewMode.scene);
    await finish(tester, x.gateway);
  });

  testWidgets('diagnostics uses checked VPN even without telemetry', (
    tester,
  ) async {
    await open();
    final stream = FakeStream();
    final gateway = GatewayController(roadStream: stream);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectScreen(controller: gateway, link: link),
        ),
      ),
    );
    final button = find.byKey(const ValueKey('camera-on'));
    if (cameraPreviewEnabled &&
        const bool.fromEnvironment('KOVALINK_CAMERA_DIAGNOSTICS')) {
      expect(button, findsOneWidget);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      expect(stream.starts, 1);
      expect(stream.endpoint, link.cameraEndpoint);
      gateway.telemetryStale = true;
      gateway.notifyListeners();
      await tester.pump();
      expect(stream.stops, 0);
    } else {
      expect(button, findsNothing);
    }
    await finish(tester, gateway);
  });

  test(
    'telemetry loss and recovery do not close camera; explicit disconnect does',
    () async {
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      server.listen((request) async {
        sockets.add(await WebSocketTransformer.upgrade(request));
      });
      final stream = FakeStream();
      final gateway = GatewayController(roadStream: stream);
      final url = 'ws://127.0.0.1:${server.port}/v1/telemetry';
      try {
        await gateway.connect(url);
        final initialStops = stream.stops;
        final lost = Completer<void>();
        gateway.addListener(() {
          if (gateway.mode == GatewayMode.error && !lost.isCompleted) {
            lost.complete();
          }
        });
        await sockets.single.close();
        await lost.future.timeout(const Duration(seconds: 3));
        expect(stream.stops, initialStops);
        expect(await gateway.connectInBackground(url), isTrue);
        expect(stream.stops, initialStops);
        gateway.disconnect();
        expect(stream.stops, initialStops + 1);
      } finally {
        gateway.dispose();
        for (final socket in sockets) {
          await socket.close();
        }
        await server.close(force: true);
      }
    },
  );

  test('server offroad startup 503 is helpful and remains manual', () async {
    final events = <String>[];
    var requests = 0;
    final stream = WebRtcRoadStream(
      rendererFactory: () => FakeRenderer(events),
      peerFactory: (_) async => FakePeer(events),
      offerPoster: (uri, {required sdp, required camera, session}) async {
        requests++;
        throw CameraSignalingException(503);
      },
    );
    final message = await stream.connect(
      signalingEndpoint: 'http://127.0.0.1:8082/v1/stream',
    );
    expect(message, contains('콤마 전원과 VPN'));
    expect(message, contains('버튼'));
    expect(stream.hasVideo, isFalse);
    expect(events, contains('peer.dispose'));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(requests, 1);
    stream.dispose();
    await stream.settled;
  });
}
