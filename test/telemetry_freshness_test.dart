import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';

Map<String, dynamic> frame(int ms, {bool? engaged}) => {
  'schemaVersion': 2,
  'monotonicTimeNanos': ms * 1000000,
  'speedMps': 20,
  'gear': 'drive',
  'engaged': ?engaged,
};
RoadScene parse(Map<String, dynamic> f) => RoadScene.fromJson(f);
Future<(GatewayController, WebSocket)> connect() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final socket = Completer<WebSocket>();
  server.listen((r) async {
    socket.complete(await WebSocketTransformer.upgrade(r));
  });
  final c = GatewayController();
  addTearDown(() async {
    c.dispose();
    await server.close(force: true);
  });
  await c.connect('ws://127.0.0.1:${server.port}/v1/telemetry');
  return (c, await socket.future);
}

Future<void> send(GatewayController c, WebSocket ws, Object payload) async {
  final done = Completer<void>();
  void listener() {
    if (!done.isCompleted) done.complete();
  }

  c.addListener(listener);
  ws.add(payload is String ? payload : jsonEncode(payload));
  await done.future.timeout(const Duration(seconds: 2));
  c.removeListener(listener);
}

Future<void> pump(
  WidgetTester t,
  RoadScene s, {
  bool showNumbers = true,
}) async {
  t.view.physicalSize = const Size(540, 960);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DriveHud(scene: s, compact: true, showNumbers: showNumbers),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'presence survives geometry copies and explicit empties stay reported',
    () {
      final s = parse(frame(1));
      expect(s.engagementKnown, false);
      expect(s.plannedPathReported, false);
      expect(s.objectsReported, false);
      expect(s.navigationReported, false);
      final copy = s.withGeometry(
        plannedPath: [],
        laneLines: [],
        roadEdges: [],
      );
      expect(copy.engagementKnown, false);
      expect(copy.plannedPathReported, false);
      expect(copy.navigationReported, false);
      final empty = parse({
        ...frame(2, engaged: false),
        'plannedPath': [],
        'objects': [],
        'navigation': null,
      });
      expect(empty.plannedPathReported, true);
      expect(empty.objectsReported, true);
      expect(empty.engagementKnown, true);
      expect(empty.navigationReported, true);
    },
  );
  test(
    'unknown recovery does not start engagement sweep; confirmed off->on does',
    () {
      final d = SceneDirector();
      const size = Size(540, 960);
      d.update(parse(frame(0, engaged: true)), size);
      d.update(parse(frame(50)), size);
      expect(
        d.update(parse(frame(100, engaged: true)), size).path.sweep,
        lessThan(0),
      );
      d.update(parse(frame(150, engaged: false)), size);
      expect(d.update(parse(frame(200, engaged: true)), size).path.sweep, 0);
    },
  );
  test(
    'malformed optional TBT does not discard base; invalid base rejected',
    () {
      final s = parse({
        ...frame(0, engaged: true),
        'tbt': {},
        'navigation': {'source': 12},
      });
      expect(s.engaged, true);
      expect(s.tbt, isNull);
      expect(s.navigation, isNull);
      expect(
        () => parse({...frame(0), 'speedMps': double.nan}),
        throwsFormatException,
      );
    },
  );
  test(
    'silent socket expires without another packet and cleanly recovers',
    () async {
      final (c, ws) = await connect();
      expect(c.scene.telemetryFresh, false);
      expect(c.scene.engagementKnown, false);
      await send(c, ws, frame(100, engaged: true));
      expect(c.scene.telemetryFresh, true);
      final expired = Completer<void>();
      c.addListener(() {
        if (c.telemetryStale && !expired.isCompleted) expired.complete();
      });
      await expired.future.timeout(const Duration(seconds: 3));
      expect(c.mode, GatewayMode.live);
      expect(c.scene.telemetryFresh, false);
      expect(c.scene.engaged, false);
      expect(c.scene.gear, VehicleGear.unknown);
      expect(c.scene.objects, isEmpty);
      await send(c, ws, frame(1200, engaged: true));
      expect(c.telemetryStale, false);
      expect(c.scene.speedMps, 20);
      expect(c.scene.engagementKnown, true);
    },
  );
  test(
    'parse recovery clears error and malformed frames do not refresh watchdog',
    () async {
      final (c, ws) = await connect();
      await send(c, ws, frame(0, engaged: true));
      final stamp = c.lastTelemetryAt;
      await send(c, ws, '{broken');
      expect(c.errorMessage, isNotNull);
      expect(c.lastTelemetryAt, stamp);
      await send(c, ws, frame(50, engaged: false));
      expect(c.errorMessage, isNull);
      expect(c.scene.engaged, false);
    },
  );
  test(
    'disconnect cancels watchdog instead of later emitting stale live state',
    () async {
      final (c, ws) = await connect();
      await send(c, ws, frame(0, engaged: true));
      c.disconnect();
      var notifications = 0;
      c.addListener(() => notifications++);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect(notifications, 0);
      expect(c.mode, GatewayMode.disconnected);
    },
  );
  testWidgets(
    'unknown state and expired speed are not shown as standby or zero',
    (t) async {
      await pump(t, parse(frame(0)));
      expect(find.text('조향 상태 확인 중'), findsOneWidget);
      expect(find.text('조향 보조 대기'), findsNothing);
      await pump(t, RoadScene.unavailable);
      expect(find.text('주행 정보 수신 지연'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      expect(find.text('설정'), findsOneWidget);
      await pump(t, RoadScene.unavailable, showNumbers: false);
      expect(find.text('주행 정보 수신 지연'), findsOneWidget);
    },
  );
  testWidgets(
    'missing nav shows bounded neutral shell, explicit end clears immediately',
    (t) async {
      final active = parse({
        ...frame(0),
        'navigation': {'source': 'carrotV2'},
        'tbt': {'distanceMeters': 120, 'maneuver': 'turnLeft'},
      });
      await pump(t, active);
      expect(find.byType(TbtCard), findsOneWidget);
      await pump(t, parse(frame(50)));
      expect(find.text('내비 정보 확인 중'), findsOneWidget);
      expect(find.text('120 m'), findsNothing);
      await t.pump(const Duration(milliseconds: 501));
      expect(find.text('내비 정보 확인 중'), findsNothing);
      await pump(t, active);
      await pump(
        t,
        parse({
          ...frame(100),
          'navigation': {'source': 'none'},
        }),
      );
      expect(find.text('내비 정보 확인 중'), findsNothing);
      expect(find.byType(TbtCard), findsNothing);
    },
  );
  testWidgets(
    'unknown sensor badge is not present for explicit empty detections',
    (t) async {
      await pump(t, parse(frame(0)));
      expect(find.byKey(const ValueKey('objects-unavailable')), findsOneWidget);
      await pump(t, parse({...frame(50), 'objects': []}));
      expect(find.byKey(const ValueKey('objects-unavailable')), findsNothing);
    },
  );
  testWidgets('unavailable compact HUD fits narrow phone with larger text', (
    t,
  ) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: DriveHud(scene: RoadScene.unavailable, compact: true),
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
  });
}
