import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/comma_link_text.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/owner_pairing.dart';
import 'package:kovalink/src/network/tailscale_vpn.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'support/fake_wifi_gateway.dart';

class _Delayed extends CommaLink {
  _Delayed({required super.settings, required super.tokens});
  final entered = Completer<void>();
  final resume = Completer<void>();
  bool delay = false;
  @override
  Future<GatewayCheck> check(GatewaySession session) async {
    if (delay) {
      delay = false;
      entered.complete();
      await resume.future;
    }
    return super.check(session);
  }
}

void main() {
  final pa = fixturePin(pinDeviceA), pb = fixturePin(pinDeviceB);
  test(
    'legacy metadata migrates without touching credentials; invalid or duplicate entries ignored',
    () async {
      final a = RegisteredComma(
        pin: pa,
        host: '192.168.0.2',
        vpnHost: '100.64.2.1',
      );
      final b = RegisteredComma(pin: pb, host: '192.168.0.3');
      final store = MemorySettingsStore({
        'registeredComma': a.toJson(),
        'showHud': false,
      });
      final settings = SettingsController(store: store);
      addTearDown(settings.dispose);
      await settings.load();
      expect(settings.value.registeredCommas, [a]);
      await settings.update((s) => s.copyWith(registeredComma: b));
      expect(settings.value.registeredCommas, [b, a]);
      expect(settings.value.showHud, isFalse);
      // Older builds read only 'registeredComma': it keeps the preferred.
      expect(store.data!['registeredComma'], b.toJson());
      expect(RegisteredComma.fromJson(store.data!['registeredComma']), b);
      expect(store.data!['registeredCommas'], [b.toJson(), a.toJson()]);
      final recovered = AppSettings.fromJson({
        ...store.data!,
        'registeredCommas': [b.toJson(), {}, a.toJson(), b.toJson()],
      });
      expect(recovered.registeredCommas, [b, a]);
    },
  );
  late MemoryCommaTokenStore tokens;
  late SettingsController settings;
  late _Delayed link;
  setUp(() {
    tokens = MemoryCommaTokenStore();
    settings = SettingsController(store: MemorySettingsStore());
    link = _Delayed(settings: settings, tokens: tokens);
  });
  tearDown(() {
    link.dispose();
    settings.dispose();
  });
  Future<FakeWifiGateway> gateway(
    bool b, {
    bool local = false,
    String? host,
  }) async {
    final g = await FakeWifiGateway.start(
      cert: b ? 'device_b' : 'device_a',
      address: host ?? (b ? '127.0.0.3' : '127.0.0.2'),
      token: b ? 'ab' * 32 : testToken,
      localNetwork: local,
    );
    addTearDown(g.close);
    return g;
  }

  KovaDevice seen(FakeWifiGateway g, bool b) => KovaDevice(
    host: g.address,
    port: g.port,
    secure: true,
    localNetwork: g.localNetwork,
    pin: b ? pb : pa,
  );
  Future<void> register(FakeWifiGateway g, bool b) async => expect(
    await link.register(
      host: g.address,
      port: g.port,
      pin: b ? pb : pa,
      token: g.token,
    ),
    isNull,
  );
  test(
    'A→B→A across restart; only target credential crosses TLS and forget removes only target',
    () async {
      final a = await gateway(false), b = await gateway(true);
      await register(a, false);
      await register(b, true);
      expect(tokens.tokens.length, 2);
      expect(link.canAttach(seen(a, false)), isFalse);
      expect(link.canSelect(seen(a, false)), isTrue);
      final persisted = jsonEncode(settings.value.toJson());
      expect(persisted, isNot(contains(a.token)));
      expect(persisted, isNot(contains(b.token)));
      link.dispose();
      settings.dispose();
      settings = SettingsController(
        store: MemorySettingsStore(jsonDecode(persisted)),
      );
      await settings.load();
      link = _Delayed(settings: settings, tokens: tokens);
      final moved = await gateway(false, host: '127.0.0.4');
      expect(await link.open(seen(moved, false)), isNull);
      expect(link.registered?.host, moved.address);
      expect(link.registered?.pin, pa);
      expect(link.isOwner, isTrue);
      expect(moved.requests.single.authorization, 'Bearer ${a.token}');
      expect(
        b.requests.every((r) => r.authorization == 'Bearer ${b.token}'),
        isTrue,
      );
      for (final g in [a, b, moved]) {
        expect(
          g.requests.every((r) => !r.path.startsWith('/v1/owner/')),
          isTrue,
          reason: 'switching does not request or confirm any pairing code',
        );
      }
      await link.forget();
      expect(tokens.tokens, {pinDeviceB: b.token});
      expect(settings.value.registeredCommas.single.pin, pb);
      expect(await link.open(seen(b, true)), isNull);
    },
  );
  test(
    'different automatic Wi-Fi is manual guest only; code registration preserves A',
    () async {
      final a = await gateway(false), b = await gateway(true, local: true);
      await register(a, false);
      final d = seen(b, true);
      expect(link.canAttach(d), isFalse);
      expect(link.canSelect(d), isTrue);
      final reads = tokens.reads;
      expect(await link.open(d), isNull);
      expect(tokens.reads, reads);
      expect(link.registered, isNull);
      expect(link.isOwner, isFalse);
      expect(TailscaleVpnClient(link).canManage, isFalse);
      expect(b.requests.single.authorization, isNull);
      await link.requestOwnerCode();
      expect(await link.confirmOwnerCode(b.pairCode), isA<OwnerCodeAccepted>());
      expect(link.registered?.pin, pb);
      expect(tokens.tokens, {pinDeviceA: a.token, pinDeviceB: b.issuedToken});
      expect(await link.open(seen(a, false)), isNull);
      expect(link.registered?.pin, pa);
      expect(
        b.requests.any((r) => r.authorization == 'Bearer ${a.token}'),
        isFalse,
      );
    },
  );
  test(
    'failed or superseded switch preserves A and never publishes B',
    () async {
      final a = await gateway(false), b = await gateway(true);
      await register(b, true);
      await register(a, false);
      final previous = link.session;
      final wrong = await gateway(false, host: '127.0.0.4');
      expect(
        await link.open(seen(wrong, true)),
        KovaLinkProblem.identityMismatch,
      );
      expect(wrong.requestCount, 0);
      expect(link.session, same(previous));
      expect(link.registered?.pin, pa);
      b.token = 'cd' * 32;
      expect(await link.open(seen(b, true)), KovaLinkProblem.tokenRejected);
      expect(link.session, same(previous));
      expect(previous!.isClosed, isFalse);
      link.delay = true;
      final first = link.open(seen(b, true));
      await link.entered.future;
      final second = link.open(seen(a, false));
      link.resume.complete();
      expect(await first, isNotNull);
      expect(await second, isNull);
      expect(link.session, same(previous));
      expect(link.registered?.pin, pa);
    },
  );
  test(
    'Wi-Fi and tailnet addresses retain a single pin and preserve its independent VPN hint',
    () async {
      final a = await gateway(false);
      final b = await gateway(true);
      await register(a, false);
      await settings.update(
        (s) => s.copyWith(
          registeredComma: s.registeredComma!.withVpnHost('100.66.1.2'),
        ),
      );
      await register(b, true);
      final known = link.registrationFor(
        KovaDevice(host: '100.66.1.2', port: 443, secure: true, pin: pa),
      );
      expect(known?.host, a.address);
      expect(known?.vpnHost, '100.66.1.2');
      final moved = await gateway(false, host: '127.0.0.4');
      expect(await link.open(seen(moved, false)), isNull);
      expect(settings.value.registeredCommas.length, 2);
      expect(link.registered?.vpnHost, '100.66.1.2');
      expect(link.registered?.host, moved.address);
      expect(link.registrationFor(seen(b, true))?.vpnHost, isNull);
    },
  );
}
