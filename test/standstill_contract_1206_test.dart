import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'support/fake_kova_gateway.dart';

// Explicit modern server contract, isolated from the legacy fixture's offroad
// enforcement. Permission is supplied by the server, not inferred from gear.
class StoppedGateway extends FakeKovaGateway {
  StoppedGateway({required this.allowed, required bool parked})
    : super(offroad: false) {
    this.parked = parked;
    final item = (catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((s) => s['key'] == 'e2e.level');
    item['savePolicy'] = 'parked';
    item['applyPolicy'] = 'restart';
  }
  bool allowed;
  bool moveBeforeWrite = false;
  @override
  Map<String, dynamic> document() {
    final doc = super.document();
    (doc['device'] as Map)['userActionAllowed'] = allowed;
    return doc;
  }

  @override
  Future<KovaHttpResponse> postJson(
    Uri uri,
    String body,
    Duration timeout,
  ) async {
    final data = jsonDecode(body) as Map<String, dynamic>;
    final item = (catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((s) => s['key'] == data['key']);
    if (moveBeforeWrite) allowed = false;
    if (item['savePolicy'] == 'parked' && !allowed) {
      posts.add(data);
      return KovaHttpResponse(
        403,
        jsonEncode({
          'error': {
            'code': 'update_forbidden',
            'message': 'must be parked and disengaged',
          },
        }),
      );
    }
    return super.postJson(uri, body, timeout);
  }
}

KovaParamsController controller(StoppedGateway g) => KovaParamsController(
  pollInterval: null,
  clientFactory: (e, onError) =>
      KovaParamsClient.tryCreate(e, transport: g, onError: onError),
);

void main() {
  for (final parked in [true, false]) {
    testWidgets(
      'ignition ON ${parked ? "P" : "D+brake"}: open change save reopen persists',
      (tester) async {
        final g = StoppedGateway(allowed: true, parked: parked);
        final c = controller(g);
        addTearDown(c.dispose);
        await c.connect('http://127.0.0.1:18082');
        tester.view.physicalSize = const Size(900, 3200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                children: [
                  KovaParamsPanel(
                    controller: c,
                    address: 'http://127.0.0.1:18082',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.tap(
          find.byKey(const PageStorageKey('kova-group-panel-e2e')),
        );
        await tester.pumpAndSettle();
        Future<void> open() async {
          final more = find.byKey(const ValueKey('kova-more-e2e.level'));
          await tester.ensureVisible(more);
          await tester.tap(more);
          await tester.pumpAndSettle();
        }

        await open();
        expect(find.textContaining('완전히 정차(P 또는 D+브레이크)'), findsWidgets);
        final field = find.byType(TextField).last;
        await tester.enterText(field, '7');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(g.valueOf('e2e.level'), 7);
        expect(g.posts, hasLength(1));
        await tester.pageBack();
        await tester.pumpAndSettle();
        await c.refresh();
        await open();
        expect(c.document!.setting('e2e.level')!.value, 7);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).last)
              .controller!
              .text,
          '7',
        );
        expect(c.document!.deviceOffroad, false);
        expect(c.document!.deviceParked, parked);
      },
    );
  }

  for (final allowed in [true, false]) {
    for (final policy in ['immediate', 'restart', 'offroad', 'parked']) {
      test(
        'anytime $policy editable independent of userActionAllowed=$allowed',
        () async {
          final g = StoppedGateway(allowed: allowed, parked: false);
          final item = (g.catalog['settings'] as List)
              .cast<Map<String, dynamic>>()
              .firstWhere((s) => s['key'] == 'e2e.level');
          item['savePolicy'] = 'anytime';
          item['applyPolicy'] = policy;
          final c = controller(g);
          addTearDown(c.dispose);
          await c.connect('http://127.0.0.1:18082');
          expect(c.lockReasonFor(c.document!.setting('e2e.level')!), isNull);
        },
      );
    }
  }
  test(
    'explicit false overrides P and offroad; anytime stays editable',
    () async {
      final g = StoppedGateway(allowed: false, parked: true)..offroad = true;
      final c = controller(g);
      addTearDown(c.dispose);
      await c.connect('http://127.0.0.1:18082');
      expect(
        c.lockReasonFor(c.document!.setting('e2e.level')!),
        contains('D+브레이크'),
      );
      expect(await c.setValue('e2e.level', 7), isNull);
      expect(g.posts, isEmpty);
    },
  );
  test(
    'server refusal after departure does not store optimistic value',
    () async {
      final g = StoppedGateway(allowed: true, parked: false)
        ..moveBeforeWrite = true;
      final c = controller(g);
      addTearDown(c.dispose);
      await c.connect('http://127.0.0.1:18082');
      final before = g.valueOf('e2e.level');
      final result = await c.setValue('e2e.level', 7);
      expect(result, isA<KovaUpdateRejected>());
      expect((result as KovaUpdateRejected).reason, contains('D+브레이크'));
      expect(g.valueOf('e2e.level'), before);
      await c.refresh();
      expect(c.document!.setting('e2e.level')!.value, before);
      expect(c.lockReasonFor(c.document!.setting('e2e.level')!), isNotNull);
    },
  );
  test('anytime next-ignition value saves and rereads while moving', () async {
    final g = StoppedGateway(allowed: false, parked: false);
    final item = (g.catalog['settings'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((s) => s['key'] == 'e2e.level');
    item['savePolicy'] = 'anytime';
    final c = controller(g);
    addTearDown(c.dispose);
    await c.connect('http://127.0.0.1:18082');
    expect(c.lockReasonFor(c.document!.setting('e2e.level')!), isNull);
    expect(await c.setValue('e2e.level', 7), isA<KovaUpdateApplied>());
    await c.refresh();
    expect(c.document!.setting('e2e.level')!.value, 7);
    expect(g.posts, hasLength(1));
    c.lastReadAt = DateTime.now().subtract(const Duration(minutes: 1));
    expect(c.lockReasonFor(c.document!.setting('e2e.level')!), isNotNull);
  });
  test(
    'modern nullable decision round trips without equating parked with D',
    () {
      final g = StoppedGateway(allowed: true, parked: false);
      final d = KovaParamsDocument.fromJson(g.document());
      expect(d.deviceUserActionAllowed, true);
      expect(d.deviceParked, false);
      expect(d.stoppedForUserAction, true);
      final legacy = FakeKovaGateway(offroad: false)..parked = true;
      final old = KovaParamsDocument.fromJson(legacy.document());
      expect(old.deviceUserActionAllowed, isNull);
      expect(old.stoppedForUserAction, true);
    },
  );
}
