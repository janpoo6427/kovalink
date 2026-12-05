// Pull uses the same mutationEnabled gate as switch/reset. A legacy
// pullEnabled flag cannot override a current mutation denial.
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
const _park = 'P단에 두고 정지한 뒤 조향·종방향을 풀고, 콤마가 다른 업데이트를 하지 않을 때 바꿀 수 있어요.';

KovaGitPlan _plan({
  String branch = 'master',
  String? beforeBranch = 'master',
  KovaGitOperation operation = KovaGitOperation.switchBranch,
  bool mutationEnabled = true,
}) => KovaGitPlan(
  operation: operation,
  branch: branch,
  commit: 'b' * 40,
  branchHead: 'b' * 40,
  beforeHead: 'a' * 40,
  beforeBranch: beforeBranch,
  dirty: false,
  requiresRestart: true,
  changedFileCount: 3,
  planDigest: 'c' * 64,
  mutationEnabled: mutationEnabled,
);

KovaGitStatus _driving({bool pullEnabled = true, String? block}) =>
    KovaGitStatus.fromJson({
      'branch': 'master',
      'head': 'a' * 40,
      'dirty': false,
      'mutationEnabled': false,
      'mutationBlock': block ?? 'parkedOrUpdaterBusy',
      'pullEnabled': pullEnabled,
    });

void main() {
  group('models', () {
    test('status says whether the comma takes a pull now', () {
      final status = _driving();
      expect(status.pullEnabled, isTrue);
      expect(status.pullSupported, isTrue);
      final old = KovaGitStatus.fromJson({
        'branch': 'master',
        'head': 'a' * 40,
        'dirty': false,
        'mutationEnabled': false,
      });
      expect(old.pullEnabled, isFalse);
      expect(old.pullSupported, isFalse);
    });

    test('a pull is a switch to the branch the comma is on', () {
      expect(_plan().isPull, isTrue);
      expect(_plan(branch: _shadow).isPull, isFalse);
      expect(_plan(beforeBranch: null).isPull, isFalse);
      expect(_plan(operation: KovaGitOperation.reset).isPull, isFalse);
    });
  });

  group('why 적용 is off', () {
    test('all applies need mutationEnabled even with legacy pullEnabled', () {
      final status = _driving();
      expect(kovaApplyBlockReason(status, _plan()), _park);
      expect(
        kovaApplyBlockReason(
          status,
          _plan(branch: _shadow, mutationEnabled: false),
        ),
        _park,
      );
      expect(
        kovaApplyBlockReason(
          status,
          _plan(operation: KovaGitOperation.reset, mutationEnabled: false),
        ),
        _park,
      );
      expect(kovaApplyBlockReason(status, null), _park);
    });

    test('a pull still needs the registered phone and an idle updater', () {
      expect(
        kovaApplyBlockReason(
          _driving(pullEnabled: false, block: 'authorization'),
          _plan(mutationEnabled: false),
        ),
        '등록한 휴대폰으로 연결해야 바꿀 수 있어요.',
      );
      expect(
        kovaApplyBlockReason(
          _driving(pullEnabled: false),
          _plan(mutationEnabled: false),
        ),
        _park,
      );
    });

    test('a kovapilot without pull keeps its Park reason', () {
      final old = KovaGitStatus.fromJson({
        'branch': 'master',
        'head': 'a' * 40,
        'dirty': false,
        'mutationEnabled': false,
        'mutationBlock': 'parkedOrUpdaterBusy',
      });
      expect(kovaApplyBlockReason(old, _plan(mutationEnabled: false)), _park);
      // Even if a preview said yes, the old status decides.
      expect(kovaApplyBlockReason(old, _plan()), _park);
    });
  });

  group('screen', () {
    Future<(FakeKovaGitGateway, KovaGitController)> open(
      WidgetTester tester, {
      void Function(FakeKovaGitGateway gateway)? setup,
    }) async {
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final gateway = FakeKovaGitGateway.sample();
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
              now: DateTime(2026, 11, 26, 16),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (gateway, controller);
    }

    FilledButton applyButton(WidgetTester tester) =>
        tester.widget<FilledButton>(find.byKey(const ValueKey('git-apply')));

    void driving(FakeKovaGitGateway g) => g
      ..applyEnabled = false
      ..mutationBlock = 'parkedOrUpdaterBusy'
      ..pullEnabled = true
      ..head = g.commitOf('master').parents.first;

    testWidgets('pull is blocked while driving, then repreviewed at a stop', (
      tester,
    ) async {
      final (gateway, controller) = await open(tester, setup: driving);
      expect(find.text('지금은 미리보기만 할 수 있어요. $_park'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-branch-$_shadow')));
      await tester.pumpAndSettle();
      expect(applyButton(tester).onPressed, isNull);
      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('git-branch-master')));
      await tester.pumpAndSettle();
      expect(applyButton(tester).onPressed, isNull);
      expect(gateway.applyCalls, 0);
      gateway.applyEnabled = true;
      await tester.tap(find.text('다시 물어보기'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('git-apply-ready')), findsOneWidget);
      expect(applyButton(tester).onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey('git-apply')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('콤마가 새 버전을 받기 시작했어요.'), findsOneWidget);
      expect(gateway.applies.single['branch'], 'master');
      expect(gateway.maintenance!['commit'], gateway.commitOf('master').sha);

      // The comma moves to it on its next start; that ends the follow-up.
      gateway.install();
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(gateway.head, gateway.commitOf('master'));
    });

    testWidgets('an older kovapilot still waits for Park to pull', (
      tester,
    ) async {
      final (gateway, _) = await open(
        tester,
        setup: (g) => g
          ..applyEnabled = false
          ..mutationBlock = 'parkedOrUpdaterBusy'
          ..head = g.commitOf('master').parents.first,
      );
      expect(find.text('지금은 미리보기만 할 수 있어요. $_park'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-branch-master')));
      await tester.pumpAndSettle();
      expect(applyButton(tester).onPressed, isNull);
      expect(gateway.applyCalls, 0);
    });
  });
}
