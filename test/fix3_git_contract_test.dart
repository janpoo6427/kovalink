// fe753fc section 4: server capabilities, not parked, authorize actions.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/kovapilot_git/kovapilot_version_screen.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kovapilot_git/git_client.dart';
import 'package:kovalink/src/kovapilot_git/git_controller.dart';

import 'support/fake_kova_git_gateway.dart';

class _RaceTransport implements KovaParamsTransport {
  final gateway = FakeKovaGitGateway.sample()
    ..applyEnabled = true
    ..restartEnabled = true
    ..inPlace = true
    ..parked = false;
  String? denyApply;
  bool denyRestart = false;
  bool failStatus = false;
  bool omitPermission = false;
  final writes = <String>[];

  @override
  Future<KovaHttpResponse> get(Uri uri, Duration timeout) async {
    if (uri.path == '/v1/git/status') {
      if (failStatus) throw const SocketException('status lost');
      final response = await gateway.get(uri, timeout);
      if (omitPermission) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        json.remove('mutationEnabled');
        json.remove('restartEnabled');
        return KovaHttpResponse(200, jsonEncode(json));
      }
      return response;
    }
    return gateway.get(uri, timeout);
  }

  @override
  Future<KovaHttpResponse> postJson(
    Uri uri,
    String body,
    Duration timeout,
  ) async {
    writes.add(uri.path);
    final code = uri.path == '/v1/git/apply'
        ? denyApply
        : uri.path == '/v1/device/restart' && denyRestart
        ? 'restart_blocked'
        : null;
    if (code != null) {
      return KovaHttpResponse(
        code == 'vehicle_not_stopped' || code == 'git_plan_changed' ? 409 : 403,
        jsonEncode({
          'error': {'code': code, 'message': 'raw server text'},
        }),
      );
    }
    return gateway.postJson(uri, body, timeout);
  }

  @override
  void close() {}
}

void main() {
  const endpoint = 'http://192.168.0.40:8082';
  const branch = 'feature/longitudinal-shadow';
  KovaGitController make(_RaceTransport t) => KovaGitController(
    clientFactory: (e) => KovaGitClient.tryCreate(e, transport: t),
  );

  for (final failRead in [true, false]) {
    test(
      'fresh restart ${failRead ? 'read failure' : 'missing permission'} sends no POST',
      () async {
        final t = _RaceTransport();
        final c = make(t);
        addTearDown(c.dispose);
        await c.open(endpoint);
        expect(c.status!.restartEnabled, isTrue);
        t.failStatus = failRead;
        t.omitPermission = !failRead;
        expect(await c.restartComma(), isNotNull);
        expect(t.writes, isEmpty);
      },
    );
  }

  test(
    'D+brake restart ignores parked=false and server race refusal is surfaced',
    () async {
      final t = _RaceTransport()..denyRestart = true;
      final c = make(t);
      addTearDown(c.dispose);
      await c.open(endpoint);
      expect(c.status!.parked, isFalse);
      expect(kovaRestartBlockReason(c.status!), isNull);
      final error = await c.restartComma();
      expect(error!.kind, KovaGitFailure.restartBlocked);
      expect(t.writes, ['/v1/device/restart']);
      expect(c.restartState, KovaGitRestart.idle);
    },
  );

  for (final code in [
    'vehicle_not_stopped',
    'git_mutation_disabled',
    'git_apply_blocked',
    'git_plan_changed',
  ]) {
    testWidgets(
      '$code closes apply until explicit fresh preview; no automatic retry',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final t = _RaceTransport()..denyApply = code;
        final c = make(t);
        addTearDown(c.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: KovapilotVersionScreen(endpoint: endpoint, controller: c),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('git-branch-$branch')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('git-apply')));
        await tester.pumpAndSettle();
        final status =
            code == 'vehicle_not_stopped' || code == 'git_plan_changed'
            ? 409
            : 403;
        expect(find.text(kovaGitError(status, code).message), findsOneWidget);
        expect(find.textContaining('raw server text'), findsNothing);
        expect(t.writes.where((p) => p == '/v1/git/apply'), hasLength(1));
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('git-apply')))
              .onPressed,
          isNull,
        );
        expect(t.gateway.maintenance, isNull);
        t.denyApply = null;
        await tester.tap(find.text('다시 물어보기'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('git-apply')))
              .onPressed,
          isNotNull,
        );
        expect(t.writes.where((p) => p == '/v1/git/apply'), hasLength(1));
        expect(t.writes.where((p) => p == '/v1/git/plan'), hasLength(2));
      },
    );
  }

  for (final state in ['moved', 'missing', 'failed']) {
    testWidgets(
      'apply fresh status $state never reuses old mutation permission',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final t = _RaceTransport();
        final c = make(t);
        addTearDown(c.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: KovapilotVersionScreen(endpoint: endpoint, controller: c),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('git-branch-$branch')));
        await tester.pumpAndSettle();
        if (state == 'moved') t.gateway.applyEnabled = false;
        if (state == 'missing') t.omitPermission = true;
        if (state == 'failed') t.failStatus = true;
        await tester.tap(find.byKey(const ValueKey('git-apply')));
        await tester.pumpAndSettle();
        expect(t.writes.where((p) => p == '/v1/git/apply'), isEmpty);
        expect(t.gateway.maintenance, isNull);
        expect(find.byKey(const ValueKey('git-apply-failure')), findsOneWidget);
      },
    );
  }
}
