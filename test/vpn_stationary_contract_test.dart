// Server-response contract tests only; no vehicle predicate or VPN tunnel.
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/network/tailscale_vpn.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'support/fake_wifi_gateway.dart';

void main() {
  late FakeWifiGateway g;
  late SettingsController settings;
  late CommaLink link;
  late TailscaleVpnClient vpn;
  setUp(() async {
    g = await FakeWifiGateway.start(address: '127.0.0.2', localNetwork: true);
    settings = SettingsController(store: MemorySettingsStore());
    link = CommaLink(settings: settings, tokens: MemoryCommaTokenStore());
    vpn = TailscaleVpnClient(link);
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
    await link.requestOwnerCode();
    await link.confirmOwnerCode(g.pairCode);
    g.vpnState = 'connected';
    g.vpnExtra = {'host': '100.64.12.1'};
    await vpn.manage(VpnAction.status);
  });
  tearDown(() async {
    link.dispose();
    settings.dispose();
    await g.close();
  });
  for (final action in [
    VpnAction.connect,
    VpnAction.stop,
    VpnAction.disconnect,
  ]) {
    test(
      '${action.name}: server refusal preserves registered VPN address',
      () async {
        g.offroad = false;
        g.vpnMutationAllowed = false;
        expect(
          vpn.canManage,
          isTrue,
          reason: 'owner authentication is not vehicle permission',
        );
        await expectLater(vpn.manage(action), throwsA(isA<VpnException>()));
        expect(g.vpnPosted, isNull);
        expect(settings.value.registeredComma!.vpnHost, '100.64.12.1');
        expect(g.requests.last.authorization, 'Bearer ${g.issuedToken}');
      },
    );
    test(
      '${action.name}: only successful server response changes action state',
      () async {
        g.offroad = false;
        g.vpnMutationAllowed = true;
        final result = await vpn.manage(action);
        expect(g.vpnPosted, action.name);
        expect(result['state'], switch (action) {
          VpnAction.connect => 'authorizing',
          VpnAction.stop => 'stopped',
          VpnAction.disconnect => 'needsLogin',
          _ => throw StateError('unused'),
        });
        expect(
          settings.value.registeredComma!.vpnHost,
          action == VpnAction.disconnect ? isNull : '100.64.12.1',
        );
      },
    );
  }
}
