import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_support_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'vehicle_support_controller_test.dart'
    show HeldGateway, PinnedParams, pinA, pinB;

Map<String, Object?> infoJson({
  String local = 'running',
  String big = 'not_loaded',
  String? running,
  bool fresh = true,
  String source = 'auto_fingerprint',
  Object? features = const <Object?>[],
}) => {
  'schemaVersion': 1,
  'selectedVehicleName': 'IONIQ 9',
  'vehicleSource': source,
  'supportedFeatures': features,
  'models': {
    'running':
        running ??
        (local == 'running'
            ? 'local'
            : big == 'running'
            ? 'big'
            : 'none'),
    'modelV2Fresh': fresh,
    'local': {'state': local, 'name': 'actual-local'},
    'big': {'state': big, 'name': 'actual-big'},
  },
};

class InfoGateway extends HeldGateway {
  int infoGets = 0;
  int infoStatus = 200;
  Object? info = infoJson();
  bool failInfo = false;
  Completer<void>? holdInfo;
  @override
  Future<KovaHttpResponse> get(Uri uri, Duration timeout) async {
    if (uri.path != '/v1/vehicle-info') return super.get(uri, timeout);
    infoGets++;
    final response = KovaHttpResponse(infoStatus, jsonEncode(info));
    final hold = holdInfo;
    holdInfo = null;
    if (hold != null) await hold.future;
    if (failInfo) throw const SocketException('offline');
    return response;
  }
}

class Rig {
  Rig() {
    params = PinnedParams(server);
    link = CommaLink(settings: settings, tokens: MemoryCommaTokenStore());
    cache = VehicleSupportController(store: store);
    binding = VehicleSupportBinding(
      cache: cache,
      params: params,
      gateway: gateway,
      settings: settings,
      link: link,
    );
  }
  final server = InfoGateway();
  late final PinnedParams params;
  final gateway = GatewayController();
  final settings = SettingsController(store: MemorySettingsStore());
  final store = MemoryVehicleSupportStore();
  late final CommaLink link;
  late final VehicleSupportController cache;
  late final VehicleSupportBinding binding;
  Future<void> settle() async {
    await Future<void>.delayed(Duration.zero);
    await cache.persisted;
  }

  Future<void> connect() async {
    await params.connect('http://127.0.0.1:18082');
    await settle();
  }

  Future<void> reconnect() async {
    gateway.mode = GatewayMode.error;
    gateway.notifyListeners();
    gateway.mode = GatewayMode.live;
    gateway.notifyListeners();
    await settle();
  }

  void dispose() {
    binding.dispose();
    cache.dispose();
    params.dispose();
    gateway.dispose();
    link.dispose();
    settings.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('FINAL09:25 big live local loaded and local fallback big failed', () {
    final big = VehicleInfoSnapshot.fromJson(
      infoJson(local: 'loaded', big: 'running', running: 'big'),
    );
    expect(big.bigModel.displayText, 'actual-big · 실행 중');
    expect(big.localModel.displayText, 'actual-local · 로드됨 · 실행 아님');
    expect(big.vehicleSourceLabel, '자동 인식한 차량');
    final fallback = VehicleInfoSnapshot.fromJson(infoJson(big: 'failed'));
    expect(fallback.localModel.displayText, 'actual-local · 실행 중');
    expect(fallback.bigModel.displayText, '실행 실패');
    expect(fallback.bigModel.name, isNull);
    for (final info in [big, fallback]) {
      expect(
        VehicleInfoSnapshot.fromJson(info.toJson()).toJson(),
        info.toJson(),
      );
    }
  });

  test(
    'offroad last_route none not_loaded remains not running without freshness',
    () {
      final info = VehicleInfoSnapshot.fromJson(
        infoJson(
          local: 'not_loaded',
          big: 'not_loaded',
          running: 'none',
          fresh: false,
          source: 'last_route',
        ),
      );
      expect(info.localModel.displayText, '미실행');
      expect(info.bigModel.displayText, '미실행');
      expect(info.vehicleSourceLabel, '마지막 주행에서 인식한 차량');
      expect(
        VehicleInfoSnapshot.fromJson(info.toJson()).toJson(),
        info.toJson(),
      );
    },
  );

  test('conflicting or stale runtime never claims a current model name', () {
    for (final raw in [
      infoJson(fresh: false),
      infoJson(local: 'running', big: 'running', running: 'big'),
      infoJson(running: 'none'),
      infoJson(local: 'loaded', running: 'local'),
      infoJson(local: 'loaded', big: 'running', running: 'local'),
    ]) {
      final info = VehicleInfoSnapshot.fromJson(raw);
      expect(info.localModel.state, VehicleModelState.unknown);
      expect(info.localModel.name, isNull);
      expect(info.bigModel.state, isNot(VehicleModelState.running));
      expect(info.bigModel.name, isNull);
      final restored = VehicleInfoSnapshot.fromJson(info.toJson());
      expect(restored.localModel.state, VehicleModelState.unknown);
      expect(restored.bigModel.state, isNot(VehicleModelState.running));
    }
    final staleLoaded = VehicleInfoSnapshot.fromJson(
      infoJson(local: 'loaded', big: 'running', running: 'big', fresh: false),
    );
    expect(staleLoaded.localModel.displayText, 'actual-local · 로드됨 · 실행 아님');
    expect(staleLoaded.bigModel.displayText, '확인 안 됨');
    expect(
      VehicleInfoSnapshot.fromJson(staleLoaded.toJson()).toJson(),
      staleLoaded.toJson(),
    );
    final missing = VehicleInfoSnapshot.fromJson({
      'schemaVersion': 1,
      'localModelFile': 'selected.onnx',
    });
    expect(missing.localModel.name, isNull);
    expect(missing.localModel.displayText, '확인 안 됨');
    expect(missing.supportedFeatures, isNull);
    expect(VehicleInfoSnapshot.fromJson(infoJson()).supportedFeatures, isEmpty);
    for (final entry in {
      'loading': '로딩 중 · 실행 아님',
      'failed': '실행 실패',
      'not_detected': '감지 안 됨',
      'not_built': '빌드 안 됨',
      'not_loaded': '미실행',
      'unknown': '확인 안 됨',
      'future': '확인 안 됨',
    }.entries) {
      final info = VehicleInfoSnapshot.fromJson(infoJson(big: entry.key));
      expect(info.bigModel.displayText, entry.value);
      expect(info.bigModel.name, isNull);
    }
  });

  test(
    'only supported entries count; all states and reasons survive cache',
    () {
      final info = VehicleInfoSnapshot.fromJson(
        infoJson(
          features: [
            {'id': 'someSetting', 'state': 'supported', 'reason': null},
            {
              'id': 'other',
              'state': 'unsupported',
              'reason': 'not on this car',
              'guide': {'ko': '조건 안내', 'en': 'Condition guide'},
            },
            {
              'id': 'unconfirmed',
              'state': 'unknown',
              'reason': 'no fingerprint',
            },
          ],
        ),
      );
      final saved = VehicleSupportSnapshot(
        featureIds: [],
        checkedAt: DateTime(2026),
        identity: pinA,
        fullyKnown: info.fullyKnown,
        vehicleInfo: info,
      );
      expect(saved.features, ['some Setting']);
      expect(saved.fullyKnown, isFalse);
      final restored = VehicleSupportSnapshot.fromJson(saved.toJson())!;
      expect(restored.features, ['some Setting']);
      expect(restored.vehicleInfo!.supportedFeatures, hasLength(3));
      expect(
        restored.vehicleInfo!.supportedFeatures![1].reason,
        'not on this car',
      );
      expect(
        restored.vehicleInfo!.supportedFeatures![1].guide!.resolve(),
        '조건 안내',
      );
      expect(
        restored.vehicleInfo!.supportedFeatures![1].guide!.resolve(
          preferred: ['en'],
        ),
        'Condition guide',
      );
      expect(restored.toJson(), saved.toJson());
      expect(info.hydrateNames(null).supportedFeatures![1].guide!.values, {
        'ko': '조건 안내',
        'en': 'Condition guide',
      });
      final none = VehicleInfoSnapshot.fromJson(
        infoJson(
          features: [
            {'id': 'other', 'state': 'unsupported', 'reason': null},
          ],
        ),
      );
      expect(none.fullyKnown, isTrue);
    },
  );

  test('feature guides are bounded sanitized bilingual optional metadata', () {
    VehicleInfoSnapshot parse(Object? guide) => VehicleInfoSnapshot.fromJson(
      infoJson(
        features: [
          {'id': 'test.guide', 'state': 'unknown', 'guide': guide},
        ],
      ),
    );
    expect(parse(null).supportedFeatures!.single.guide, isNull);
    final guide = parse({
      'ko': ' 안내\n문 ',
      'en': 'Guide',
      'token': 'not-cached',
    });
    expect(guide.supportedFeatures!.single.guide!.resolve(), '안내문');
    expect(jsonEncode(guide.toJson()), isNot(contains('not-cached')));
    for (final invalid in [
      'plain text',
      {'ko': 12},
      {'en': 'x' * 8193},
    ]) {
      expect(() => parse(invalid), throwsFormatException);
    }
  });

  test(
    'missing feature name resolves actual catalog title before persistence',
    () async {
      final rig = Rig();
      addTearDown(rig.dispose);
      final setting = (rig.server.response['settings'] as List).first as Map;
      final id = setting['key'] ?? setting['id'];
      expect(id, isA<String>());
      setting['title'] = {'ko': '실제 카탈로그 제목', 'en': 'Catalog title'};
      rig.server.info = infoJson(
        features: [
          {'id': id, 'state': 'supported', 'reason': null},
          {'id': 'noCatalogTitle', 'state': 'supported', 'reason': null},
          {
            'id': 'serverName',
            'state': 'supported',
            'reason': null,
            'name': '서버 이름',
          },
        ],
      );
      await rig.connect();
      expect(rig.cache.value!.features, [
        '실제 카탈로그 제목',
        'no Catalog Title',
        '서버 이름',
      ]);
      final offline = VehicleSupportController(store: rig.store);
      addTearDown(offline.dispose);
      await offline.load();
      expect(offline.value!.features, rig.cache.value!.features);
    },
  );

  test(
    'bounded schema and sanitization fail closed; only whitelisted data persists',
    () {
      for (final invalid in [
        {},
        {'schemaVersion': 2},
        {'schemaVersion': 1.0},
        {...infoJson(), 'selectedVehicleName': 'x' * 161},
        infoJson(features: List.filled(65, {})),
        infoJson(
          features: [
            {'id': 'bad/id', 'name': 'N'},
          ],
        ),
        infoJson(
          features: [
            {'id': 'ok', 'name': 'N'},
            {'id': 'ok', 'name': 'N'},
          ],
        ),
        {...infoJson(), 'models': []},
      ]) {
        expect(
          () => VehicleInfoSnapshot.fromJson(invalid),
          throwsFormatException,
        );
      }
      final safe = VehicleInfoSnapshot.fromJson({
        ...infoJson(
          features: [
            {
              'id': 'custom',
              'name': '차선 변경',
              'state': 'supported',
              'reason': null,
            },
          ],
        ),
        'selectedVehicleName': ' IONIQ\n9 ',
        'token': 'do-not-store',
      });
      expect(safe.selectedVehicleName, 'IONIQ9');
      expect(jsonEncode(safe.toJson()), isNot(contains('do-not-store')));
      final snapshot = VehicleSupportSnapshot(
        featureIds: [],
        checkedAt: DateTime(2026),
        identity: pinA,
        vehicleInfo: safe,
      );
      final restored = VehicleSupportSnapshot.fromJson(snapshot.toJson())!;
      expect(restored.features, ['차선 변경']);
      expect(restored.vehicleInfo!.localModel.name, 'actual-local');
      final legacy = VehicleSupportSnapshot(
        featureIds: ['blindSpotMonitor'],
        checkedAt: DateTime(2020),
        identity: pinA,
      );
      expect(
        VehicleSupportSnapshot.fromJson(legacy.toJson())!.vehicleInfo,
        isNull,
      );
      expect(
        VehicleSupportSnapshot.fromJson({
          ...snapshot.toJson(),
          'vehicleInfo': {'schemaVersion': 99},
        }),
        isNull,
      );
    },
  );

  test(
    'HTTP 404/501 alone are legacy; errors and malformed responses fail closed',
    () async {
      final server = InfoGateway();
      final client = KovaParamsClient(
        Uri.parse('http://127.0.0.1:18082'),
        transport: server,
      );
      for (final code in [404, 501]) {
        server.infoStatus = code;
        expect(await client.fetchVehicleInfo(), isNull);
      }
      for (final code in [401, 403, 500]) {
        server.infoStatus = code;
        await expectLater(
          client.fetchVehicleInfo(),
          throwsA(isA<KovaParamsException>()),
        );
      }
      server.infoStatus = 200;
      server.info = {'schemaVersion': 99};
      await expectLater(
        client.fetchVehicleInfo(),
        throwsA(isA<KovaParamsException>()),
      );
    },
  );

  test(
    'once per connection, not settings polls; offline reload and unknown clears old runtime',
    () async {
      final rig = Rig();
      addTearDown(rig.dispose);
      await rig.connect();
      expect(rig.server.infoGets, 1);
      expect(rig.store.writes, 1);
      expect(rig.cache.value!.vehicleInfo!.selectedVehicleName, 'IONIQ 9');
      for (var i = 0; i < 3; i++) {
        await rig.params.refresh();
      }
      await rig.settle();
      expect(rig.server.infoGets, 1);
      rig.gateway.mode = GatewayMode.live;
      rig.gateway.notifyListeners();
      await rig.settle();
      expect(rig.server.infoGets, 1);
      rig.server.info = null;
      await rig.reconnect();
      expect(rig.server.infoGets, 2);
      expect(rig.store.writes, 2);
      expect(rig.cache.value!.vehicleInfo!.localModel.name, isNull);
      expect(rig.cache.value!.vehicleInfo!.selectedVehicleName, isNull);
      expect(rig.cache.value!.features, isEmpty);
      expect(rig.cache.value!.fullyKnown, isFalse);
      final offline = VehicleSupportController(store: rig.store);
      addTearDown(offline.dispose);
      await offline.load();
      expect(
        offline.value!.vehicleInfo!.localModel.state,
        VehicleModelState.unknown,
      );
      expect(offline.value!.fullyKnown, isFalse);
    },
  );

  test(
    'v1 cache migrates to authoritative unknown API cache without old ids',
    () async {
      final rig = Rig();
      addTearDown(rig.dispose);
      rig.store.data = VehicleSupportSnapshot(
        featureIds: ['blindSpotMonitor'],
        checkedAt: DateTime(2020),
        identity: pinA,
      ).toJson();
      await rig.cache.load();
      expect(rig.cache.value!.features, hasLength(1));
      rig.server.info = null;
      await rig.connect();
      expect(rig.cache.value!.features, isEmpty);
      expect(rig.cache.value!.fullyKnown, isFalse);
      expect((rig.store.data as Map)['version'], 2);
      final restored = VehicleSupportSnapshot.fromJson(rig.store.data)!;
      expect(restored.featureIds, isEmpty);
      expect(restored.vehicleInfo!.selectedVehicleName, isNull);
      expect(restored.vehicleInfo!.localModel.displayText, '확인 안 됨');
    },
  );

  test(
    'network/malformed failure retains dated last observation, no poll retry; old gateway keeps last dated API observation',
    () async {
      final rig = Rig();
      addTearDown(rig.dispose);
      await rig.connect();
      final old = rig.cache.value;
      rig.server.failInfo = true;
      await rig.connect();
      expect(rig.cache.value, same(old));
      await rig.params.refresh();
      await rig.settle();
      expect(rig.server.infoGets, 2);
      rig.server.failInfo = false;
      rig.server.info = {'schemaVersion': 42};
      await rig.connect();
      expect(rig.cache.value, same(old));
      rig.server.infoStatus = 501;
      await rig.connect();
      expect(rig.cache.value, same(old));
    },
  );

  test(
    'pin switch including A-B-A rejects late callback; reconnect rejects older response',
    () async {
      final rig = Rig();
      addTearDown(rig.dispose);
      final held = Completer<void>();
      rig.server.holdInfo = held;
      await rig.connect();
      await rig.settings.update(
        (s) => s.copyWith(
          registeredComma: RegisteredComma(
            pin: GatewayPin.fromHex(pinB)!,
            host: '192.168.1.9',
          ),
        ),
      );
      await rig.settings.update(
        (s) => s.copyWith(
          registeredComma: RegisteredComma(
            pin: GatewayPin.fromHex(pinA)!,
            host: '192.168.1.8',
          ),
        ),
      );
      held.complete();
      await rig.settle();
      expect(rig.cache.value, isNull);
      final older = Completer<void>();
      rig.server.holdInfo = older;
      await rig.connect();
      rig.server.info = infoJson(local: 'not_loaded');
      await rig.connect();
      older.complete();
      await rig.settle();
      expect(
        rig.cache.value!.vehicleInfo!.localModel.state,
        VehicleModelState.notRunning,
      );
      expect(rig.store.writes, 1);
    },
  );

  test('demo and disposal cannot persist an in-flight API response', () async {
    final rig = Rig();
    final held = Completer<void>();
    rig.server.holdInfo = held;
    await rig.connect();
    rig.gateway.mode = GatewayMode.demo;
    rig.gateway.notifyListeners();
    held.complete();
    await rig.settle();
    expect(rig.store.writes, 0);
    rig.gateway.mode = GatewayMode.error;
    rig.gateway.notifyListeners();
    final held2 = Completer<void>();
    rig.server.holdInfo = held2;
    await rig.connect();
    rig.dispose();
    held2.complete();
    await Future<void>.delayed(Duration.zero);
    expect(rig.store.writes, 0);
  });
}
