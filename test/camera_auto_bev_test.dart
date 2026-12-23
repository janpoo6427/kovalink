import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/web_rtc_road_stream.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'camera_home_test.dart' show FakeStream;
import 'gateway_bev_mapping_test.dart' show wire;

class AutoFeed extends GatewayController {
  AutoFeed(FakeStream stream) : super(roadStream: stream);
  void frame({bool road = true}) {
    mode = GatewayMode.live;
    gatewayAuthenticated = true;
    telemetryStale = false;
    lastTelemetryAt = DateTime.now();
    scene = RoadScene.fromJson(wire()..['gear'] = road ? 'drive' : 'park');
    notifyListeners();
  }
}

void main() {
  Future<({FakeStream stream, AutoFeed feed, SettingsController settings})>
  mount(
    WidgetTester t, {
    bool endpoint = true,
    bool road = true,
    bool? savedBev,
    bool enabled = true,
  }) async {
    final stream = FakeStream();
    final feed = AutoFeed(stream);
    if (endpoint) feed.connectedEndpoint = 'ws://127.0.0.1:8082/v1/telemetry';
    feed.frame(road: road);
    final settings = SettingsController(
      store: MemorySettingsStore({'gatewayBev': ?savedBev}),
    );
    await settings.load();
    await t.pumpWidget(
      MaterialApp(
        home: KovaLinkHome(
          controller: feed,
          settings: settings,
          cameraEnabled: enabled,
          gpuSurfaceBuilder: (_, _) => const SizedBox(),
        ),
      ),
    );
    await t.pump();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      feed.dispose();
      settings.dispose();
    });
    return (stream: stream, feed: feed, settings: settings);
  }

  RoadViewMode mode(WidgetTester t) => t
      .widget<RoadViewModeButton>(
        find.byKey(const ValueKey('road-view-mode-button')),
      )
      .mode;
  final camera = find.byKey(const ValueKey('road-view-mode-button'));
  final bev = find.byKey(const ValueKey('native-bev'));
  Future<void> staleFresh(WidgetTester t, AutoFeed feed) async {
    feed.telemetryStale = true;
    feed.notifyListeners();
    await t.pump();
    feed.frame();
    await t.pump();
  }

  for (final saved in [null, false, true]) {
    testWidgets(
      'default BEV and explicit first-frame video/off with saved $saved',
      (t) async {
        final x = await mount(t, savedBev: saved);
        expect(x.stream.starts, 0);
        expect(bev, findsOneWidget);
        expect(find.textContaining('네이티브 BEV 사용 불가'), findsWidgets);
        await t.tap(camera);
        await t.pump();
        expect(x.stream.starts, 1);
        expect(mode(t), RoadViewMode.scene);
        expect(bev, findsOneWidget);
        x.stream.publish(RoadStreamStatus.streaming);
        await t.pump();
        expect(mode(t), RoadViewMode.camera);
        expect(find.byType(RTCVideoView), findsOneWidget);
        expect(bev, findsNothing);
        await x.settings.update((s) => s.copyWith(brightness: 0.7));
        await t.pump();
        expect(mode(t), RoadViewMode.camera);
        await t.tap(camera);
        await t.pump();
        expect(x.stream.stops, 1);
        expect(mode(t), RoadViewMode.scene);
        expect(bev, findsOneWidget);
        x.stream.publish(RoadStreamStatus.streaming);
        await t.pump();
        expect(
          mode(t),
          RoadViewMode.scene,
          reason: 'late frame cannot reopen camera',
        );
        await staleFresh(t, x.feed);
        expect(x.stream.starts, 1);
        expect(bev, findsOneWidget);
      },
    );
  }
  testWidgets('endpoint arriving and raw remote never auto-connect', (t) async {
    final x = await mount(t, endpoint: false);
    expect(x.stream.starts, 0);
    for (final endpoint in [
      'wss://100.64.0.2:8083/v1/telemetry',
      'ws://127.0.0.1:8082/v1/telemetry',
    ]) {
      x.feed.connectedEndpoint = endpoint;
      x.feed.notifyListeners();
      await t.pump();
      expect(x.stream.starts, 0);
    }
  });
  testWidgets('P D and showroom road entries stay video-free', (t) async {
    final x = await mount(t, road: false);
    expect(bev, findsNothing);
    expect(find.byKey(const ValueKey('park-orbit-gesture')), findsOneWidget);
    x.feed.frame();
    await t.pumpAndSettle();
    expect(bev, findsOneWidget);
    expect(x.stream.starts, 0);
    x.feed.frame(road: false);
    await t.pumpAndSettle();
    expect(bev, findsNothing);
    final road = t.widget<RoadViewScreen>(find.byType(RoadViewScreen));
    road.displayController!.selectShowroom(false);
    await t.pumpAndSettle();
    road.displayController!.selectShowroom(true);
    await t.pumpAndSettle();
    road.displayController!.selectShowroom(false);
    await t.pumpAndSettle();
    expect(x.stream.starts, 0);
  });
  testWidgets('stale data removes BEV and recovery never starts camera', (
    t,
  ) async {
    final x = await mount(t);
    expect(bev, findsOneWidget);
    x.feed.telemetryStale = true;
    x.feed.notifyListeners();
    await t.pump();
    expect(bev, findsNothing);
    x.feed.frame();
    await t.pumpAndSettle();
    expect(bev, findsOneWidget);
    expect(x.stream.starts, 0);
  });
  for (final failure in [false, true]) {
    testWidgets(
      'no retry after ${failure ? "error" : "OFF"}, fresh recovery or P D',
      (t) async {
        final x = await mount(t);
        await t.tap(camera);
        await t.pump();
        if (failure) {
          x.stream.publish(RoadStreamStatus.error);
        } else {
          await t.tap(camera);
        }
        await t.pump();
        expect(bev, findsOneWidget);
        await staleFresh(t, x.feed);
        x.feed.frame(road: false);
        await t.pump();
        x.feed.frame();
        await t.pump();
        expect(x.stream.starts, 1);
        await t.tap(camera);
        await t.pump();
        expect(x.stream.starts, 2);
      },
    );
  }
  testWidgets(
    'background stops video and hidden P D does not restart on resume',
    (t) async {
      final x = await mount(t);
      await t.tap(camera);
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump();
      expect(x.stream.stops, 1);
      await staleFresh(t, x.feed);
      x.feed.frame(road: false);
      await t.pump();
      x.feed.frame();
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      expect(x.stream.starts, 1);
      expect(bev, findsOneWidget);
    },
  );
  testWidgets('covered route stops camera and return never retries', (t) async {
    final x = await mount(t);
    await t.tap(camera);
    await t.pump();
    final navigator = Navigator.of(t.element(find.byType(KovaLinkHome)));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('cover')),
      ),
    );
    await t.pumpAndSettle();
    expect(x.stream.stops, 1);
    await staleFresh(t, x.feed);
    navigator.pop();
    await t.pumpAndSettle();
    expect(x.stream.starts, 1);
  });
  testWidgets('device replacement and reconnect never follow automatically', (
    t,
  ) async {
    final x = await mount(t);
    await t.tap(camera);
    await t.pump();
    x.feed.connectedEndpoint = 'ws://localhost:8082/v1/telemetry';
    x.feed.notifyListeners();
    await t.pump();
    expect(x.stream.stops, 1);
    x.feed.mode = GatewayMode.disconnected;
    x.feed.telemetryStale = true;
    x.feed.notifyListeners();
    await t.pump();
    x.feed.frame();
    await t.pump();
    expect(x.stream.starts, 1);
    await t.tap(camera);
    await t.pump();
    expect(x.stream.starts, 2);
  });
  testWidgets('build gate prevents native connection', (t) async {
    final x = await mount(t, enabled: false);
    expect(x.stream.starts, 0);
    expect(camera, findsNothing);
    expect(bev, findsOneWidget);
  });
}
