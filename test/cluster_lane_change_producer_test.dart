import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/target_lane_floor.dart';
import 'package:flutter/widgets.dart';
import 'telemetry_freshness_test.dart' as transport;

const hashes = {
  'left_lane_change':
      '7f1dea2e38955dade84cb6f74c47c8d7964d81de4be54c4a2f2ec0b71a0b4ca0',
  'right_arrow_only':
      '19b8d209432aa95a1987b51d9de90ce2288a5c1d53cdafacaf3bea84653e4b45',
  'no_field':
      '7c6bc602ed49366912ad690b048cd8eb18f883fca3d97011e949d7a36b6af944',
};
String raw(String name) =>
    File('test/fixtures/cluster_lane_change/$name.json').readAsStringSync();
RoadScene parse(String name) =>
    RoadScene.fromJson(jsonDecode(raw(name)) as Map<String, dynamic>);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('pinned producer outputs preserve exact bytes and empty geometry', () {
    for (final entry in hashes.entries) {
      final bytes = File(
        'test/fixtures/cluster_lane_change/${entry.key}.json',
      ).readAsBytesSync();
      expect(sha256.convert(bytes).toString(), entry.value);
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      expect(json['laneLines'], isEmpty);
      expect(json['plannedPath'], isEmpty);
      final scene = parse(entry.key);
      expect(scene.speedMps, 16.7);
      expect(scene.gear, VehicleGear.drive);
      expect(scene.laneLines, isEmpty);
      expect(scene.plannedPath, isEmpty);
      // These real function outputs cannot prove a rendered lane: no bounds.
      expect(TargetLaneFloor.forScene(scene), isEmpty);
      if (entry.key == 'no_field') {
        expect(json.containsKey('clusterLaneChange'), false);
      } else {
        final fields = json['clusterLaneChange'] as Map;
        expect(fields.length, 6);
        expect(fields.values.every((v) => v is bool), true);
      }
    }
  });
  test(
    'actual producer target and arrow-only semantics remain independent',
    () {
      final left = parse('left_lane_change');
      expect(left.clusterLaneChange!.leftArrow, true);
      expect(left.clusterLaneChange!.rightArrow, false);
      expect(left.targetLaneSide, LaneChangeSide.left);
      expect(left.laneChangeAvailable(LaneChangeSide.left), true);
      expect(left.laneChangeAvailable(LaneChangeSide.right), false);
      expect(left.leftBlinker, true);
      expect(left.rightBlinker, false);
      final right = parse('right_arrow_only');
      expect(right.clusterLaneChange!.rightArrow, true);
      expect(right.targetLaneSide, isNull);
      expect(right.laneChangeAvailable(LaneChangeSide.left), false);
      expect(right.laneChangeAvailable(LaneChangeSide.right), false);
      expect(right.rightBlinker, true);
      expect(right.leftBlinker, false);
      final absent = parse('no_field');
      expect(absent.clusterLaneChange, isNull);
      expect(absent.laneChangeAvailable(LaneChangeSide.left), isNull);
      expect(absent.laneChangeAvailable(LaneChangeSide.right), isNull);
    },
  );
  testWidgets('producer statuses do not add text over road view', (
    tester,
  ) async {
    await transport.pump(tester, parse('left_lane_change'));
    expect(
      find.byKey(const ValueKey('lane-change-system-status')),
      findsNothing,
    );
    await transport.pump(tester, parse('right_arrow_only'));
    expect(find.text('좌 미충족 · 우 미충족 · 안전 보장 아님'), findsNothing);
    await transport.pump(tester, parse('no_field'));
    expect(
      find.byKey(const ValueKey('lane-change-system-status')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
  test(
    'exact producer bytes traverse WebSocket and clear on omission, timeout, disconnect',
    () async {
      final (controller, socket) = await transport.connect();
      await transport.send(controller, socket, raw('left_lane_change'));
      expect(controller.scene.targetLaneSide, LaneChangeSide.left);
      expect(controller.scene.laneChangeAvailable(LaneChangeSide.left), true);
      await transport.send(controller, socket, raw('right_arrow_only'));
      expect(controller.scene.targetLaneSide, isNull);
      expect(controller.scene.rightBlinker, true);
      expect(controller.scene.laneChangeAvailable(LaneChangeSide.right), false);
      await transport.send(controller, socket, raw('no_field'));
      expect(controller.scene.clusterLaneChange, isNull);
      expect(controller.scene.laneChangeAvailable(LaneChangeSide.left), isNull);
      await transport.send(controller, socket, raw('left_lane_change'));
      final stale = Completer<void>();
      void observe() {
        if (controller.telemetryStale && !stale.isCompleted) stale.complete();
      }

      controller.addListener(observe);
      await stale.future.timeout(const Duration(seconds: 3));
      controller.removeListener(observe);
      expect(controller.scene.targetLaneSide, isNull);
      expect(controller.scene.laneChangeAvailable(LaneChangeSide.left), isNull);
      await transport.send(controller, socket, raw('left_lane_change'));
      expect(controller.scene.targetLaneSide, LaneChangeSide.left);
      controller.disconnect();
      expect(controller.scene.targetLaneSide, isNull);
      expect(controller.scene.laneChangeAvailable(LaneChangeSide.left), isNull);
      expect(TargetLaneFloor.forScene(controller.scene), isEmpty);
    },
  );
}
