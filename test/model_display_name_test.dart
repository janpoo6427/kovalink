import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/features/road_view/vehicle_info_details.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'telemetry_freshness_test.dart' show connect, send;
import 'vehicle_info_test.dart' show Rig;

Map<String, dynamic> fixture([String name = 'big_running']) =>
    jsonDecode(
          File(
            'test/fixtures/model_names_server/$name.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;
Map<String, dynamic> frame(int time, [Object? block]) => {
  'monotonicTimeNanos': time,
  'speedMps': 20,
  'engaged': true,
  'drivingModel': ?block,
};
Map<String, dynamic> verifiedBlock() => {
  'running': 'big',
  'displayName': 'KOVA test big model',
  'nameStatus': 'verified',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('exact 9083f3907 server fixtures parse verified and offroad models', () {
    for (final name in ['big_running', 'big_failed_local_running', 'offroad']) {
      final raw = fixture(name);
      final info = VehicleInfoSnapshot.fromJson(raw);
      expect(info.displayName, raw['models']['displayName']);
      expect(info.nameStatus, raw['models']['nameStatus']);
      for (final slot in ['local', 'big']) {
        final model = slot == 'local' ? info.localModel : info.bigModel;
        final expected = raw['models'][slot];
        expect(model.displayName, expected['displayName']);
        expect(model.nameStatus, expected['nameStatus']);
        expect(model.provenance?.toJson(), expected['provenance']);
        if (model.displayName != null) {
          expect(model.displayText, contains(model.displayName!));
          expect(model.displayText, contains(model.name!));
        }
      }
    }
  });
  test(
    'full support cache roundtrip retains labels provenance and timestamp',
    () {
      final saved = VehicleSupportSnapshot(
        featureIds: [],
        checkedAt: DateTime.utc(2026, 12, 2),
        identity: 'a' * 64,
        vehicleInfo: VehicleInfoSnapshot.fromJson(fixture()),
      );
      final restored = VehicleSupportSnapshot.fromJson(
        jsonDecode(jsonEncode(saved.toJson())),
      )!;
      expect(restored.toJson(), saved.toJson());
      expect(restored.checkedAt, saved.checkedAt);
      expect(
        restored.vehicleInfo!.hydrateNames(null).displayName,
        saved.vehicleInfo!.displayName,
      );
    },
  );
  test('legacy name is technical only and old cache remains accepted', () {
    final raw = fixture();
    for (final slot in ['local', 'big']) {
      final model = raw['models'][slot] as Map;
      model.remove('displayName');
      model.remove('nameStatus');
      model.remove('provenance');
    }
    raw['models'].remove('displayName');
    raw['models'].remove('nameStatus');
    final info = VehicleInfoSnapshot.fromJson(raw);
    expect(info.bigModel.displayName, isNull);
    expect(info.bigModel.nameStatus, 'unknown');
    expect(info.bigModel.displayText, '${info.bigModel.name} · 실행 중');
    expect(
      VehicleInfoSnapshot.fromJson(info.toJson()).bigModel.displayText,
      info.bigModel.displayText,
    );
  });
  test('unknown or empty human names never become filename-derived labels', () {
    for (final change in [
      {'nameStatus': 'unknown'},
      {'nameStatus': 'future'},
      {'nameStatus': null},
      {'displayName': ''},
      {'displayName': ' \n\t '},
      {'displayName': null},
    ]) {
      final raw = fixture();
      (raw['models']['big'] as Map).addAll(change);
      final info = VehicleInfoSnapshot.fromJson(raw);
      expect(info.bigModel.displayName, isNull);
      expect(info.bigModel.nameStatus, 'unknown');
      expect(info.displayName, isNull);
      expect(info.bigModel.provenance, isNotNull);
    }
  });
  test('unmapped hash retains provenance without claiming a human name', () {
    final raw = fixture();
    final big = raw['models']['big'] as Map;
    big.addAll(<String, dynamic>{'displayName': null, 'nameStatus': 'unknown'});
    big['provenance']['modelId'] = null;
    big['provenance']['evidence'] = null;
    final info = VehicleInfoSnapshot.fromJson(raw);
    expect(info.bigModel.displayName, isNull);
    expect(
      info.bigModel.provenance!.fields['sha256'],
      big['provenance']['sha256'],
    );
    expect(
      VehicleInfoSnapshot.fromJson(info.toJson()).bigModel.provenance!.toJson(),
      big['provenance'],
    );
  });
  test(
    'stale and conflicting model evidence suppresses new names and provenance',
    () {
      for (final mutation in <void Function(Map)>[
        (m) => m['modelV2Fresh'] = false,
        (m) => m['running'] = 'local',
        (m) => m['local']['state'] = 'running',
        (m) => m['running'] = 'none',
      ]) {
        final raw = fixture();
        mutation(raw['models']);
        final info = VehicleInfoSnapshot.fromJson(raw);
        expect(info.displayName, isNull);
        expect(info.localModel.displayName, isNull);
        expect(info.bigModel.displayName, isNull);
        expect(info.localModel.provenance, isNull);
        expect(info.bigModel.provenance, isNull);
        expect(VehicleInfoSnapshot.fromJson(info.toJson()).displayName, isNull);
      }
    },
  );
  test(
    'summary cannot override slot identity; absent technical identity blocks names',
    () {
      final raw = fixture();
      raw['models']['displayName'] = 'Contradiction';
      expect(VehicleInfoSnapshot.fromJson(raw).displayName, isNull);
      raw['models']['big']['name'] = null;
      final info = VehicleInfoSnapshot.fromJson(raw);
      expect(info.bigModel.displayName, isNull);
      expect(info.bigModel.provenance, isNull);
    },
  );
  test(
    'null response and null slot clear names rather than preserving cache',
    () {
      expect(VehicleInfoSnapshot.fromJson(null).displayName, isNull);
      final raw = fixture();
      raw['models']['big'] = null;
      expect(VehicleInfoSnapshot.fromJson(raw).bigModel.displayName, isNull);
    },
  );
  test('invalid optional API field types and provenance are rejected', () {
    for (final mutation in <void Function(Map)>[
      (m) => m['displayName'] = 42,
      (m) => m['nameStatus'] = true,
      (m) => m['displayName'] = 'a' * 161,
      (m) => m['provenance'] = [],
      (m) => m['provenance']['sha256'] = 'bad',
      (m) => m['provenance']['source'] = 1,
      (m) => m['provenance']['sourceSha256'] = 1,
      (m) => m['provenance']['modelId'] = [],
      (m) => m['provenance']['evidence']['title'] = {},
    ]) {
      final raw = fixture();
      mutation(raw['models']['big']);
      expect(() => VehicleInfoSnapshot.fromJson(raw), throwsFormatException);
    }
  });
  test(
    'connection cache replaces verified labels on unknown and null observations',
    () async {
      final rig = Rig();
      addTearDown(rig.dispose);
      rig.server.info = fixture();
      await rig.connect();
      expect(
        rig.cache.value!.vehicleInfo!.bigModel.displayName,
        'KOVA test big model',
      );
      final unknown = fixture('offroad');
      rig.params.disconnect();
      rig.server.info = unknown;
      await rig.connect();
      expect(rig.cache.value!.vehicleInfo!.bigModel.displayName, isNull);
      rig.params.disconnect();
      rig.server.info = null;
      await rig.connect();
      expect(rig.cache.value!.vehicleInfo!.displayName, isNull);
      expect(rig.cache.value!.vehicleInfo!.bigModel.provenance, isNull);
    },
  );
  test(
    'telemetry validated names survive geometry copies and never require provenance',
    () {
      final scene = RoadScene.fromJson(frame(1, verifiedBlock()));
      expect(
        scene.drivingModel!.displayText,
        '빅모델 · KOVA test big model · 실행 중',
      );
      expect(
        scene
            .withGeometry(plannedPath: [], laneLines: [], roadEdges: [])
            .drivingModel!
            .displayName,
        'KOVA test big model',
      );
      for (final block in [
        null,
        [],
        {'displayName': 'old'},
        {...verifiedBlock(), 'nameStatus': 'unknown'},
        {...verifiedBlock(), 'running': 'none'},
        {...verifiedBlock(), 'running': 'unknown'},
        {...verifiedBlock(), 'running': 5},
        {...verifiedBlock(), 'displayName': ' '},
        {...verifiedBlock(), 'displayName': 4},
        {...verifiedBlock(), 'nameStatus': []},
      ]) {
        final next = RoadScene.fromJson(frame(2, block));
        expect(next.drivingModel?.displayName, isNull);
        expect(next.speedMps, 20);
        expect(next.engaged, true);
      }
    },
  );
  test(
    'socket frames clear legacy null and malformed metadata; watchdog and disconnect clear',
    () async {
      final (controller, socket) = await connect();
      for (final block in [
        null,
        [],
        {...verifiedBlock(), 'nameStatus': 'unknown'},
      ]) {
        await send(controller, socket, frame(1, verifiedBlock()));
        expect(
          controller.scene.drivingModel!.displayName,
          'KOVA test big model',
        );
        await send(controller, socket, frame(2, block));
        expect(controller.scene.drivingModel?.displayName, isNull);
      }
      await send(controller, socket, {...frame(3), 'drivingModel': null});
      expect(controller.scene.drivingModel, isNull);
      await send(controller, socket, frame(4, verifiedBlock()));
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(controller.scene.drivingModel, isNull);
      await send(controller, socket, frame(5, verifiedBlock()));
      await socket.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(controller.scene.drivingModel, isNull);
    },
  );
  testWidgets(
    'existing model panel shows live name only from fresh connected telemetry',
    (t) async {
      Future<void> pump(
        RoadScene scene, {
        bool connected = true,
        bool demo = false,
        bool telemetryUnavailable = false,
      }) => t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ParkVehicleFeatures(
              connected: connected,
              demo: demo,
              telemetryUnavailable: telemetryUnavailable,
              runtimeScene: scene,
            ),
          ),
        ),
      );
      final scene = RoadScene.fromJson(frame(1, verifiedBlock()));
      await pump(scene);
      expect(find.byKey(const ValueKey('live-driving-model')), findsOneWidget);
      expect(find.byType(InkWell), findsOneWidget);
      await pump(scene, telemetryUnavailable: true);
      expect(find.byKey(const ValueKey('live-driving-model')), findsNothing);
      await pump(scene, connected: false);
      expect(find.byKey(const ValueKey('live-driving-model')), findsNothing);
      await pump(scene, demo: true);
      expect(find.byKey(const ValueKey('live-driving-model')), findsNothing);
      await pump(RoadScene.fromJson(frame(2)));
      expect(find.byKey(const ValueKey('live-driving-model')), findsNothing);
      await pump(RoadScene.unavailable);
      expect(find.byKey(const ValueKey('live-driving-model')), findsNothing);
    },
  );
  testWidgets(
    'details keep technical identity historical warning and expandable provenance',
    (t) async {
      final info = VehicleInfoSnapshot.fromJson(fixture());
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: VehicleInfoDetails(
                localModelText: info.localModel.displayText,
                bigModelText: info.bigModel.displayText,
                bigProvenanceText: info.bigModel.provenance!.detailsText,
              ),
            ),
          ),
        ),
      );
      expect(find.text(info.bigModel.displayText), findsOneWidget);
      expect(find.textContaining('마지막 연결 때'), findsOneWidget);
      await t.tap(find.text('빅모델 출처'));
      await t.pumpAndSettle();
      expect(find.text(info.bigModel.provenance!.detailsText), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  test(
    'production display labels remain independent of technical identities',
    () {
      for (final label in ['Fairy Tale Model', 'Cheddar Model']) {
        final raw = fixture();
        final technical = raw['models']['big']['name'];
        raw['models']['big']['displayName'] = label;
        raw['models']['displayName'] = label;
        final info = VehicleInfoSnapshot.fromJson(raw);
        expect(info.displayName, label);
        expect(info.bigModel.name, technical);
        expect(info.bigModel.displayText, '$label · $technical · 실행 중');
        final scene = RoadScene.fromJson(
          frame(1, {...verifiedBlock(), 'displayName': label}),
        );
        expect(scene.drivingModel!.displayName, label);
      }
      expect(
        VehicleInfoSnapshot.fromJson(fixture('offroad')).displayName,
        isNull,
      );
    },
  );
  testWidgets(
    'current vehicle card opens retained historical model provenance',
    (t) async {
      final info = VehicleInfoSnapshot.fromJson(fixture());
      final snapshot = VehicleSupportSnapshot(
        featureIds: [],
        checkedAt: DateTime.utc(2026, 12, 2),
        identity: 'a' * 64,
        vehicleInfo: info,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ParkVehicleFeatures(
              snapshot: snapshot,
              connected: true,
              runtimeScene: RoadScene.fromJson(frame(1, verifiedBlock())),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('live-driving-model')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('vehicle-support-chip')));
      await t.pumpAndSettle();
      final scroll = find
          .descendant(
            of: find.byKey(const ValueKey('vehicle-support-details')),
            matching: find.byType(Scrollable),
          )
          .first;
      await t.scrollUntilVisible(find.text('빅모델 출처'), 100, scrollable: scroll);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('빅모델 출처'));
      await t.pumpAndSettle();
      expect(find.text('빅모델 출처').hitTestable(), findsOneWidget);
      await t.tap(find.text('빅모델 출처'));
      await t.pumpAndSettle();
      expect(find.text(info.bigModel.provenance!.detailsText), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
