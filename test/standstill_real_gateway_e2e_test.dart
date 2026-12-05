// Opt-in REAL gateway integration, not a transport fake or vehicle test.
// Harness interface stays isolated until the server README is available.
// Required: KOVA_STANDSTILL_HOOK, KOVA_STANDSTILL_ORIGIN (https),
// KOVA_STANDSTILL_PIN_FILE (existing public SPKI hex),
// KOVA_STANDSTILL_REVISION (fe753fc or b23d3ee69), KOVA_STANDSTILL_READY=1.
// Set READY only after explicit hook handoff. No owner token is supplied.
// Physical screen/car and next-ignition application remain unverified.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/network/owner_pairing.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';

// Never include credentials, PINs or response bodies in failure output.
class _Harness {
  static final env = Platform.environment;
  final hook = env['KOVA_STANDSTILL_HOOK'];
  final origin = env['KOVA_STANDSTILL_ORIGIN'];
  final pinFile = env['KOVA_STANDSTILL_PIN_FILE'];
  final revision = env['KOVA_STANDSTILL_REVISION'];
  bool get modern => revision == 'fe753fc';
  String? get skipReason {
    if (env['KOVA_STANDSTILL_READY'] != '1' ||
        [hook, origin, pinFile, revision].any((s) => s == null || s.isEmpty)) {
      return 'Real gateway NOT run: explicit hook handoff and KOVA_STANDSTILL_* configuration absent';
    }
    return null;
  }

  Future<String> call(List<String> args) async {
    final result = await Process.run('bash', [
      hook!,
      ...args,
    ]).timeout(const Duration(minutes: 2));
    if (result.exitCode != 0) {
      fail(
        'Real gateway hook ${args.first} failed (${result.exitCode}); inspect private harness logs',
      );
    }
    return (result.stdout as String).trim();
  }

  Future<void> state(String state) async {
    await call(['state', state]);
  }

  Future<String> displayedPin() async {
    final code = (await call(['pin'])).split('\n').last.trim();
    expect(
      OwnerPairingClient.codePattern.hasMatch(code),
      isTrue,
      reason: 'hook must return the live display-parameter PIN',
    );
    return code;
  }
}

Object alternate(KovaParamSetting setting) {
  if (setting.type == KovaParamType.boolean) return setting.value != true;
  for (final option in setting.options) {
    if (option.value != setting.value &&
        setting.checkSelection(option.value) == null) {
      return option.value;
    }
  }
  if (setting.value is num) {
    final before = setting.value as num;
    for (final candidate in [
      before + (setting.step ?? 1),
      before - (setting.step ?? 1),
    ]) {
      final value = setting.type == KovaParamType.integer
          ? candidate.toInt()
          : candidate;
      if (setting.checkSelection(value) == null) return value;
    }
  }
  throw StateError('No valid alternate for ${setting.key}');
}

void main() {
  final h = _Harness();
  final skip = h.skipReason;
  late SettingsController settings;
  late MemoryCommaTokenStore tokens;
  late CommaLink link;
  late GatewayPin pin;
  late Uri origin;
  var started = false;

  setUpAll(() async {
    if (skip != null) return;
    expect(['fe753fc', 'b23d3ee69'].contains(h.revision), isTrue);
    origin = Uri.parse(h.origin!);
    expect(origin.scheme, 'https');
    expect(origin.userInfo.isEmpty, isTrue);
    pin = GatewayPin.fromHex(File(h.pinFile!).readAsStringSync().trim())!;
    await h.call(['start']);
    started = true;
  });
  tearDownAll(() async {
    if (started) await h.call(['stop']);
  });
  setUp(() async {
    if (skip != null) return;
    settings = SettingsController(store: MemorySettingsStore());
    tokens = MemoryCommaTokenStore();
    link = CommaLink(settings: settings, tokens: tokens);
    await h.state('park_stop');
    final probe = GatewayDeviceProbe();
    try {
      final found = await probe.probe(origin.host, origin.port);
      expect(found.outcome, ProbeOutcome.kova);
      expect(found.device!.secure, isTrue);
      expect(found.device!.localNetwork, isTrue);
      expect(
        found.device!.pin == pin,
        isTrue,
        reason: 'existing fixture SPKI must match',
      );
      expect(await link.open(found.device!), isNull);
      expect(link.session!.localNetworkPin == pin, isTrue);
    } finally {
      probe.close();
    }
  });
  tearDown(() {
    if (skip != null) return;
    link.dispose();
    settings.dispose();
  });

  Future<void> register(String state) async {
    await h.state(state);
    // Production endpoint enforces 3 seconds between PIN requests.
    await Future<void>.delayed(const Duration(milliseconds: 3100));
    expect(await link.requestOwnerCode(), isA<OwnerCodeShown>());
    final result = await link.confirmOwnerCode(await h.displayedPin());
    expect(
      result is OwnerCodeAccepted,
      isTrue,
      reason: 'displayed PIN registration',
    );
    expect(link.isOwner, isTrue);
    expect(link.health!.owner, isTrue);
    expect(settings.value.registeredComma!.pin == pin, isTrue);
    final saved = await tokens.read(pin);
    expect(
      saved != null && saved == (result as OwnerCodeAccepted).token,
      isTrue,
    );
    expect(jsonEncode(settings.value.toJson()).contains(saved!), isFalse);
  }

  Future<KovaParamsController> controller() async {
    final c = KovaParamsController(
      pollInterval: null,
      sessionFor: link.sessionFor,
    );
    addTearDown(c.dispose);
    expect(await c.connect(h.origin!), isNull);
    expect(c.isAuthenticatedSession, isTrue);
    return c;
  }

  group('real pinned gateway standstill contract', skip: skip, () {
    test(
      'health decodes the actual registration-button permission matrix',
      () async {
        const states = {
          'driving_engaged': false,
          'driving_disengaged': false,
          'park_stop': true,
          'drive_brake_stop': true,
          'ignition_off': true,
          'off_no_panda': false,
          'off_stale_panda': false,
          'ignition_on_not_onroad': false,
        };
        for (final entry in states.entries) {
          await h.state(entry.key);
          final checked = await link.check(link.session!);
          expect(checked.problem, isNull, reason: entry.key);
          expect(checked.health!.ownerPairing, isTrue);
          expect(
            checked.health!.ownerPairingAllowed,
            h.modern ? entry.value : isNull,
            reason: entry.key,
          );
        }
        // Predicate decoding only: this is not a rendered widget test.
      },
    );

    for (final state in ['park_stop', 'drive_brake_stop']) {
      test(
        '$state PIN registration and anytime + parked save/reread',
        () async {
          await h.state(state);
          if (!h.modern) {
            final denied = await link.requestOwnerCode();
            expect(denied, isA<OwnerCodeRefused>());
            expect(
              (denied as OwnerCodeRefused).message,
              OwnerPairingText.offroad,
            );
            await register('ignition_off');
          } else {
            await register(state);
          }
          await h.state(state);
          final c = await controller();
          expect(c.document!.deviceUserActionAllowed, h.modern ? true : isNull);
          for (final key in [
            'display.onroad_screen_mode',
            'cruise.openpilot_longitudinal',
          ]) {
            final setting = c.document!.setting(key)!;
            final before = setting.value;
            final next = alternate(setting);
            if (!h.modern &&
                state == 'drive_brake_stop' &&
                setting.saveParkedOnly) {
              expect(c.lockReasonFor(setting), isNotNull);
              expect(await c.setValue(key, next), isNull);
              continue;
            }
            expect(c.lockReasonFor(setting), isNull, reason: key);
            try {
              expect(
                await c.setValue(key, next),
                isA<KovaUpdateApplied>(),
                reason: key,
              );
              final reread = await controller();
              expect(reread.document!.setting(key)!.value, next, reason: key);
            } finally {
              expect(await c.refresh(), isTrue);
              expect(
                await c.setValue(key, before),
                isA<KovaUpdateApplied>(),
                reason: 'restore $key',
              );
            }
          }
        },
      );
    }

    test(
      'driving refuses registration and parked writes; anytime persists',
      () async {
        await register(h.modern ? 'park_stop' : 'ignition_off');
        final c = await controller();
        await h.state('driving_disengaged');
        expect(await c.refresh(), isTrue);
        final denied = await link.requestOwnerCode();
        expect(denied, isA<OwnerCodeRefused>());
        expect(
          (denied as OwnerCodeRefused).message,
          h.modern ? OwnerPairingText.notStopped : OwnerPairingText.offroad,
        );
        final parked = c.document!.setting('cruise.openpilot_longitudinal')!;
        expect(c.lockReasonFor(parked), isNotNull);
        expect(await c.setValue(parked.key, alternate(parked)), isNull);
        const key = 'display.onroad_screen_mode';
        final before = c.document!.setting(key)!.value;
        final next = alternate(c.document!.setting(key)!);
        try {
          expect(await c.setValue(key, next), isA<KovaUpdateApplied>());
          expect((await controller()).document!.setting(key)!.value, next);
        } finally {
          expect(await c.refresh(), isTrue);
          expect(await c.setValue(key, before), isA<KovaUpdateApplied>());
        }
      },
    );

    test(
      'departure then safe stop invalidates displayed code with HTTP 410',
      () async {
        final safe = h.modern ? 'park_stop' : 'ignition_off';
        await h.state(safe);
        await Future<void>.delayed(const Duration(milliseconds: 3100));
        expect(await link.requestOwnerCode(), isA<OwnerCodeShown>());
        final code = await h.displayedPin();
        await h.state('driving_disengaged');
        expect((await link.check(link.session!)).problem, isNull);
        await h.state(safe);
        final response = await link.session!.transport.postJson(
          origin.resolve('/v1/owner/confirm'),
          jsonEncode({'code': code}),
          const Duration(seconds: 8),
        );
        // Inspected old OwnerPairing retains the code across the ignition cycle.
        expect(response.statusCode, h.modern ? 410 : 200);
        if (h.modern) {
          expect(
            (jsonDecode(response.body) as Map)['error']['code'],
            'owner_pairing_expired',
          );
          final result = await link.confirmOwnerCode(code);
          expect(result, isA<OwnerCodeFailed>());
          expect((result as OwnerCodeFailed).message, OwnerPairingText.expired);
        }
      },
    );
  });
}
