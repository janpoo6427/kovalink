import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/connect/owner_pairing_card.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/kovapilot_endpoints.dart';
import 'package:kovalink/src/network/owner_pairing.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';

class PollLink extends CommaLink {
  PollLink(this.settingsForTest)
    : super(settings: settingsForTest, tokens: MemoryCommaTokenStore());
  final SettingsController settingsForTest;
  GatewaySession current = GatewaySession(
    endpoints: KovapilotEndpoints(host: '127.0.0.1', port: 18082),
  );
  bool? allowed = true;
  bool fail = false;
  int reads = 0;
  int posts = 0;
  Completer<GatewayCheck>? delayed;
  @override
  GatewaySession get session => current;
  @override
  KovaGatewayHealth get health => const KovaGatewayHealth(
    status: 'ok',
    schemaVersion: 1,
    ownerPairing: true,
  );
  @override
  set health(KovaGatewayHealth? value) {}
  @override
  Future<GatewayCheck> check(GatewaySession session) async {
    reads++;
    if (delayed case final pending?) return pending.future;
    if (fail) {
      return (
        problem: CommaLink.problemOf(KovaFailureKind.transport),
        health: null,
      );
    }
    return (
      problem: null,
      health: KovaGatewayHealth(
        status: 'ok',
        schemaVersion: 1,
        ownerPairing: true,
        ownerPairingAllowed: allowed,
      ),
    );
  }

  @override
  Future<OwnerCodeRequest> requestOwnerCode() async {
    posts++;
    return const OwnerCodeRefused(OwnerPairingText.notStopped);
  }

  void switchSession() {
    current.close();
    current = GatewaySession(
      endpoints: KovapilotEndpoints(host: '127.0.0.1', port: 18083),
    );
    notifyListeners();
  }

  @override
  void dispose() {
    current.close();
    super.dispose();
    settingsForTest.dispose();
  }
}

void main() {
  late PollLink link;
  setUp(() {
    link = PollLink(SettingsController(store: MemorySettingsStore()));
  });
  tearDown(() => link.dispose());
  Future<void> show(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OwnerPairingCard(link: link)),
      ),
    );
    await t.pump();
  }

  bool enabled(WidgetTester t) =>
      t
          .widget<FilledButton>(
            find.byKey(const ValueKey('owner-pairing-start')),
          )
          .onPressed !=
      null;
  testWidgets(
    'entry and every 5 seconds track stop departure and disengagement',
    (t) async {
      await show(t);
      expect(link.reads, 1);
      expect(enabled(t), true);
      link.allowed = false;
      await t.pump(const Duration(seconds: 4));
      expect(link.reads, 1);
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(link.reads, 2);
      expect(enabled(t), false);
      expect(
        find.byKey(const ValueKey('owner-pairing-stop-guidance')),
        findsOneWidget,
      );
      link.allowed = true;
      await t.pump(const Duration(seconds: 5));
      await t.pump();
      expect(link.reads, 3);
      expect(enabled(t), true);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 15));
      expect(link.reads, 3);
    },
  );
  testWidgets(
    'failed reads do not extend 10-second false decision; POST decides',
    (t) async {
      link.allowed = false;
      await show(t);
      expect(enabled(t), false);
      link.fail = true;
      await t.pump(const Duration(seconds: 10));
      await t.pump();
      expect(enabled(t), false);
      await t.pump(const Duration(milliseconds: 1));
      expect(enabled(t), true);
      await t.tap(find.byKey(const ValueKey('owner-pairing-start')));
      await t.pump();
      expect(link.posts, 1);
      expect(find.text(OwnerPairingText.notStopped), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('missing legacy field leaves request enabled', (t) async {
    link.allowed = null;
    await show(t);
    expect(enabled(t), true);
    await t.tap(find.byKey(const ValueKey('owner-pairing-start')));
    await t.pump();
    expect(link.posts, 1);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('old session delayed false cannot disable new session', (
    t,
  ) async {
    final pending = Completer<GatewayCheck>();
    link.delayed = pending;
    await show(t);
    expect(link.reads, 1);
    link.delayed = null;
    link.allowed = true;
    link.switchSession();
    await t.pump();
    expect(link.reads, 2);
    expect(enabled(t), true);
    pending.complete((
      problem: null,
      health: const KovaGatewayHealth(
        status: 'ok',
        schemaVersion: 1,
        ownerPairingAllowed: false,
      ),
    ));
    await t.pump();
    expect(enabled(t), true);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('unmount ignores outstanding response and cancels polling', (
    t,
  ) async {
    final pending = Completer<GatewayCheck>();
    link.delayed = pending;
    await show(t);
    await t.pumpWidget(const SizedBox());
    pending.complete((
      problem: null,
      health: const KovaGatewayHealth(
        status: 'ok',
        schemaVersion: 1,
        ownerPairingAllowed: false,
      ),
    ));
    await t.pump(const Duration(seconds: 20));
    expect(link.reads, 1);
    expect(t.takeException(), isNull);
  });
}
