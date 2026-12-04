import 'package:kovalink/src/network/comma_registry.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_support_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'support/fake_kova_gateway.dart';

final pinA = 'a' * 64;
final pinB = 'b' * 64;

Map<String, dynamic> supportJson([String state = 'met']) {
  final raw = FakeKovaGateway().document();
  (raw['settings'] as List).first['dependencies'] = [
    for (final id in vehicleSupportNames.keys)
      {
        'condition': id,
        'state': state,
        'title': {'ko': id},
      },
  ];
  return raw;
}

KovaParamsDocument doc([String state = 'met']) =>
    KovaParamsDocument.fromJson(supportJson(state));

VehicleInfoSnapshot supportInfo([String state = 'supported']) =>
    VehicleInfoSnapshot.fromJson({
      'schemaVersion': 1,
      'supportedFeatures': [
        for (final entry in vehicleSupportNames.entries)
          {'id': entry.key, 'name': entry.value, 'state': state},
      ],
    });

class DeferredStore extends MemoryVehicleSupportStore {
  final ready = Completer<Object?>();
  @override
  Future<Object?> read() => ready.future;
}

class FailedStore extends MemoryVehicleSupportStore {
  @override
  Future<Object?> read() async => throw const FileSystemException('read');
  @override
  Future<void> write(Map<String, Object?> value) async =>
      throw const FileSystemException('write');
}

class PinnedParams extends KovaParamsController {
  PinnedParams(FakeKovaGateway server)
    : super(
        clientFactory: (endpoint, error) => KovaParamsClient.tryCreate(
          endpoint,
          transport: server,
          onError: error,
        ),
        pollInterval: null,
      );
  String pin = pinA;
  @override
  String get connectionIdentity => pin;
}

class HeldGateway extends FakeKovaGateway {
  Map<String, dynamic> response = supportJson();
  Completer<void>? holdRead;
  @override
  Future<KovaHttpResponse> get(Uri uri, Duration timeout) async {
    if (uri.path != '/v1/kova-params') return super.get(uri, timeout);
    gets++;
    final body = jsonEncode(response);
    final wait = holdRead;
    holdRead = null;
    if (wait != null) await wait.future;
    return KovaHttpResponse(200, body);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'settings never establish support, while API observations persist once per epoch',
    () async {
      final store = MemoryVehicleSupportStore();
      final cache = VehicleSupportController(store: store)
        ..selectIdentity(pinA);
      addTearDown(cache.dispose);
      for (final state in [
        'met',
        'unmet',
        'pendingRestart',
        'unsupported',
        'unknown',
      ]) {
        cache.observe(identity: pinA, epoch: 1, document: doc(state));
        expect(cache.value, isNull);
        expect(extractVehicleSupport(doc(state)).fullyKnown, isFalse);
      }
      cache.observeVehicleInfo(identity: pinA, epoch: 1, info: supportInfo());
      expect(cache.value!.features, hasLength(4));
      cache.observeVehicleInfo(
        identity: pinA,
        epoch: 1,
        info: supportInfo('unsupported'),
      );
      expect(cache.value!.features, hasLength(4));
      await cache.persisted;
      expect(store.writes, 1);
      final offline = VehicleSupportController(store: store);
      addTearDown(offline.dispose);
      await offline.load();
      expect(offline.value!.features, hasLength(4));
      cache.observeVehicleInfo(
        identity: pinA,
        epoch: 2,
        info: supportInfo('unsupported'),
      );
      expect(cache.value!.features, isEmpty);
      await cache.persisted;
      expect(store.writes, 2);
      expect(VehicleSupportSnapshot.fromJson(store.data)!.identity, pinA);
    },
  );

  test(
    'legacy settings preserve previous dated snapshot without consuming epoch',
    () async {
      final cache = VehicleSupportController(store: MemoryVehicleSupportStore())
        ..selectIdentity(pinA);
      addTearDown(cache.dispose);
      cache.observeVehicleInfo(identity: pinA, epoch: 1, info: supportInfo());
      final before = cache.value;
      for (final state in ['met', 'unsupported', 'futureState']) {
        cache.observe(identity: pinA, epoch: 2, document: doc(state));
        expect(cache.value, same(before));
      }
      cache.observeVehicleInfo(
        identity: pinA,
        epoch: 2,
        info: supportInfo('unknown'),
      );
      expect(cache.value, isNot(same(before)));
      expect(cache.value!.fullyKnown, isFalse);
    },
  );

  test(
    'demo and old identity cannot write; corrupt cache and storage failure are safe',
    () async {
      final store = MemoryVehicleSupportStore({'version': 42});
      final cache = VehicleSupportController(store: store)
        ..selectIdentity(pinA);
      addTearDown(cache.dispose);
      await cache.load();
      expect(cache.storageError, isNotNull);
      cache.observe(identity: pinA, epoch: 1, document: doc(), demo: true);
      expect(cache.value, isNull);
      cache.observeVehicleInfo(identity: pinA, epoch: 1, info: supportInfo());
      cache.selectIdentity(pinB);
      expect(cache.value, isNull);
      cache.observeVehicleInfo(identity: pinA, epoch: 2, info: supportInfo());
      expect(cache.value, isNull);
      cache.observeVehicleInfo(identity: pinB, epoch: 2, info: supportInfo());
      await cache.persisted;
      expect(store.writes, 2);
      expect((store.data as Map)['identity'], pinB);
      final failed = VehicleSupportController(store: FailedStore())
        ..selectIdentity(pinA);
      addTearDown(failed.dispose);
      var notifications = 0;
      failed.addListener(() => notifications++);
      await failed.load();
      expect(notifications, 1);
      expect(failed.storageError, isNotNull);
      failed.observeVehicleInfo(identity: pinA, epoch: 1, info: supportInfo());
      await failed.persisted;
      expect(failed.value!.features, hasLength(4));
      expect(failed.storageError, isNotNull);
    },
  );

  test(
    'load race cannot overwrite live evidence or selected pin and dispose is safe',
    () async {
      final old = VehicleSupportSnapshot(
        featureIds: [],
        checkedAt: DateTime(2020),
        identity: pinA,
      ).toJson();
      final store = DeferredStore();
      final cache = VehicleSupportController(store: store)
        ..selectIdentity(pinA);
      final loading = cache.load();
      cache.observeVehicleInfo(identity: pinA, epoch: 1, info: supportInfo());
      store.ready.complete(old);
      await loading;
      expect(cache.value!.features, hasLength(4));
      cache.dispose();
      final store2 = DeferredStore();
      final cache2 = VehicleSupportController(store: store2);
      final loading2 = cache2.load();
      cache2.selectIdentity(pinB);
      store2.ready.complete(old);
      await loading2;
      expect(cache2.value, isNull);
      cache2.dispose();
      final store3 = DeferredStore();
      final cache3 = VehicleSupportController(store: store3);
      final loading3 = cache3.load();
      cache3.dispose();
      store3.ready.complete(old);
      await loading3;
    },
  );

  test(
    'legacy gateway cannot synthesize a support cache through connection or polling',
    () async {
      final server = HeldGateway();
      final params = PinnedParams(server);
      final gateway = GatewayController();
      final settings = SettingsController(store: MemorySettingsStore());
      final link = CommaLink(
        settings: settings,
        tokens: MemoryCommaTokenStore(),
      );
      final store = MemoryVehicleSupportStore();
      final cache = VehicleSupportController(store: store);
      final binding = VehicleSupportBinding(
        cache: cache,
        params: params,
        gateway: gateway,
        settings: settings,
        link: link,
      );
      addTearDown(() {
        binding.dispose();
        cache.dispose();
        params.dispose();
        gateway.dispose();
        link.dispose();
        settings.dispose();
      });
      await params.connect('http://127.0.0.1:18082');
      await Future<void>.delayed(Duration.zero);
      await cache.persisted;
      expect(cache.value, isNull);
      expect(store.writes, 0);
      await params.refresh();
      gateway.mode = GatewayMode.live;
      gateway.notifyListeners();
      await Future<void>.delayed(Duration.zero);
      expect(cache.value, isNull);
      expect(store.writes, 0);
      gateway.mode = GatewayMode.error;
      gateway.notifyListeners();
      server.response = supportJson('unsupported');
      gateway.mode = GatewayMode.live;
      gateway.notifyListeners();
      await Future<void>.delayed(Duration.zero);
      await cache.persisted;
      expect(cache.value, isNull);
      expect(store.writes, 0);
    },
  );

  test(
    "older read cannot replace newer document even when it finishes last",
    () async {
      final server = HeldGateway();
      final params = PinnedParams(server);
      addTearDown(params.dispose);
      await params.connect("http://127.0.0.1:18082");
      final late = Completer<void>();
      server.holdRead = late;
      final old = params.refresh();
      server.response = supportJson("unsupported");
      await params.refresh();
      final sequence = params.documentReadSequence;
      late.complete();
      await old;
      expect(params.documentReadSequence, sequence);
      expect(extractVehicleSupport(params.document).featureIds, isEmpty);
    },
  );

  test("un-pinned settings cannot identify a comma by address", () async {
    final server = HeldGateway();
    final params = KovaParamsController(
      clientFactory: (endpoint, error) => KovaParamsClient.tryCreate(
        endpoint,
        transport: server,
        onError: error,
      ),
      pollInterval: null,
    );
    addTearDown(params.dispose);
    await params.connect("http://127.0.0.1:18082");
    expect(params.connectionIdentity, isNull);
    final cache = VehicleSupportController(store: MemoryVehicleSupportStore())
      ..selectIdentity(pinA);
    addTearDown(cache.dispose);
    cache.observeSettings(params);
    expect(cache.value, isNull);
  });

  testWidgets("app loads cached support offline with memory store", (
    tester,
  ) async {
    final store = MemoryVehicleSupportStore(
      VehicleSupportSnapshot(
        featureIds: ["blindSpotMonitor"],
        checkedAt: DateTime(2026, 12, 1),
        identity: pinA,
      ).toJson(),
    );
    await tester.pumpWidget(
      KovaLinkApp(
        settingsStore: MemorySettingsStore({
          "autoConnect": false,
          "demoMode": false,
        }),
        vehicleSupportStore: store,
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(find.text("차량 지원 기능(1)"), findsOneWidget);
    expect(store.writes, 0);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  test("binding unknown reconnect retries and demo cannot save", () async {
    final server = HeldGateway();
    final params = PinnedParams(server);
    final gateway = GatewayController();
    final settings = SettingsController(store: MemorySettingsStore());
    final link = CommaLink(settings: settings, tokens: MemoryCommaTokenStore());
    final store = MemoryVehicleSupportStore();
    final cache = VehicleSupportController(store: store);
    final binding = VehicleSupportBinding(
      cache: cache,
      params: params,
      gateway: gateway,
      settings: settings,
      link: link,
    );
    addTearDown(() {
      binding.dispose();
      cache.dispose();
      params.dispose();
      gateway.dispose();
      link.dispose();
      settings.dispose();
    });
    gateway.mode = GatewayMode.demo;
    gateway.notifyListeners();
    await params.connect("http://127.0.0.1:18082");
    expect(cache.value, isNull);
    gateway.mode = GatewayMode.live;
    gateway.notifyListeners();
    await Future<void>.delayed(Duration.zero);
    await cache.persisted;
    expect(store.writes, 0);
    gateway.mode = GatewayMode.error;
    gateway.notifyListeners();
    server.response = supportJson("unknown");
    gateway.mode = GatewayMode.live;
    gateway.notifyListeners();
    await Future<void>.delayed(Duration.zero);
    await cache.persisted;
    expect(store.writes, 0);
    server.response = supportJson("unsupported");
    await params.refresh();
    await cache.persisted;
    expect(store.writes, 0);
    expect(cache.value, isNull);
    await params.refresh();
    await cache.persisted;
    expect(store.writes, 0);
  });

  test(
    'file store persists sanitized IDs without secrets or document',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'vehicle-support-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final store = FileVehicleSupportStore(() async => root);
      final cache = VehicleSupportController(store: store)
        ..selectIdentity(pinA);
      addTearDown(cache.dispose);
      cache.observeVehicleInfo(identity: pinA, epoch: 1, info: supportInfo());
      await cache.persisted;
      final raw = await store.read() as Map;
      expect(raw.keys.toSet(), {
        'version',
        'featureIds',
        'checkedAt',
        'identity',
        'fullyKnown',
        'vehicleInfo',
      });
      expect(VehicleSupportSnapshot.fromJson(raw)!.features, hasLength(4));
    },
  );
}
