import 'package:kovalink/src/network/gateway_session.dart';
import 'dart:convert';
import 'package:kovalink/src/services/native_bev_frame.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/services/bev_feed.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/features/road_view/bev_drive_view.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/road_display_controller.dart';
import 'camera_vpn_offroad_test.dart' show CheckedLink;
import 'support/fake_wifi_gateway.dart';
import 'gateway_bev_mapping_test.dart' show Feed, wire;

class NativeGatewayFixture extends Feed {
  GatewaySession? owner;
  @override
  GatewaySession? get connectedSession => owner;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('kovalink/bev');
  const events = MethodChannel('kovalink/bev/status');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late SettingsController settings;
  late CheckedLink link;
  late BevFeed bev;
  late NativeGatewayFixture gateway;
  final pin = fixturePin(pinDeviceA);
  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'isAvailable' ? true : null;
    });
    messenger.setMockMethodCallHandler(events, (call) async {
      calls.add(call);
      return null;
    });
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
    bev = BevFeed();
    gateway = NativeGatewayFixture()..frame(wire());
    gateway.connectedEndpoint = 'wss://100.90.80.70:8083/v1/telemetry';
  });
  tearDown(() async {
    bev.dispose();
    link.dispose();
    settings.dispose();
    gateway.dispose();
    await Future<void>.delayed(Duration.zero);
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(events, null);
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
    gateway.owner = link.session;
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);
  void sync({bool active = true}) =>
      bev.sync(gateway: gateway, link: link, active: active);
  Future<void> event(Map<String, Object?> state) async {
    await messenger.handlePlatformMessage(
      'kovalink/bev/status',
      const StandardMethodCodec().encodeSuccessEnvelope(state),
      (_) {},
    );
    await flush();
  }

  test(
    'gateway adapter keeps missing distinct and flips left coordinate once',
    () {
      final j = wire()
        ..remove('doorOpen')
        ..remove('brakeActive')
        ..remove('rightBlinker')
        ..remove('engaged');
      final scene = RoadScene.fromJson(j);
      final out = nativeBevFrame(scene);
      final ego = out['ego']! as Map;
      expect(ego.containsKey('set'), isFalse);
      expect(ego.containsKey('eng'), isFalse);
      expect(ego.containsKey('brk'), isFalse);
      expect(ego.containsKey('br'), isFalse);
      expect(ego['bl'], 0);
      expect(ego['str'], -2.5);
      final lanes = out['lanes']! as List;
      expect((lanes[0] as Map)['c'], 0.0);
      expect((lanes[1] as Map)['c'], 1.0);
      expect(out.containsKey('gatewayDoor'), isFalse);
      expect(out.containsKey('can'), isFalse);
      expect((out['path']! as List)[1], [12.0, -0.2]);
      expect((out['missing']! as String), contains('문'));
      expect(
        scene
            .withGeometry(plannedPath: [], laneLines: [], roadEdges: [])
            .setSpeedKnown,
        isFalse,
      );
    },
  );
  test(
    'only same verified gateway scene crosses native channel, stale clears it',
    () async {
      await bev.load();
      await open();
      sync();
      await flush();
      final frames = calls.where(
        (c) => c.method == 'setFrame' && c.arguments is String,
      );
      expect(frames, isNotEmpty);
      final frame = jsonDecode(frames.last.arguments as String) as Map;
      expect(frame['gateway'], true);
      expect(frame.containsKey('can'), false);
      expect(frame['gatewayDoor'], 1);
      gateway.owner = null;
      sync();
      await flush();
      expect(calls.lastWhere((c) => c.method == 'setFrame').arguments, isNull);
      gateway.owner = link.session;
      gateway.connectedEndpoint = 'wss://100.90.80.71:8083/v1/telemetry';
      sync();
      await flush();
      expect(calls.lastWhere((c) => c.method == 'setFrame').arguments, isNull);
      gateway.connectedEndpoint = 'wss://100.90.80.70:8083/v1/telemetry';
      gateway.frame(wire());
      sync();
      await flush();
      gateway.lost();
      sync();
      await flush();
      expect(calls.lastWhere((c) => c.method == 'setFrame').arguments, isNull);
      expect(calls.lastWhere((c) => c.method == 'setGuide').arguments, isNull);
    },
  );
  test(
    'optional vehicle fields clear on the next live frame and lifecycle',
    () async {
      await bev.load();
      await open();
      gateway.frame(
        wire()
          ..['latActive'] = true
          ..['longActive'] = false
          ..['aEgo'] = -1.5
          ..['gasPressed'] = false
          ..['engaged'] = false,
      );
      sync();
      await flush();
      Map lastEgo() =>
          (jsonDecode(
                    calls
                            .lastWhere(
                              (c) =>
                                  c.method == 'setFrame' &&
                                  c.arguments is String,
                            )
                            .arguments
                        as String,
                  )
                  as Map)['ego']
              as Map;
      expect(lastEgo()['lat'], true);
      expect(lastEgo()['lon'], false);
      expect(lastEgo()['acc'], -1.5);
      expect(lastEgo()['gas'], false);
      expect(lastEgo()['eng'], 0);
      gateway.frame(wire());
      sync();
      await flush();
      for (final key in ['lat', 'lon', 'acc', 'gas']) {
        expect(lastEgo().containsKey(key), false);
      }
      sync(active: false);
      await flush();
      // Peer reset clears native Frame/guide; lifecycle does not send setFrame.
      expect(
        calls.lastWhere((c) => c.method == 'setGatewayPeer').arguments,
        isNull,
      );
      expect(calls.lastWhere((c) => c.method == 'setGuide').arguments, isNull);
    },
  );
  test(
    'no selected verified link means no receiver even with live gateway flag',
    () async {
      await bev.load();
      sync();
      await flush();
      expect(bev.phase, BevPhase.unbound);
      expect(calls.where((c) => c.method == 'listen'), isEmpty);
      expect(
        calls.where((c) => c.method == 'setGatewayPeer' && c.arguments != null),
        isEmpty,
      );
    },
  );
  test(
    'load after initial sync binds verified selected literal peer, no vision',
    () async {
      await open();
      sync();
      await flush();
      await bev.load();
      sync();
      await flush();
      expect(bev.peer, '100.90.80.70');
      expect(
        calls.any(
          (c) => c.method == 'setGatewayPeer' && c.arguments == bev.peer,
        ),
        isTrue,
      );
      expect(calls.any((c) => c.method == 'listen'), isTrue);
      expect(calls.any((c) => c.method == 'setRecognize'), isFalse);
      await event({'live': true, 'peer': '100.90.80.71'});
      expect(bev.phase, BevPhase.waiting);
      await event({'live': true, 'peer': '100.90.80.70', 'park': false});
      expect(bev.phase, BevPhase.live);
      await event({'live': false, 'peer': '100.90.80.70'});
      expect(bev.phase, BevPhase.stale);
      expect(calls.lastWhere((c) => c.method == 'setGuide').arguments, isNull);
      await event({'live': false, 'error': 'bad B1'});
      expect(bev.phase, BevPhase.incompatible);
    },
  );
  test(
    'background, replacement and logout cancel receiver and clear guide',
    () async {
      await bev.load();
      await open();
      sync();
      await flush();
      await event({'live': true, 'peer': '100.90.80.70'});
      sync(active: false);
      await flush();
      expect(bev.peer, isNull);
      expect(calls.any((c) => c.method == 'cancel'), isTrue);
      expect(
        calls.lastWhere((c) => c.method == 'setGatewayPeer').arguments,
        isNull,
      );
      sync();
      await flush();
      await open('100.90.80.71');
      sync();
      await flush();
      expect(bev.peer, '100.90.80.71');
      expect(bev.phase, BevPhase.waiting);
      link.session!.close();
      sync();
      await flush();
      expect(bev.peer, isNull);
      expect(bev.phase, BevPhase.unbound);
      expect(calls.lastWhere((c) => c.method == 'setGuide').arguments, isNull);
    },
  );
  test(
    'native live park selects showroom; native live drive leaves it',
    () async {
      await bev.load();
      await open();
      sync();
      await flush();
      final display = RoadDisplayController(gateway, bev: bev);
      await event({'live': true, 'peer': '100.90.80.70', 'park': true});
      expect(display.showroom, isTrue);
      await event({'live': true, 'peer': '100.90.80.70', 'park': false});
      expect(display.showroom, isFalse);
      display.selectShowroom(true);
      expect(display.showroom, isTrue);
      display.dispose();
    },
  );
  testWidgets('native default is honest unavailable, never Flutter topdown', (
    t,
  ) async {
    await t.pumpWidget(MaterialApp(home: RoadViewScreen(controller: gateway)));
    expect(find.byType(NativeBevScene), findsOneWidget);
    expect(find.byKey(const ValueKey('gateway-bev')), findsNothing);
    expect(find.textContaining('네이티브 BEV 사용 불가'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  test('lost native event stream expires within 1.5 seconds', () async {
    await bev.load();
    await open();
    sync();
    await flush();
    await event({'live': true, 'peer': '100.90.80.70'});
    expect(bev.phase, BevPhase.live);
    await Future<void>.delayed(const Duration(milliseconds: 1550));
    expect(bev.phase, BevPhase.stale);
  });
}
