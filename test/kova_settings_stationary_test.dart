import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'support/fake_kova_gateway.dart';

// Keep the shared legacy fake intact: it intentionally refuses offroad-only
// updates. This matrix isolates the client's modern/legacy permission logic.
void main() {
  for (final policy in ['offroad', 'parked', 'restart']) {
    for (final parked in [false, true]) {
      test('ignition on $policy parked=$parked', () async {
        final fake = FakeKovaGateway(offroad: false)..parked = parked;
        final item = (fake.catalog['settings'] as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((s) => s['key'] == 'e2e.level');
        item['applyPolicy'] = policy;
        final c = KovaParamsController(
          pollInterval: null,
          clientFactory: (e, onError) =>
              KovaParamsClient.tryCreate(e, transport: fake, onError: onError),
        );
        addTearDown(c.dispose);
        await c.connect('http://127.0.0.1:18082');
        expect(c.document!.deviceOffroad, false);
        expect(
          c.lockReasonFor(c.document!.setting('e2e.level')!),
          parked ? isNull : isNotNull,
        );
        if (!parked) {
          expect(await c.setValue('e2e.level', 7), isNull);
          expect(fake.posts, isEmpty);
        }
      });
    }
  }

  test(
    'parked save requires explicit state; anytime contract is retained',
    () async {
      final fake = FakeKovaGateway(offroad: false)..reportOffroad = false;
      final item = (fake.catalog['settings'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((s) => s['key'] == 'e2e.level');
      item.addAll({'applyPolicy': 'restart', 'savePolicy': 'parked'});
      final c = KovaParamsController(
        pollInterval: null,
        clientFactory: (e, onError) =>
            KovaParamsClient.tryCreate(e, transport: fake, onError: onError),
      );
      addTearDown(c.dispose);
      await c.connect('http://127.0.0.1:18082');
      expect(c.document!.deviceParked, isNull);
      expect(c.lockReasonFor(c.document!.setting('e2e.level')!), isNotNull);
      expect(await c.setValue('e2e.level', 7), isNull);
      expect(fake.posts, isEmpty);
      item['savePolicy'] = 'anytime';
      await c.refresh();
      expect(c.lockReasonFor(c.document!.setting('e2e.level')!), isNull);
    },
  );

  test('stale settings stay locked even when last state was parked', () async {
    final fake = FakeKovaGateway(offroad: false)..parked = true;
    final c = KovaParamsController(
      pollInterval: null,
      clientFactory: (e, onError) =>
          KovaParamsClient.tryCreate(e, transport: fake, onError: onError),
    );
    addTearDown(c.dispose);
    await c.connect('http://127.0.0.1:18082');
    c.lastReadAt = DateTime.now().subtract(const Duration(minutes: 1));
    expect(
      c.lockReasonFor(c.document!.setting('steering.always_on')!),
      isNotNull,
    );
    expect(await c.setValue('steering.always_on', true), isNull);
    expect(fake.posts, isEmpty);
  });

  test(
    'legacy offroad refusal is not presented as an instruction to power off',
    () {
      final reason = kovaRejectionReason(
        'update_forbidden',
        'setting can only be changed offroad',
      );
      expect(reason, contains('시동을 꺼야 저장할 수 있어요'));
      expect(reason, contains('시동을 켠 채 저장하려면 kovapilot을 업데이트'));
      expect(reason, isNot(contains('시동을 끈 뒤 다시')));
      expect(
        kovaRejectionReason('update_forbidden', 'parked or offroad required'),
        contains('P에 두고'),
      );
    },
  );
}
