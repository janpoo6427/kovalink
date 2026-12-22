import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/connect/connect_screen.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/web_rtc_road_stream.dart';

class FakeStream extends WebRtcRoadStream {
  final _view = RTCVideoRenderer();
  @override
  RTCVideoRenderer get renderer => _view;
  @override
  bool get hasVideo => status == RoadStreamStatus.streaming;
  void publish(RoadStreamStatus next) {
    status = next;
    notifyListeners();
  }

  bool blocked = false;
  @override
  bool get cleanupBlocked => blocked;

  bool closed = false;
  @override
  void dispose() {
    closed = true;
    super.dispose();
  }

  int starts = 0;
  int stops = 0;
  String? endpoint;
  @override
  Future<String?> connect({
    required String signalingEndpoint,
    String camera = 'road',
    GatewaySession? session,
  }) async {
    starts++;
    endpoint = signalingEndpoint;
    status = RoadStreamStatus.connecting;
    notifyListeners();
    return null;
  }

  @override
  Future<void> disconnect() async {
    if (closed) return;
    stops++;
    status = RoadStreamStatus.idle;
    notifyListeners();
  }
}

void main() {
  test(
    'production camera needs checked link, loopback remains development only',
    () {
      final g = GatewayController();
      expect(g.cameraEndpoint, isNull);
      g.mode = GatewayMode.live;
      g.connectedEndpoint = 'wss://100.64.0.2:8083/v1/telemetry';
      expect(g.cameraEndpoint, isNull);
      g.connectedEndpoint = 'wss://192.168.0.2:8082/v1/telemetry';
      expect(g.cameraEndpoint, isNull);
      g.connectedEndpoint = 'ws://127.0.0.1:8082/v1/telemetry';
      expect(g.cameraEndpoint, 'http://127.0.0.1:8082/v1/stream');
      g.mode = GatewayMode.demo;
      expect(g.cameraEndpoint, isNull);
      g.dispose();
    },
  );

  Future<({FakeStream stream, GatewayController gateway})> mount(
    WidgetTester tester, {
    bool enabled = true,
  }) async {
    final stream = FakeStream();
    final g = GatewayController(roadStream: stream);
    g.mode = GatewayMode.live;
    g.connectedEndpoint = 'ws://127.0.0.1:8082/v1/telemetry';
    g.telemetryStale = false;
    await tester.pumpWidget(
      MaterialApp(
        home: KovaLinkHome(
          controller: g,
          cameraEnabled: enabled,
          gpuSurfaceBuilder: (_, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pump();
    return (stream: stream, gateway: g);
  }

  Future<void> finish(WidgetTester tester, GatewayController g) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    g.dispose();
  }

  Finder getToggle() => find.byKey(const ValueKey('road-view-mode-button'));
  RoadViewMode mode(WidgetTester tester) =>
      tester.widget<RoadViewModeButton>(getToggle()).mode;

  testWidgets('preview gate prevents native connect in ordinary builds', (
    tester,
  ) async {
    final x = await mount(tester, enabled: false);
    expect(getToggle(), findsNothing);
    expect(x.stream.starts, 0);
    await finish(tester, x.gateway);
  });

  testWidgets(
    'device diagnostics reproducer is separately gated and route-owned',
    (tester) async {
      final stream = FakeStream();
      final gateway = GatewayController(roadStream: stream)
        ..mode = GatewayMode.live
        ..connectedEndpoint = 'ws://127.0.0.1:8082/v1/telemetry';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ConnectScreen(controller: gateway)),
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
        final navigator = Navigator.of(tester.element(button));
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('covered')),
          ),
        );
        await tester.pumpAndSettle();
        expect(stream.stops, 1, reason: 'covered diagnostic route stops video');
        navigator.pop();
        await tester.pumpAndSettle();
        expect(
          stream.starts,
          1,
          reason: 'return never reconnects automatically',
        );
        await tester.pumpWidget(const SizedBox());
        expect(stream.stops, 1);
      } else {
        expect(button, findsNothing);
        expect(stream.starts, 0);
        await tester.pumpWidget(const SizedBox());
      }
      gateway.dispose();
    },
  );

  testWidgets('diagnostic cleanup failure remains retryable', (tester) async {
    final stream = FakeStream();
    final gateway = GatewayController(roadStream: stream)
      ..mode = GatewayMode.live
      ..connectedEndpoint = 'ws://127.0.0.1:8082/v1/telemetry';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ConnectScreen(controller: gateway)),
      ),
    );
    if (cameraPreviewEnabled &&
        const bool.fromEnvironment('KOVALINK_CAMERA_DIAGNOSTICS')) {
      final on = find.byKey(const ValueKey('camera-on'));
      await tester.ensureVisible(on);
      await tester.tap(on);
      await tester.pump();
      stream.blocked = true;
      stream.publish(RoadStreamStatus.error);
      await tester.pump();
      final off = find.byKey(const ValueKey('camera-off'));
      expect(tester.widget<OutlinedButton>(off).onPressed, isNotNull);
      await tester.tap(off);
      await tester.pump();
      expect(stream.stops, 1);
      stream.publish(RoadStreamStatus.error);
      await tester.pump();
      expect(tester.widget<OutlinedButton>(off).onPressed, isNotNull);
      await tester.tap(off);
      await tester.pump();
      expect(stream.stops, 2);
      stream.blocked = false;
    }
    await tester.pumpWidget(const SizedBox());
    gateway.dispose();
  });

  testWidgets(
    'camera toggle starts front stream and returns directly to road, not overlay',
    (tester) async {
      final x = await mount(tester);
      await tester.tap(getToggle());
      await tester.pump();
      expect(x.stream.starts, 1);
      expect(x.stream.endpoint, 'http://127.0.0.1:8082/v1/stream');
      expect(mode(tester), RoadViewMode.scene);
      expect(find.text('카메라 연결 중'), findsOneWidget);
      x.stream.publish(RoadStreamStatus.streaming);
      await tester.pump();
      expect(mode(tester), RoadViewMode.camera);
      await tester.tap(getToggle());
      await tester.pump();
      expect(mode(tester), RoadViewMode.scene);
      expect(x.stream.stops, 1);
      expect(x.gateway.mode, GatewayMode.live);
      await finish(tester, x.gateway);
    },
  );

  testWidgets(
    'device replacement cancels camera without following new device',
    (tester) async {
      final x = await mount(tester);
      await tester.tap(getToggle());
      await tester.pump();
      x.gateway.connectedEndpoint = 'ws://127.0.0.2:8082/v1/telemetry';
      x.gateway.notifyListeners();
      await tester.pump();
      expect(mode(tester), RoadViewMode.scene);
      expect(x.stream.stops, 1);
      expect(x.stream.starts, 1);
      await finish(tester, x.gateway);
    },
  );

  testWidgets('cancel pending, failure and retry stay manual', (tester) async {
    final x = await mount(tester);
    await tester.tap(getToggle());
    await tester.tap(getToggle());
    await tester.pump();
    expect(x.stream.starts, 1);
    expect(x.stream.stops, 1);
    expect(mode(tester), RoadViewMode.scene);
    await tester.tap(getToggle());
    x.stream.publish(RoadStreamStatus.streaming);
    await tester.pump();
    x.stream.publish(RoadStreamStatus.error);
    await tester.pump();
    expect(mode(tester), RoadViewMode.scene);
    expect(x.stream.starts, 2);
    expect(x.gateway.mode, GatewayMode.live);
    await finish(tester, x.gateway);
  });

  testWidgets('stale telemetry does not close independent camera', (
    tester,
  ) async {
    final x = await mount(tester);
    await tester.tap(getToggle());
    await tester.pump();
    x.gateway.telemetryStale = true;
    x.gateway.notifyListeners();
    await tester.pump();
    expect(mode(tester), RoadViewMode.scene);
    expect(x.stream.stops, 0);
    expect(x.stream.starts, 1);
    await finish(tester, x.gateway);
  });

  testWidgets('background closes video; resume never auto-reconnects', (
    tester,
  ) async {
    final x = await mount(tester);
    await tester.tap(getToggle());
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(mode(tester), RoadViewMode.scene);
    expect(x.stream.stops, 1);
    expect(x.stream.starts, 1);
    await finish(tester, x.gateway);
  });

  testWidgets(
    'fast first frame removes showroom; rotation preserves and road re-entry stays manual',
    (tester) async {
      final x = await mount(tester);
      final showroom = find.byKey(const ValueKey('road-showroom-toggle'));
      // Select showroom directly before explicitly requesting the camera.
      final road = tester.widget<RoadViewScreen>(find.byType(RoadViewScreen));
      road.displayController!.selectShowroom(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('park-orbit-gesture')), findsOneWidget);
      await tester.tap(getToggle());
      await tester.pump(const Duration(milliseconds: 10));
      x.stream.publish(RoadStreamStatus.streaming);
      await tester.pump();
      expect(mode(tester), RoadViewMode.camera);
      expect(find.byKey(const ValueKey('park-orbit-gesture')), findsNothing);
      expect(find.byType(RTCVideoView), findsOneWidget);
      tester.view.physicalSize = const Size(900, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pump();
      expect(x.stream.starts, 1);
      expect(mode(tester), RoadViewMode.camera);
      await tester.tap(showroom);
      await tester.pumpAndSettle();
      expect(x.stream.stops, 1);
      expect(mode(tester), RoadViewMode.scene);
      await tester.tap(showroom);
      await tester.pumpAndSettle();
      expect(x.stream.starts, 1, reason: 'road entry never starts video');
      expect(find.byType(RTCVideoView), findsNothing);
      await finish(tester, x.gateway);
    },
  );

  testWidgets('opening settings ends camera before navigation', (tester) async {
    final x = await mount(tester);
    await tester.tap(getToggle());
    await tester.pump();
    await tester.tap(find.byTooltip('설정'));
    await tester.pump();
    expect(x.stream.stops, 1);
    expect(x.gateway.mode, GatewayMode.live);
    await finish(tester, x.gateway);
  });
}
