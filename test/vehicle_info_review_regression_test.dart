import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_support_controller.dart';
import 'vehicle_info_test.dart' show Rig, infoJson;

VehicleSupportSnapshot savedInfo(VehicleInfoSnapshot info) =>
    VehicleSupportSnapshot(
      featureIds: const [],
      checkedAt: DateTime.utc(2026, 12, 1),
      identity: 'a' * 64,
      vehicleInfo: info,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Unicode-heavy 64-feature cache round-trips after app restart',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'vehicle-info-review-',
      );
      addTearDown(() => root.delete(recursive: true));
      final store = FileVehicleSupportStore(() async => root);
      final info = VehicleInfoSnapshot.fromJson(
        infoJson(
          features: [
            for (var i = 0; i < 64; i++)
              {
                'id': 'feature$i',
                'name': '가' * 160,
                'state': 'supported',
                'reason': '한' * 1024,
              },
          ],
        ),
      );
      final original = savedInfo(info);
      final encoded = utf8.encode(jsonEncode(original.toJson()));
      expect(encoded.length, greaterThan(128 * 1024));
      expect(encoded.length, lessThan(1024 * 1024));
      await store.write(original.toJson());
      expect(
        await File('${root.path}/vehicle_support.json').length(),
        encoded.length,
      );
      final restarted = VehicleSupportController(
        store: FileVehicleSupportStore(() async => root),
      );
      addTearDown(restarted.dispose);
      await restarted.load();
      expect(restarted.storageError, isNull);
      expect(restarted.value?.toJson(), original.toJson());
      expect(restarted.value!.vehicleInfo!.supportedFeatures, hasLength(64));
    },
  );

  test(
    'oversized UTF-8 cache write preserves previous file and creates no temp',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'vehicle-info-review-',
      );
      addTearDown(() => root.delete(recursive: true));
      final store = FileVehicleSupportStore(() async => root);
      final original = savedInfo(
        VehicleInfoSnapshot.fromJson(infoJson()),
      ).toJson();
      await store.write(original);
      final file = File('${root.path}/vehicle_support.json');
      final before = await file.readAsBytes();
      final oversized = <String, Object?>{'padding': '한' * (400 * 1024)};
      expect(jsonEncode(oversized).length, lessThan(1024 * 1024));
      expect(
        utf8.encode(jsonEncode(oversized)).length,
        greaterThan(1024 * 1024),
      );
      await expectLater(store.write(oversized), throwsFormatException);
      expect(await file.readAsBytes(), before);
      expect(await File('${file.path}.tmp').exists(), isFalse);
      expect(await store.read(), original);
    },
  );

  test(
    'file cache read and write enforce the same inclusive 1 MiB boundary',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'vehicle-info-review-',
      );
      addTearDown(() => root.delete(recursive: true));
      final store = FileVehicleSupportStore(() async => root);
      const maxBytes = 1024 * 1024;
      final value = <String, Object?>{'padding': 'x' * (maxBytes - 14)};
      expect(utf8.encode(jsonEncode(value)), hasLength(maxBytes));
      await store.write(value);
      expect(await store.read(), value);
      final file = File('${root.path}/vehicle_support.json');
      await file.writeAsString(' ', mode: FileMode.append);
      await expectLater(store.read(), throwsFormatException);
    },
  );

  test(
    'disconnected-demo-disconnected invalidates held API response without poll retry',
    () async {
      final rig = Rig();
      addTearDown(rig.dispose);
      final held = Completer<void>();
      rig.server.holdInfo = held;
      await rig.connect();
      expect(rig.gateway.mode, GatewayMode.disconnected);
      expect(rig.server.infoGets, 1);
      rig.gateway.mode = GatewayMode.demo;
      rig.gateway.notifyListeners();
      rig.gateway.mode = GatewayMode.disconnected;
      rig.gateway.notifyListeners();
      held.complete();
      await rig.settle();
      expect(rig.cache.value, isNull);
      expect(rig.store.writes, 0);
      for (var i = 0; i < 3; i++) {
        await rig.params.refresh();
      }
      await rig.settle();
      expect(rig.server.infoGets, 1);
      expect(rig.store.writes, 0);
      await rig.connect();
      expect(rig.server.infoGets, 2);
      expect(rig.store.writes, 1);
      expect(rig.cache.value!.vehicleInfo!.selectedVehicleName, 'IONIQ 9');
    },
  );

  test(
    'demo round-trip rejects held legacy fallback as well as API data',
    () async {
      final rig = Rig();
      addTearDown(rig.dispose);
      final held = Completer<void>();
      rig.server.infoStatus = 501;
      rig.server.holdInfo = held;
      await rig.connect();
      rig.gateway.mode = GatewayMode.demo;
      rig.gateway.notifyListeners();
      rig.gateway.mode = GatewayMode.disconnected;
      rig.gateway.notifyListeners();
      held.complete();
      await rig.settle();
      await rig.params.refresh();
      await rig.settle();
      expect(rig.cache.value, isNull);
      expect(rig.store.writes, 0);
      expect(rig.server.infoGets, 1);
    },
  );

  for (final connected in [true, false]) {
    for (final failed in [false, true]) {
      testWidgets(
        'partial snapshot remains confirmed connected=$connected storageFailure=$failed',
        (tester) async {
          final snapshot = savedInfo(
            VehicleInfoSnapshot.fromJson(
              infoJson(
                features: [
                  {'id': 'supported', 'name': '확인된 기능', 'state': 'supported'},
                  {'id': 'unknown', 'name': '미확인 기능', 'state': 'unknown'},
                ],
              ),
            ),
          );
          expect(snapshot.fullyKnown, isFalse);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ParkVehicleFeatures(
                  snapshot: snapshot,
                  connected: connected,
                  storageError: failed ? '지원 정보를 저장하지 못했어요.' : null,
                ),
              ),
            ),
          );
          expect(find.text('차량 지원 기능(1)'), findsOneWidget);
          expect(find.text('콤마 연결 후 확인 · 아직 미확인'), findsNothing);
          expect(
            find.text(
              connected
                  ? '마지막 확인 정보'
                  : failed
                  ? '지원 정보 저장 실패'
                  : '마지막 연결 정보 저장됨',
            ),
            findsOneWidget,
          );
          await tester.tap(find.byKey(const ValueKey('vehicle-support-chip')));
          await tester.pumpAndSettle();
          final scrollable = find
              .descendant(
                of: find.byKey(const ValueKey('vehicle-support-details')),
                matching: find.byType(Scrollable),
              )
              .first;
          expect(
            find.text(
              failed ? '이번 앱 실행에서 확인한 정보 · 저장 실패' : '저장된 콤마 연결 정보 · 다음 연결 시 갱신',
            ),
            findsOneWidget,
          );
          await tester.scrollUntilVisible(
            find.textContaining('일부 또는 전체 지원 여부를 확인하지 못했습니다'),
            120,
            scrollable: scrollable,
          );
          expect(
            find.textContaining('일부 또는 전체 지원 여부를 확인하지 못했습니다'),
            findsOneWidget,
          );
          await tester.scrollUntilVisible(
            find.text('확인된 기능'),
            120,
            scrollable: scrollable,
          );
          expect(find.text('확인된 기능'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('미확인 기능'),
            120,
            scrollable: scrollable,
          );
          expect(find.text('미확인 기능'), findsOneWidget);
          if (!connected) {
            final offlineText = failed
                ? '콤마 미연결 · 앱을 종료하면 이 정보가 유지되지 않을 수 있습니다.'
                : '콤마 미연결 · 저장된 정보입니다.';
            await tester.scrollUntilVisible(
              find.text(offlineText),
              120,
              scrollable: scrollable,
            );
            expect(find.text(offlineText), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
