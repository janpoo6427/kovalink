// A kovapilot from 2026-11-30 changes its folder in place (janpoo6427
// 2026-11-30): any vehicle state, local edits removed, an older commit of
// another branch in one change, then "바뀜: branch / commit" and a restart
// asked only in Park (decision 1 A), and what came back after the restart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/kovapilot_git/kovapilot_version_screen.dart';
import 'package:kovalink/src/kovapilot_git/git_client.dart';
import 'package:kovalink/src/kovapilot_git/git_controller.dart';
import 'package:kovalink/src/kovapilot_git/git_models.dart';

import 'support/fake_kova_git_gateway.dart';

const _endpoint = 'http://192.168.0.40:8082';
const _shadow = 'feature/longitudinal-shadow';

void main() {
  group('models', () {
    test('an in-place comma: Park, local edits, a waiting change is not busy', () {
      final status = KovaGitStatus.fromJson({
        'branch': 'master',
        'head': 'a' * 40,
        'dirty': true,
        'dirtyCount': 2,
        'dirtyFiles': ['a.py', 'b.py'],
        'mutationEnabled': true,
        'inPlace': true,
        'parked': false,
        'maintenance': {'phase': 'staged', 'branch': 'x', 'commit': 'b' * 40},
      });
      expect(status.inPlace, isTrue);
      expect(status.parked, isFalse);
      expect(status.dirtyFiles, ['a.py', 'b.py']);
      expect(status.dirtyCount, 2);
      expect(status.applying, isFalse);
      for (final phase in ['queued', 'verifying']) {
        final busy = KovaGitStatus.fromJson({
          'head': 'a' * 40,
          'dirty': false,
          'inPlace': true,
          'maintenance': {'phase': phase, 'branch': 'x'},
        });
        expect(busy.applying, isTrue, reason: phase);
      }
      // An older comma keeps a staged update busy.
      final old = KovaGitStatus.fromJson({
        'head': 'a' * 40,
        'dirty': false,
        'maintenance': {'phase': 'staged', 'branch': 'x'},
      });
      expect(old.applying, isTrue);
      expect(old.inPlace, isFalse);
      expect(old.parked, isNull);
    });

    test('rolled back carries why and from where', () {
      final m = KovaGitMaintenance.fromJson({
        'phase': 'rolledBack',
        'branch': 'master',
        'commit': 'a' * 40,
        'reason': 'startTimeout',
        'rolledBackFrom': 'b' * 40,
        'detail': ['ui', 7],
      });
      expect(m.phase, KovaGitMaintenancePhase.rolledBack);
      expect(m.rolledBackFrom, 'b' * 40);
      expect(m.detail, ['ui']);
      expect(
        kovaRollbackText(m),
        '새 버전이 3분 안에 제대로 켜지지 않아서(멈춘 프로그램: ui) 이전 판으로 되돌렸어요. 문제 판: ${shortCommit('b' * 40)}',
      );
      expect(
        kovaRollbackText(
          const KovaGitMaintenance(
            phase: KovaGitMaintenancePhase.rolledBack,
            branch: 'master',
            reason: 'buildFailed',
          ),
        ),
        '새 버전이 빌드되지 않아서 이전 판으로 되돌렸어요.',
      );
    });

    test('an in-place preview keeps 적용 on with local edits', () {
      final plan = KovaGitPlan.fromJson({
        'operation': 'reset',
        'branch': _shadow,
        'commit': 'c' * 40,
        'branchHead': 'd' * 40,
        'beforeHead': 'a' * 40,
        'beforeBranch': 'master',
        'dirty': true,
        'dirtyCount': 1,
        'dirtyFiles': ['a.py'],
        'requiresRestart': true,
        'mutationEnabled': true,
        'changedFileCount': 3,
        'planDigest': 'e' * 64,
        'inPlace': true,
        'guarded': false,
      });
      expect(plan.inPlace && !plan.guarded, isTrue);
      final status = KovaGitStatus.fromJson({
        'head': 'a' * 40,
        'branch': 'master',
        'dirty': true,
        'mutationEnabled': true,
        'inPlace': true,
      });
      expect(kovaApplyBlockReason(status, plan), isNull);
      expect(kovaMutationBlockText('updaterBusy'), '콤마가 다른 업데이트나 바꾸기를 하고 있어요. 끝난 뒤 바꿀 수 있어요.');
    });
  });

  test('client asks for another branch history', () async {
    final gateway = FakeKovaGitGateway.sample()..inPlace = true;
    final client = KovaGitClient(Uri.parse(_endpoint), transport: gateway);
    final page = await client.log(limit: 5, branch: _shadow);
    expect(page.entries.first.commit, gateway.commitOf(_shadow).sha);
    expect(
      Uri.parse('http://x${gateway.requests.last}').queryParameters,
      {'limit': '5', 'cursor': '0', 'branch': _shadow},
    );
  });

  group('screen', () {
    Future<(FakeKovaGitGateway, KovaGitController)> open(
      WidgetTester tester, {
      void Function(FakeKovaGitGateway gateway)? setup,
    }) async {
      tester.view.physicalSize = const Size(1280, 900) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final gateway = FakeKovaGitGateway.sample()
        ..applyEnabled = true
        ..inPlace = true
        ..restartEnabled = true;
      setup?.call(gateway);
      final controller = KovaGitController(
        clientFactory: (e) => KovaGitClient.tryCreate(e, transport: gateway),
        followInterval: const Duration(seconds: 3),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: KovaLinkApp.theme(Brightness.dark),
          home: KovaPage(
            title: 'kovapilot 버전',
            backTooltip: KovaRoutes.backToSettings,
            child: KovapilotVersionScreen(
              endpoint: _endpoint,
              controller: controller,
              now: DateTime(2026, 11, 30, 19),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (gateway, controller);
    }

    Future<void> frames(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets(
      'an older commit of another branch while driving, then restart in Park',
      (tester) async {
        final (gateway, controller) = await open(
          tester,
          setup: (g) => g
            ..dirty = true
            ..dirtyFiles = ['openpilot/selfdrive/x.py'],
        );
        expect(find.textContaining('콤마 폴더가 바로 그 버전으로 바뀌어요(주행 중에도)'), findsOneWidget);
        // History of another branch, then its older commit.
        await tester.tap(find.byKey(const ValueKey('git-history-branch')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('‘$_shadow’ 브랜치 기록').last);
        await tester.pumpAndSettle();
        expect(controller.historyBranch, _shadow);
        expect(
          Uri.parse('http://x${gateway.requests.last}').queryParameters['branch'],
          _shadow,
        );
        final older = fakeSha('shadow-0');
        await tester.tap(find.byKey(ValueKey('git-commit-$older')));
        await tester.pumpAndSettle();
        expect(find.text('‘$_shadow’ 브랜치의 이 커밋으로 한 번에 가요.'), findsOneWidget);
        expect(
          find.textContaining('콤마에서 바뀐 파일 1개는 지워지고 바뀌어요(보관 없음): openpilot/selfdrive/x.py'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('git-plan-unguarded')), findsNothing);
        final apply = tester.widget<FilledButton>(find.byKey(const ValueKey('git-apply')));
        expect(apply.onPressed, isNotNull);
        await tester.tap(find.byKey(const ValueKey('git-apply')));
        await frames(tester);
        expect(find.text('콤마가 바꾸기를 시작했어요.'), findsOneWidget);
        expect(gateway.applies.single['branch'], _shadow);
        expect(gateway.applies.single['commit'], older);
        final short = shortCommit(older);
        expect(find.text('‘$_shadow’ 브랜치의 $short 커밋으로 바꾸고 있어요.'), findsOneWidget);

        // Changed while driving: what changed, and restart in Park.
        gateway.changeInPlace();
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('git-changed-dialog')), findsOneWidget);
        expect(find.text('바뀜: $_shadow / $short'), findsWidgets);
        expect(find.textContaining('P단에서 재부팅하세요.'), findsWidgets);
        expect(find.byKey(const ValueKey('git-changed-later')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('git-changed-ok')));
        await tester.pumpAndSettle();
        expect(gateway.restartCalls, 0);
        expect(find.byKey(const ValueKey('git-maintenance-staged')), findsOne);
        expect(find.byKey(const ValueKey('git-restart-staged')), findsNothing);

        // In Park it asks again.
        gateway.parked = true;
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('git-changed-dialog')), findsOneWidget);
        expect(find.textContaining('지금 재부팅할까요?'), findsOneWidget);
        expect(find.byKey(const ValueKey('git-restart-staged')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('git-changed-ok')));
        await tester.pumpAndSettle();
        expect(gateway.restartCalls, 1);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(seconds: 3));
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('git-maintenance-installed')), findsOne);
      },
    );

    testWidgets('a restart not taken in Park is not sent', (tester) async {
      final (gateway, _) = await open(tester);
      await tester.tap(find.byKey(const ValueKey('git-branch-$_shadow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('git-apply')));
      await frames(tester);
      gateway
        ..changeInPlace()
        ..parked = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.textContaining('지금 재부팅할까요?'), findsOneWidget);
      // It left Park before the answer.
      gateway.parked = false;
      await tester.tap(find.byKey(const ValueKey('git-changed-ok')));
      await tester.pumpAndSettle();
      expect(gateway.restartCalls, 0);
      expect(find.text('P단에서 재부팅하세요. P단에 두면 다시 물어볼게요.'), findsOneWidget);
      gateway.maintenance = {...gateway.maintenance!, 'phase': 'installed'};
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a commit that cannot go back by itself is warned', (
      tester,
    ) async {
      await open(tester, setup: (g) => g.guarded = false);
      await tester.tap(find.byKey(const ValueKey('git-branch-release/stable')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('git-plan-unguarded')), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(const ValueKey('git-apply'))).onPressed,
        isNotNull,
      );
    });

    testWidgets('going back after a restart says why', (tester) async {
      await open(
        tester,
        setup: (g) => g.rollBack(
          'buildFailed',
          g.commitOf('master'),
          'master',
        ),
      );
      expect(find.byKey(const ValueKey('git-maintenance-rolledBack')), findsOne);
      final short = shortCommit(fakeSha('master-29'));
      expect(find.text('이전 판으로 되돌림: master / $short'), findsOneWidget);
      expect(find.textContaining('새 버전이 빌드되지 않아서'), findsOneWidget);
    });
  });
}
