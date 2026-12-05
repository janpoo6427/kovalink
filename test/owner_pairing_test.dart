import 'dart:convert';
import 'dart:io';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/kovapilot_endpoints.dart';
// Owner pairing on automatic Wi-Fi (kovapilot master-jh owner pairing):
// the comma shows a code, the phone types it, gets the owner token once and
// sends it from then on. Real TLS fake Gateway on 127.0.0.x.
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/network/owner_pairing.dart';
import 'package:kovalink/src/network/tailscale_vpn.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';

import 'support/fake_wifi_gateway.dart';

KovaDevice _local(FakeWifiGateway g, [String pin = pinDeviceA]) => KovaDevice(
  host: g.address,
  port: g.port,
  bindScope: 'wifi',
  secure: true,
  localNetwork: true,
  pin: fixturePin(pin),
);

void main() {
  late MemorySettingsStore store;
  late SettingsController settings;
  late MemoryCommaTokenStore tokens;
  late CommaLink link;
  final gateways = <FakeWifiGateway>[];

  CommaLink newLink() => CommaLink(
    settings: settings,
    tokens: tokens,
    timeout: const Duration(seconds: 3),
  );

  setUp(() {
    store = MemorySettingsStore();
    settings = SettingsController(store: store);
    tokens = MemoryCommaTokenStore();
    link = newLink();
  });

  tearDown(() async {
    link.dispose();
    settings.dispose();
    for (final g in gateways) {
      await g.close();
    }
    gateways.clear();
  });

  Future<FakeWifiGateway> start({String at = '127.0.0.2'}) async {
    final g = await FakeWifiGateway.start(address: at, localNetwork: true);
    gateways.add(g);
    return g;
  }

  test('automatic Wi-Fi opens without a token and offers pairing', () async {
    final g = await start();
    expect(await link.open(_local(g)), isNull);
    expect(link.isOwner, isFalse);
    expect(link.session!.authorization, isEmpty);
    expect(link.health!.ownerPairing, isTrue);
    expect(link.health!.owner, isFalse);
    expect(TailscaleVpnClient(link).canManage, isFalse);
  });

  test('the code from the comma screen makes this phone the owner', () async {
    final g = await start();
    await link.open(_local(g));
    expect(await link.requestOwnerCode(), isA<OwnerCodeShown>());
    expect(g.pairRequests, 1);

    final wrong = await link.confirmOwnerCode('000000');
    expect(wrong, isA<OwnerCodeWrong>());
    expect((wrong as OwnerCodeWrong).remaining, 4);
    expect(tokens.tokens, isEmpty);
    expect(link.isOwner, isFalse);

    expect(await link.confirmOwnerCode(g.pairCode), isA<OwnerCodeAccepted>());
    expect(tokens.tokens.values.single, g.issuedToken);
    expect(settings.value.registeredComma!.pin, fixturePin(pinDeviceA));
    expect(settings.value.registeredComma!.host, g.address);
    expect(link.isOwner, isTrue);
    expect(link.session!.localNetworkPin, fixturePin(pinDeviceA));
    expect(link.session!.wifiAuthentication, 'localNetwork');
    expect(link.health!.owner, isTrue);
    expect(g.requests.last.authorization, 'Bearer ${g.issuedToken}');

    final vpn = TailscaleVpnClient(link);
    expect(vpn.canManage, isTrue);
    expect((await vpn.manage(VpnAction.status))['state'], 'needsLogin');
  });

  test(
    'after a restart the owner session opens with the saved token',
    () async {
      final g = await start();
      await link.open(_local(g));
      await link.requestOwnerCode();
      await link.confirmOwnerCode(g.pairCode);
      link.dispose();

      link = newLink();
      expect(await link.open(_local(g)), isNull);
      expect(link.isOwner, isTrue);
      expect(link.ownerRejected, isFalse);
      expect(g.requests.last.authorization, 'Bearer ${g.issuedToken}');
    },
  );

  test(
    'another phone paired since: connects without the token and says so',
    () async {
      final g = await start();
      await link.open(_local(g));
      await link.requestOwnerCode();
      await link.confirmOwnerCode(g.pairCode);
      link.dispose();
      g.ownerToken = 'aa' * 32;

      link = newLink();
      expect(await link.open(_local(g)), isNull);
      expect(link.isOwner, isFalse);
      expect(link.ownerRejected, isTrue);
      expect(link.session!.authorization, isEmpty);
      // The next auto-connect pass keeps that session instead of retrying.
      final before = g.requestCount;
      expect(await link.open(_local(g)), isNull);
      expect(g.requestCount, before);
    },
  );

  test(
    'legacy server refuses ignition-on pairing; older server stays unsupported',
    () async {
      final g = await start();
      await link.open(_local(g));
      g.offroad = false;
      g.ownerPairingBlockedCode = 'owner_pairing_offroad';
      final refused = await link.requestOwnerCode();
      expect((refused as OwnerCodeRefused).message, OwnerPairingText.offroad);

      final old = await start(at: '127.0.0.3');
      old.ownerPairingSupported = false;
      final other = newLink();
      addTearDown(other.dispose);
      expect(await other.open(_local(old)), isNull);
      expect(other.health!.ownerPairing, isNull);
      expect(
        ((await other.requestOwnerCode()) as OwnerCodeRefused).message,
        OwnerPairingText.unsupported,
      );
    },
  );
  for (final ignitionOn in [false, true]) {
    test(
      'server-approved response completes registration and mock VPN (offroad=${!ignitionOn})',
      () async {
        final g = await start();
        g.offroad = !ignitionOn;
        // This is the server's explicit decision, not client gear inference.
        g.ownerPairingAllowed = true;
        await link.open(_local(g));
        expect(link.health!.ownerPairingAllowed, true);
        expect(await link.requestOwnerCode(), isA<OwnerCodeShown>());
        expect(await link.confirmOwnerCode('000000'), isA<OwnerCodeWrong>());
        expect(link.isOwner, isFalse);
        expect(tokens.tokens, isEmpty);
        expect(
          await link.confirmOwnerCode(g.pairCode),
          isA<OwnerCodeAccepted>(),
        );
        expect(link.isOwner, isTrue);
        final vpn = TailscaleVpnClient(link);
        expect(vpn.canManage, isTrue);
        expect((await vpn.manage(VpnAction.connect))['state'], 'authorizing');
        expect(g.vpnPosted, 'connect');
        g.vpnState = 'connected';
        g.vpnExtra = {'host': '100.64.12.1'};
        expect((await vpn.manage(VpnAction.status))['state'], 'connected');
        expect(settings.value.registeredComma!.vpnHost, '100.64.12.1');
        expect(g.requests.last.authorization, 'Bearer ${g.issuedToken}');
      },
    );
  }

  test(
    'state becomes disallowed after showing code: no token, owner, or VPN',
    () async {
      final g = await start();
      g.offroad = false;
      g.ownerPairingAllowed = true;
      await link.open(_local(g));
      expect(await link.requestOwnerCode(), isA<OwnerCodeShown>());
      g.ownerPairingAllowed = false;
      // Unknown/new refusal codes are still refusal, never inferred permission.
      g.ownerPairingBlockedCode = 'unrecognized_state_restriction';
      final result = await link.confirmOwnerCode(g.pairCode);
      expect(result, isA<OwnerCodeFailed>());
      expect(
        (result as OwnerCodeFailed).message,
        '${OwnerPairingText.blocked}\nunrecognized_state_restriction',
      );
      expect(link.isOwner, isFalse);
      expect(tokens.tokens, isEmpty);
      expect(settings.value.registeredComma, isNull);
      final vpn = TailscaleVpnClient(link);
      await expectLater(
        vpn.manage(VpnAction.connect),
        throwsA(isA<VpnException>()),
      );
      expect(g.vpnPosted, isNull);
    },
  );

  test(
    'unknown or legacy 409 never reports successful code or registration',
    () async {
      final g = await start();
      g.offroad = false;
      await link.open(_local(g));
      for (final code in [
        'owner_pairing_offroad',
        'owner_pairing_not_stopped',
        'unknown_restriction',
      ]) {
        g.ownerPairingBlockedCode = code;
        final request = await link.requestOwnerCode();
        expect(request, isA<OwnerCodeRefused>());
        final expected = code == 'owner_pairing_offroad'
            ? OwnerPairingText.offroad
            : code == 'owner_pairing_not_stopped'
            ? OwnerPairingText.notStopped
            : '${OwnerPairingText.blocked}\n$code';
        expect((request as OwnerCodeRefused).message, expected);
        expect(
          (await link.confirmOwnerCode(g.pairCode) as OwnerCodeFailed).message,
          expected,
        );
        expect(link.isOwner, isFalse);
        expect(tokens.tokens, isEmpty);
      }
      expect(OwnerPairingText.offroad, contains('정차 등록을 지원하는'));
      expect(OwnerPairingText.offroad, contains('이 버전에서는 시동을 끈 상태에서 등록해 주세요'));
    },
  );
  test(
    'unknown 409 plain server message preserved; malformed body fails closed',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      int status = 409;
      Object body = {
        'error': {
          'code': 'future_policy',
          'message': 'Server requires a new stationary check.',
        },
      };
      final subscription = server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = status;
        request.response.write(body is String ? body : jsonEncode(body));
        await request.response.close();
      });
      final session = GatewaySession(
        endpoints: KovapilotEndpoints(host: '127.0.0.1', port: server.port),
      );
      addTearDown(() async {
        session.close();
        await subscription.cancel();
        await server.close(force: true);
      });
      final client = OwnerPairingClient(session);
      expect(
        (await client.requestCode() as OwnerCodeRefused).message,
        '${OwnerPairingText.blocked}\nServer requires a new stationary check.',
      );
      expect(
        (await client.confirm('135790') as OwnerCodeFailed).message,
        '${OwnerPairingText.blocked}\nServer requires a new stationary check.',
      );
      body = {
        'error': {
          'code': 'owner_pairing_not_stopped',
          'message':
              'stop in Park or hold the brake in Drive with assistance disengaged, or turn the vehicle off',
        },
      };
      expect(
        (await client.requestCode() as OwnerCodeRefused).message,
        OwnerPairingText.notStopped,
      );
      expect(
        (await client.confirm('135790') as OwnerCodeFailed).message,
        OwnerPairingText.notStopped,
      );
      body = {
        'error': {
          'code': 'owner_pairing_offroad',
          'message': 'Turn ignition off before pairing this phone.',
        },
      };
      const legacyMessage = OwnerPairingText.offroad;
      expect(
        (await client.requestCode() as OwnerCodeRefused).message,
        legacyMessage,
      );
      expect(
        (await client.confirm('135790') as OwnerCodeFailed).message,
        legacyMessage,
      );
      body = {
        'error': {'code': 'owner_pairing_offroad'},
      };
      expect(
        (await client.requestCode() as OwnerCodeRefused).message,
        OwnerPairingText.offroad,
      );
      expect(
        (await client.confirm('135790') as OwnerCodeFailed).message,
        OwnerPairingText.offroad,
      );
      status = 410;
      body = {
        'error': {'code': 'owner_pairing_expired'},
      };
      expect(
        (await client.confirm('135790') as OwnerCodeFailed).message,
        OwnerPairingText.expired,
      );
      status = 429;
      body = {
        'error': {'code': 'rate_limited'},
      };
      expect(
        (await client.requestCode() as OwnerCodeRefused).message,
        OwnerPairingText.busy,
      );
      status = 409;
      for (final invalid in [
        'not json',
        {},
        {
          'error': {'message': 1},
        },
        {
          'error': {'message': ''},
        },
      ]) {
        body = invalid;
        expect(
          (await client.requestCode() as OwnerCodeRefused).message,
          OwnerPairingText.blocked,
        );
        expect(
          (await client.confirm('135790') as OwnerCodeFailed).message,
          OwnerPairingText.blocked,
        );
      }
    },
  );
}
