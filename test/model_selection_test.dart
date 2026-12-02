import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:kovalink/src/features/kovapilot_git/kovapilot_version_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/model_selection/client.dart';
import 'package:kovalink/src/model_selection/controller.dart';
import 'package:kovalink/src/model_selection/models.dart';
import 'package:kovalink/src/model_selection/screen.dart';

Map<String, dynamic> state({
  int revision = 1,
  String verdict = 'applied',
  String running = 'running',
}) => {
  'schemaVersion': 1,
  'revision': revision,
  'clock': {},
  'storage': {'freeBytes': 1000, 'requiredBytes': 100, 'reserveBytes': 200},
  'current': {
    'state': running,
    'evidence': 'verified',
    'displayName': 'Current',
  },
  'next': null,
  'previous': null,
  'apply': {'state': verdict, 'verdict': verdict},
  'job': null,
  'actions': {
    for (final a in ['cancel', 'retry', 'unschedule'])
      a: {'allowed': false, 'reason': 'nothing_scheduled'},
  },
  'models': [
    {
      'modelId': 'candidate',
      'sha256': 'a' * 64,
      'displayName': 'Candidate',
      'target': 'egpu',
      'stored': 'none',
      'selectable': true,
      'request': {'allowed': true, 'reason': null},
    },
  ],
};

class Fake extends KovaParamsTransport {
  Map<String, dynamic> value = state();
  final posts = <({String path, Map<String, dynamic> body})>[];
  final gets = <Uri>[];
  Future<KovaHttpResponse> Function()? getter;
  Future<KovaHttpResponse> Function()? writer;
  @override
  Future<KovaHttpResponse> get(Uri uri, Duration timeout) async {
    gets.add(uri);
    return getter?.call() ?? KovaHttpResponse(200, jsonEncode(value));
  }

  @override
  Future<KovaHttpResponse> postJson(
    Uri uri,
    String body,
    Duration timeout,
  ) async {
    posts.add((path: uri.path, body: jsonDecode(body)));
    return writer?.call() ??
        const KovaHttpResponse(202, '{"jobId":"job","revision":2}');
  }

  @override
  void close() {}
}

ModelsController controller(Fake f) =>
    ModelsController(ModelsClient('http://127.0.0.1:8082', f), poll: false);
void main() {
  testWidgets('settings version entry opens model page through model action', (
    t,
  ) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: KovapilotVersionEntry(endpoint: null)),
      ),
    );
    await t.tap(find.byKey(const ValueKey('model-selection-entry')));
    await t.pumpAndSettle();
    expect(find.byType(ModelSelectionScreen), findsOneWidget);
    expect(find.text('먼저 등록한 콤마에 연결해 주세요.'), findsOneWidget);
  });

  test('approved API v3 example parses', () {
    final raw = jsonDecode(
      File('test/fixtures/model_selection/api-v3.json').readAsStringSync(),
    );
    final s = ModelSnapshot(raw);
    expect(s.models.length, 3);
    expect(s.next!['modelId'], 'light-speed-2-b4dead3e');
    expect(verdictText(s.apply['verdict']), '다음 시동 적용 대기');
    expect(s.models.last.allowed, false);
  });
  test('hash failure requires explicit fresh request not retry', () async {
    final f = Fake();
    f.value['job'] = {
      'jobId': 'old',
      'modelId': 'candidate',
      'phase': 'failed',
      'receivedBytes': 0,
      'totalBytes': null,
      'error': {'code': 'sha256_mismatch', 'retryable': false},
    };
    final c = controller(f);
    addTearDown(c.dispose);
    await c.refresh();
    await c.action('retry');
    expect(f.posts, isEmpty);
    await c.request(c.snapshot!.models.single, schedule: false);
    expect(f.posts.single.path, '/v1/models/request');
    expect(f.posts.single.body.containsKey('jobId'), false);
  });

  test(
    'init refresh reconnect and offroad never write or reset applied model',
    () async {
      final f = Fake(), c = controller(Fake());
      c.dispose();
      final v = controller(f);
      addTearDown(v.dispose);
      await v.refresh();
      await v.refresh();
      v.suspend();
      f.value = state(running: 'none');
      await v.refresh();
      expect(f.posts, isEmpty);
      expect(v.snapshot!.apply['verdict'], 'applied');
    },
  );
  test('schedule false for stored model, later schedule has new ID', () async {
    final f = Fake();
    f.value['models'][0]['stored'] = 'verified';
    final c = controller(f);
    addTearDown(c.dispose);
    await c.refresh();
    await c.request(c.snapshot!.models.single, schedule: false);
    await c.request(c.snapshot!.models.single, schedule: true);
    expect(f.posts[0].body['schedule'], false);
    expect(f.posts[1].body['schedule'], true);
    expect(f.posts[0].body['requestId'], isNot(f.posts[1].body['requestId']));
  });
  test(
    'lost write response retries exact body and ID even after revision advances',
    () async {
      final f = Fake();
      final c = controller(f);
      addTearDown(c.dispose);
      await c.refresh();
      f.writer = () async => throw TimeoutException('lost');
      await c.request(c.snapshot!.models.single, schedule: true);
      expect(c.pending, isNotNull);
      expect(c.canAct, false);
      f.value = state(revision: 20);
      await c.refresh();
      f.writer = null;
      await c.resend();
      expect(f.posts[0].body, f.posts[1].body);
      expect(c.pending, isNull);
    },
  );
  test(
    '409 refreshes without write retry, next explicit request uses new revision/id',
    () async {
      final f = Fake();
      final c = controller(f);
      addTearDown(c.dispose);
      await c.refresh();
      f.writer = () async {
        f.value = state(revision: 2);
        return const KovaHttpResponse(
          409,
          '{"error":{"code":"models_changed"}}',
        );
      };
      await c.request(c.snapshot!.models.single, schedule: true);
      expect(f.posts.length, 1);
      expect(c.snapshot!.revision, 2);
      expect(c.pending, isNull);
      f.writer = null;
      await c.request(c.snapshot!.models.single, schedule: true);
      expect(f.posts.last.body['expectedRevision'], 2);
      expect(
        f.posts.last.body['requestId'],
        isNot(f.posts.first.body['requestId']),
      );
    },
  );
  test(
    'forbidden selection/actions and automatic revert cannot be changed',
    () async {
      final f = Fake();
      f.value['models'][0]['request']['allowed'] = false;
      f.value['next'] = {'kind': 'revert'};
      f.value['actions']['unschedule']['allowed'] = true;
      final c = controller(f);
      addTearDown(c.dispose);
      await c.refresh();
      await c.request(c.snapshot!.models.single, schedule: true);
      await c.action('retry');
      await c.action('cancel');
      await c.action('unschedule');
      expect(f.posts, isEmpty);
    },
  );
  test('stale out of order and post-dispose reads are ignored', () async {
    final f = Fake();
    final c = controller(f);
    final old = Completer<KovaHttpResponse>();
    f.getter = () => old.future;
    final first = c.refresh();
    f.getter = null;
    f.value = state(revision: 4);
    await c.refresh();
    old.complete(KovaHttpResponse(200, jsonEncode(state())));
    await first;
    expect(c.snapshot!.revision, 4);
    final late = Completer<KovaHttpResponse>();
    f.getter = () => late.future;
    final read = c.refresh();
    c.dispose();
    late.complete(KovaHttpResponse(200, jsonEncode(state(revision: 8))));
    await read;
    expect(c.snapshot!.revision, 4);
  });
  test(
    'failed GET disables writes while preserving marked historical view',
    () async {
      final f = Fake();
      final c = controller(f);
      addTearDown(c.dispose);
      await c.refresh();
      f.getter = () async => throw TimeoutException('offline');
      await c.refresh();
      expect(c.fresh, false);
      await c.request(c.snapshot!.models.single, schedule: true);
      expect(f.posts, isEmpty);
    },
  );
  test('cancel retry unschedule have separate paths and job IDs', () async {
    final f = Fake();
    f.value['job'] = {
      'jobId': 'job',
      'phase': 'paused',
      'receivedBytes': 10,
      'totalBytes': null,
    };
    for (final a in ['cancel', 'retry', 'unschedule']) {
      f.value['actions'][a]['allowed'] = true;
    }
    final c = controller(f);
    addTearDown(c.dispose);
    await c.refresh();
    for (final a in ['cancel', 'retry', 'unschedule']) {
      await c.action(a);
    }
    expect(f.posts.map((p) => p.path), [
      '/v1/models/cancel',
      '/v1/models/retry',
      '/v1/models/unschedule',
    ]);
    expect(f.posts.first.body['jobId'], 'job');
    expect(f.posts.last.body.containsKey('jobId'), false);
  });
  test('unknown totals and unsynced timestamps are not invented', () {
    expect(
      progress({
        'progressKnown': false,
        'totalBytes': null,
        'receivedBytes': 10,
      }),
      null,
    );
    expect(modelTime({'unixMs': 1700000000000, 'unixSynced': false}), '시각 미확인');
    expect(modelTime({'unixMs': 1700000000000}), '시각 미확인');
    expect(verdictText('pending_confirm'), contains('아직 적용 완료 아님'));
    expect(verdictText('reverted'), contains('복귀'));
    expect(verdictText('new_state'), '적용 상태 미확인');
  });
  test('malformed schema or duplicate catalog rejected', () {
    final raw = state();
    raw['models'].add(raw['models'][0]);
    expect(() => ModelSnapshot(raw), throwsFormatException);
    expect(() => ModelSnapshot({'schemaVersion': 2}), throwsFormatException);
  });
  testWidgets(
    'screen GET-only shows applied verdict and next separate, no automatic download',
    (t) async {
      final f = Fake();
      final c = controller(f);
      await t.pumpWidget(
        MaterialApp(home: ModelSelectionScreen(controller: c)),
      );
      await t.pumpAndSettle();
      expect(find.text('적용됨'), findsOneWidget);
      expect(find.text('예약 없음'), findsOneWidget);
      expect(f.posts, isEmpty);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
  testWidgets(
    'paused download renders indefinite progress and hash failure starts fresh request',
    (t) async {
      final f = Fake();
      f.value['job'] = {
        'jobId': 'job',
        'modelId': 'candidate',
        'phase': 'paused',
        'receivedBytes': 20,
        'totalBytes': null,
        'progressKnown': false,
        'pause': {'reason': 'onroad', 'autoResume': true},
        'error': {'code': 'sha256_mismatch'},
      };
      final c = controller(f);
      await t.pumpWidget(
        MaterialApp(home: ModelSelectionScreen(controller: c)),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('일시정지 · 실패 아님'), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        null,
      );
      await t.drag(find.byType(ListView), const Offset(0, -900));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('처음부터 받기'), findsOneWidget);
      expect(f.posts, isEmpty);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
  testWidgets('suspend resume during POST restores GET polling and actions', (
    t,
  ) async {
    final f = Fake();
    final c = ModelsController(ModelsClient('http://127.0.0.1:8082', f));
    addTearDown(c.dispose);
    await c.refresh();
    final response = Completer<KovaHttpResponse>();
    f.writer = () => response.future;
    final write = c.request(c.snapshot!.models.single, schedule: true);
    expect(c.busy, true);
    c.suspend();
    await c.refresh(); // lifecycle resumed while POST is still busy
    expect(f.gets.length, 1);
    response.complete(const KovaHttpResponse(202, '{"revision":2}'));
    await write;
    expect(f.gets.length, 2);
    expect(c.canAct, true);
    await t.pump(const Duration(seconds: 31));
    expect(f.gets.length, 3);
    expect(f.posts.length, 1);
    c.suspend(); // cancel the verified polling timer before widget invariants
  });
  test(
    'POST completing while suspended does not restart until resume',
    () async {
      final f = Fake(), c = controller(Fake());
      c.dispose();
      final v = controller(f);
      addTearDown(v.dispose);
      await v.refresh();
      final response = Completer<KovaHttpResponse>();
      f.writer = () => response.future;
      final write = v.request(v.snapshot!.models.single, schedule: true);
      v.suspend();
      response.complete(const KovaHttpResponse(202, '{"revision":2}'));
      await write;
      expect(f.gets.length, 1);
      expect(v.canAct, false);
      await v.refresh();
      expect(v.canAct, true);
      expect(f.gets.length, 2);
    },
  );
  for (final reply in [
    const KovaHttpResponse(502, '<html>Bad gateway</html>'),
    const KovaHttpResponse(503, '{"error":{"code":"models_unavailable"}}'),
    const KovaHttpResponse(200, '<html>lost result</html>'),
    const KovaHttpResponse(202, '{}'),
  ]) {
    test(
      'ambiguous ${reply.statusCode} ${reply.body} retains exact user-only replay',
      () async {
        final f = Fake();
        final c = controller(f);
        addTearDown(c.dispose);
        await c.refresh();
        f.writer = () async {
          f.value = state(revision: 22); // server could already have committed
          return reply;
        };
        await c.request(c.snapshot!.models.single, schedule: true);
        expect(c.pending, isNotNull);
        expect(c.canAct, false);
        expect(c.snapshot!.revision, 22);
        await c.refresh();
        c.suspend();
        await c.refresh();
        expect(f.posts.length, 1);
        f.writer = null;
        await c.resend();
        expect(f.posts.length, 2);
        expect(f.posts.last.body, f.posts.first.body);
        expect(c.pending, isNull);
      },
    );
  }
  test(
    'failure enum mapping is explicit and revert_failed never promises recovery',
    () {
      expect(
        failureText({
          'thisIgnition': 'same_model_continues',
          'nextIgnition': 'previous_model',
        }, 'failed'),
        '이번 시동: 현재 모델 유지 / 다음 시동: 이전 모델 복귀 예정',
      );
      expect(
        failureText({'thisIgnition': 'small_model'}, 'failed'),
        '이번 시동: 작은 모델 전환 / 다음 시동: 미확인',
      );
      expect(
        failureText({
          'thisIgnition': 'unknown',
          'nextIgnition': 'unknown',
        }, 'failed'),
        '이번 시동: 미확인 (unknown) / 다음 시동: 미확인 (unknown)',
      );
      expect(
        failureText({
          'thisIgnition': 'small_model',
          'nextIgnition': 'previous_model',
        }, 'revert_failed'),
        isNot(contains('복귀 예정')),
      );
    },
  );
  testWidgets(
    'unknown failure enums render unknown rather than small model or previous',
    (t) async {
      final f = Fake();
      f.value['apply'] = {
        'state': 'failed',
        'verdict': 'failed',
        'failure': {
          'thisIgnition': 'future_mode',
          'nextIgnition': 'future_next',
        },
      };
      final c = controller(f);
      await t.pumpWidget(
        MaterialApp(home: ModelSelectionScreen(controller: c)),
      );
      await t.pumpAndSettle();
      expect(
        find.text('이번 시동: 미확인 (future_mode) / 다음 시동: 미확인 (future_next)'),
        findsOneWidget,
      );
      expect(find.textContaining('이번 시동: 작은 모델'), findsNothing);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
  testWidgets('all unselectable reasons are translated and displayed', (
    t,
  ) async {
    final f = Fake();
    f.value['models'][0]['selectable'] = false;
    f.value['models'][0]['request'] = {
      'allowed': false,
      'reason': 'license_unknown',
    };
    f.value['models'][0]['unselectableReasons'] = [
      'license_unknown',
      'runtime_unverified',
      'nav_inputs_unsupported',
    ];
    final c = controller(f);
    await t.pumpWidget(MaterialApp(home: ModelSelectionScreen(controller: c)));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView), const Offset(0, -1200));
    await t.pumpAndSettle();
    for (final reason in ['사용 조건 미확인', '실행 환경 호환성 미확인', '지도 입력 미지원']) {
      expect(find.text(reason), findsOneWidget);
    }
    expect(f.posts, isEmpty);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });
  for (final capability in [null, false, true]) {
    for (final mixed in [false, true]) {
      test(
        'metered capability $capability mixed blockers $mixed is fail closed',
        () async {
          final f = Fake();
          meteredState(f, capability: capability, mixed: mixed);
          final c = controller(f);
          addTearDown(c.dispose);
          await c.refresh();
          final choice = c.snapshot!.models.single;
          expect(choice.allowed, false);
          expect(choice.meteredConsentAllowed, capability == true && !mixed);
          await c.request(choice, schedule: false);
          expect(f.posts, isEmpty);
          await c.request(choice, schedule: false, allowMetered: true);
          expect(f.posts.length, capability == true && !mixed ? 1 : 0);
          if (f.posts.isNotEmpty) {
            expect(f.posts.single.body['allowMetered'], true);
            expect(f.posts.single.body['schedule'], false);
          }
        },
      );
    }
  }
  test('metered consent rechecks latest snapshot after dialog', () async {
    final f = Fake();
    meteredState(f, capability: true);
    final c = controller(f);
    addTearDown(c.dispose);
    await c.refresh();
    final oldChoice = c.snapshot!.models.single;
    meteredState(f, capability: true, mixed: true);
    f.value['revision'] = 2;
    await c.refresh();
    await c.request(oldChoice, schedule: true, allowMetered: true);
    expect(f.posts, isEmpty);
  });
  test('normal request never grants metered permission', () async {
    final f = Fake();
    final c = controller(f);
    addTearDown(c.dispose);
    await c.refresh();
    await c.request(
      c.snapshot!.models.single,
      schedule: true,
      allowMetered: true,
    );
    expect(f.posts, isEmpty);
    await c.request(c.snapshot!.models.single, schedule: true);
    expect(f.posts.single.body['allowMetered'], false);
  });
  for (final consent in [false, true]) {
    testWidgets('metered dialog explicit consent $consent alone allows POST', (
      t,
    ) async {
      final f = Fake();
      meteredState(f, capability: true);
      final c = controller(f);
      await t.pumpWidget(
        MaterialApp(home: ModelSelectionScreen(controller: c)),
      );
      await t.pumpAndSettle();
      await t.drag(find.byType(ListView), const Offset(0, -1200));
      await t.pumpAndSettle();
      await t.tap(find.text('받기만'));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      await t.tap(find.text('확인'));
      await t.pumpAndSettle();
      expect(find.text('데이터 요금 망 사용 동의'), findsOneWidget);
      expect(f.posts, isEmpty);
      await t.tap(find.text(consent ? '확인' : '돌아가기'));
      await t.pumpAndSettle();
      expect(f.posts.length, consent ? 1 : 0);
      if (consent) expect(f.posts.single.body['allowMetered'], true);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    });
  }
}

void meteredState(Fake f, {bool? capability, bool mixed = false}) {
  f.value = state();
  final m = f.value['models'][0];
  m['selectable'] = false;
  m['request'] = {
    'allowed': false,
    'reason': 'metered_network',
    'meteredConsentAllowed': ?capability,
  };
  m['unselectableReasons'] = ['metered_network', if (mixed) 'license_unknown'];
}
