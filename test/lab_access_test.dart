import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/network/lab_access.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';

import 'support/fake_wifi_gateway.dart';

void main() {
  late SettingsController settings;
  late CommaLink link;
  late FakeWifiGateway g;
  late LabAccessClient client;

  setUp(() async {
    settings = SettingsController(store: MemorySettingsStore());
    link = CommaLink(settings: settings, tokens: MemoryCommaTokenStore());
    client = LabAccessClient(link);
    g = await FakeWifiGateway.start(address: '127.0.0.2', localNetwork: true);
    await link.open(
      KovaDevice(
        host: g.address,
        port: g.port,
        bindScope: 'wifi',
        secure: true,
        localNetwork: true,
        pin: fixturePin(pinDeviceA),
      ),
    );
  });

  tearDown(() async {
    link.dispose();
    settings.dispose();
    await g.close();
  });

  Future<void> owner() async {
    await link.requestOwnerCode();
    await link.confirmOwnerCode(g.pairCode);
  }

  test('not owner sends no lab requests', () async {
    expect(client.canManage, isFalse);
    await expectLater(
      client.run(LabAccessAction.add),
      throwsA(isA<LabAccessException>()),
    );
    expect(g.labReads, 0);
    expect(g.labWrites, isEmpty);
  });

  test('owner reads without writes; verifies add via pinned TLS', () async {
    await owner();
    expect((await client.run(LabAccessAction.status)).installed, isFalse);
    expect(g.labWrites, isEmpty);
    final added = await client.run(LabAccessAction.add);
    expect(added.installed, isTrue);
    expect(added.sshEnabled, isTrue);
    expect(added.hostname, 'comma-test-device');
    expect(g.requests.last.authorization, 'Bearer ${g.issuedToken}');
    expect(g.labWrites, ['install']);
    expect(g.labBodies, ['']);
  });

  test('changed session discards delayed result', () async {
    await owner();
    g.labDelay = const Duration(milliseconds: 100);
    final result = client.run(LabAccessAction.status);
    final assertion = expectLater(result, throwsA(isA<LabAccessException>()));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    link.session!.close();
    await assertion;
  });

  test('nested final schema requires authoritative add result', () {
    Map<String, Object?> good() => {
      'key': {
        'state': 'installed',
        'comment': 'openclaw-kova-device',
        'fingerprint': 'SHA256:test',
      },
      'ssh': {'enabled': true, 'willEnable': false, 'user': 'comma'},
      'hostname': 'comma-test',
      'canChange': true,
      'tailscale': null,
      'changed': {'added': false, 'replaced': 0, 'sshEnabled': false},
    };
    LabAccessStatus decode(Object body) => LabAccessStatus.decode(
      KovaHttpResponse(200, jsonEncode(body)),
      LabAccessAction.add,
    );
    expect(
      decode(good()).installed,
      isTrue,
      reason: 'already installed is success',
    );
    expect(decode(good()..['hostname'] = null).hostname, isNull);
    for (final body in [
      {},
      [],
      good()..remove('hostname'),
      good()..remove('changed'),
      good()..['hostname'] = 'bad\ncopy',
      good()..['canChange'] = 'true',
      good()..['ssh'] = {'enabled': false, 'willEnable': true, 'user': 'comma'},
      good()..['key'] = {'state': 'missing'},
      good()
        ..['changed'] = {'added': true, 'replaced': -1, 'sshEnabled': false},
    ]) {
      expect(() => decode(body), throwsA(isA<LabAccessException>()));
    }
    expect(
      () => LabAccessStatus.decode(
        const KovaHttpResponse(200, 'bad json'),
        LabAccessAction.status,
      ),
      throwsA(isA<LabAccessException>()),
    );
  });

  test('errors remain errors', () async {
    await owner();
    for (final code in [401, 403, 404, 409, 500, 503]) {
      g.labCode = code;
      await expectLater(
        client.run(LabAccessAction.status),
        throwsA(isA<LabAccessException>()),
      );
    }
  });
}
