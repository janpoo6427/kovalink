// An older commit picked from KovaLink stays (janpoo6427 2026-11-30, decision
// B): the preview says the automatic update stops, the version screen shows
// "고정됨: commit · 자동 업데이트 멈춤", and picking the head again clears it.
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

void main() {
  group('models', () {
    test('status reads the pin, an older comma has none', () {
      final pinned = KovaGitStatus.fromJson({
        'head': 'a' * 40,
        'branch': 'master-jh',
        'dirty': false,
        'inPlace': true,
        'pinned': {'commit': 'a' * 40, 'branch': 'master-jh'},
      });
      expect(pinned.pinned, isTrue);
      expect(pinned.pinnedCommit, 'a' * 40);
      expect(pinned.pinnedBranch, 'master-jh');
      for (final pin in [
        null,
        'x',
        {'commit': 'short'},
      ]) {
        final none = KovaGitStatus.fromJson({
          'head': 'a' * 40,
          'dirty': false,
          'inPlace': true,
          'pinned': pin,
        });
        expect(none.pinned, isFalse, reason: '$pin');
      }
      expect(
        KovaGitStatus.fromJson({'head': 'a' * 40, 'dirty': false}).pinned,
        isFalse,
      );
    });

    test('plan says whether it pins and whether that commit keeps the pin', () {
      Map<String, Object?> plan(Map<String, Object?> extra) => {
        'operation': 'reset',
        'branch': 'master-jh',
        'commit': 'c' * 40,
        'branchHead': 'd' * 40,
        'beforeHead': 'a' * 40,
        'dirty': false,
        'requiresRestart': true,
        'changedFileCount': 3,
        'planDigest': 'e' * 64,
        'inPlace': true,
        ...extra,
      };
      final pins = KovaGitPlan.fromJson(
        plan({'pins': true, 'pinHonored': false}),
      );
      expect(pins.pins, isTrue);
      expect(pins.pinHonored, isFalse);
      final old = KovaGitPlan.fromJson(plan({}));
      expect(old.pins, isFalse);
      expect(old.pinHonored, isTrue);
    });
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
              now: DateTime(2026, 11, 30, 20),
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

    Future<void> applyAndChange(
      WidgetTester tester,
      FakeKovaGitGateway gateway,
    ) async {
      await tester.tap(find.byKey(const ValueKey('git-apply')));
      await frames(tester);
      gateway.changeInPlace();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      if (find.byKey(const ValueKey('git-changed-ok')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('git-changed-ok')));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('an older commit is pinned, the head unpins', (tester) async {
      final (gateway, _) = await open(tester);
      expect(find.byKey(const ValueKey('git-pinned')), findsNothing);
      final older = fakeSha('master-27');
      final row = find.byKey(ValueKey('git-commit-$older'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('git-plan-pins')), findsOneWidget);
      expect(find.text('이 커밋으로 고정되며 자동 업데이트가 중지돼요.'), findsOneWidget);
      expect(find.byKey(const ValueKey('git-plan-pin-unknown')), findsNothing);
      await applyAndChange(tester, gateway);
      expect(find.byKey(const ValueKey('git-pinned')), findsOneWidget);
      expect(find.text('고정됨:'), findsOneWidget);
      expect(find.text('· 자동 업데이트 중지'), findsOneWidget);

      // The head of the branch again: the pin is gone.
      await tester.tap(find.byKey(const ValueKey('git-branch-master')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('git-plan-pins')), findsNothing);
      await applyAndChange(tester, gateway);
      expect(gateway.pinnedCommit, isNull);
      expect(find.byKey(const ValueKey('git-pinned')), findsNothing);
      gateway.maintenance = {...gateway.maintenance!, 'phase': 'installed'};
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a commit that does not keep the pin is warned', (
      tester,
    ) async {
      await open(tester, setup: (g) => g.pinHonored = false);
      final older = fakeSha('master-27');
      final row = find.byKey(ValueKey('git-commit-$older'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('git-plan-pin-unknown')),
        findsOneWidget,
      );
    });
  });
}
