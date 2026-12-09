import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/network/comma_link_text.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';

import 'support/fake_auto_connect.dart';
import 'support/fake_wifi_gateway.dart';

class _DelayedTarget extends FakeTarget {
  Completer<void>? pending;
  @override
  Future<void> attach(KovaDevice d, {bool openTelemetry = true}) async {
    await super.attach(d, openTelemetry: openTelemetry);
    await pending?.future;
  }
}

void main() {
  final a = KovaDevice(
    host: '192.168.43.20',
    port: 8082,
    secure: true,
    pin: fixturePin(pinDeviceA),
  );
  final b = KovaDevice(
    host: '192.168.43.21',
    port: 8082,
    secure: true,
    pin: fixturePin(pinDeviceB),
  );
  final otherAddress = KovaDevice(
    host: '192.168.43.22',
    port: 8082,
    secure: true,
    pin: fixturePin(pinDeviceA),
  );
  late FakeProbe probe;
  late _DelayedTarget target;
  late AutoConnectController c;
  setUp(() {
    probe = FakeProbe();
    target = _DelayedTarget();
    for (final d in [a, b, otherAddress]) {
      probe.answers[d.label] = ProbeResult.kova(d);
    }
    c = AutoConnectController(
      target: target,
      probe: probe,
      listNetworks: () async => [LocalNetwork.named('wlan0', '192.168.43.3')],
      lastEndpoint: () => 'https://${a.label}',
      canAttach: (d) => d.pin == a.pin,
      canSelect: (d) => d.pin != null,
    );
  });
  tearDown(() => c.dispose());
  test(
    'browse keeps the open comma, groups a changed address and does not switch on its own',
    () async {
      await c.connectTo(a);
      await c.browse();
      expect(c.device, a);
      expect(c.found.map((d) => d.pin), [a.pin, b.pin]);
      expect(target.attached, [a]);
      await c.choose(b);
      await c.choose(a);
      expect(target.attached, [a, b, a]);
      expect(c.device, a);
    },
  );
  test(
    'pending or rejected switch cannot publish B or replace A; repeated taps do not race',
    () async {
      await c.connectTo(a);
      final pending = target.pending = Completer<void>();
      final first = c.connectTo(b);
      expect(c.device, a);
      await c.connectTo(a);
      expect(target.attached, [a, b]);
      pending.completeError(KovaLinkProblem.tokenRejected);
      await first;
      expect(c.device, a);
      expect(c.phase, AutoConnectPhase.connected);
      expect(c.problem, KovaLinkProblem.tokenRejected);
      expect(
        c.log.where((e) => e.message.contains('${b.displayName}에 연결했어요')),
        isEmpty,
      );
    },
  );
  test(
    'saved comma whose IP now serves another pin is never attached',
    () async {
      await c.connectTo(a);
      await c.chooseSaved(
        RegisteredComma(host: a.host, port: a.port, pin: b.pin!),
      );
      expect(c.problem, KovaLinkProblem.identityMismatch);
      expect(c.device, a);
      expect(target.attached, [a]);
    },
  );
}
