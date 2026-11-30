import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';
import 'package:kovalink/src/models/object_orientation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'live websocket applies orientation and clears it across reconnect',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      var connection = 0;
      server.listen((request) async {
        final ws = await WebSocketTransformer.upgrade(request);
        sockets.add(ws);
        connection++;
        ws.add(
          jsonEncode({
            'schemaVersion': 2,
            'monotonicTimeNanos': 1000000000,
            'speedMps': 20,
            'gear': 'drive',
            'roadEdgeStds': [0.3],
            'objects': [
              {
                'id': 8,
                'kind': 'vehicle',
                'distanceMeters': 20,
                'leftMeters': 3.6,
                'relativeSpeedMps': connection == 1 ? -35 : -20,
                'moving': connection == 1,
                'lane': 'left',
              },
            ],
          }),
        );
      });
      final controller = GatewayController();
      addTearDown(() async {
        controller.dispose();
        for (final ws in sockets) {
          await ws.close();
        }
        await server.close(force: true);
      });
      Future<void> connect() async {
        final received = Completer<void>();
        void changed() {
          if (controller.scene.objects.isNotEmpty && !received.isCompleted) {
            received.complete();
          }
        }

        controller.addListener(changed);
        expect(
          await controller.connect(
            'ws://127.0.0.1:${server.port}/v1/telemetry',
          ),
          null,
        );
        await received.future.timeout(const Duration(seconds: 5));
        controller.removeListener(changed);
      }

      await connect();
      final first = controller.scene.objects.single;
      expect(
        controller.scene.displayObjectHeadings[first]!.abs(),
        closeTo(math.pi, 1e-9),
      );
      expect(first.relativeSpeedMps, -35);
      expect(first.distanceMeters, 20);
      expect(first.leftMeters, 3.6);
      expect(first.id, 8);
      expect(controller.scene.roadEdgeStds, [0.3]);
      controller.disconnect();
      await connect();
      expect(controller.scene.displayObjectHeadings, isEmpty);
      expect(controller.scene.objects.single.relativeSpeedMps, -20);
    },
  );
  test(
    'demo known oncoming heading uses ground direction without changing telemetry',
    () {
      final scenario = DemoDriveScenario();
      var seen = 0;
      var curved = 0;
      for (var t = 0; t < 90; t += 5) {
        final raw = scenario.sceneAt(Duration(seconds: t));
        final shown = ObjectOrientationTracker().apply(raw);
        expect(identical(shown.objects, raw.objects), true);
        for (final o in raw.objects) {
          if (o.motionHeadingRadians != null &&
              math.cos(o.motionHeadingRadians!) < -0.5) {
            expect(
              ObjectOrientation.pose(shown, o, o.length, 0).oncoming,
              true,
            );
            seen++;
            if (math.sin(o.motionHeadingRadians!).abs() > 0.01) curved++;
          }
        }
      }
      expect(seen, greaterThan(0));
      expect(curved, greaterThan(0));
    },
  );
}
