// kovalink_review_fixes (비서실장님 12/17 01:44 검토 L2): the app's kovapilot
// version screen reads only - restarting the comma is on kovaweb. An older
// comma still says restartEnabled with an in-place change staged; the screen
// then neither asks "지금 재부팅" by itself nor sends a restart, also when it
// became read-only while a restart question was open. The fake gateway answers
// like that older comma (restartEnabled true, POST /v1/device/restart 202);
// a real older comma is not checked here.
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
const _kovawebText = '버전 변경과 재부팅은 콤마 설정 웹(kovaweb)에서 해 주세요.';

/// An older comma (in place, restart allowed) with a change to [_shadow]
/// accepted and in [phase].
FakeKovaGitGateway _olderComma(String phase) {
  final gateway = FakeKovaGitGateway.sample()
    ..applyEnabled = true
    ..inPlace = true
    ..restartEnabled = true;
  gateway.maintenance = {
    'operation': 'switch',
    'branch': _shadow,
    'commit': gateway.commitOf(_shadow).sha,
    'branchHead': gateway.commitOf(_shadow).sha,
    'beforeHead': gateway.commitOf('master').sha,
    'beforeBranch': 'master',
    'phase': phase,
  };
  return gateway;
}

KovaGitController _controller(FakeKovaGitGateway gateway) {
  final controller = KovaGitController(
    clientFactory: (e) => KovaGitClient.tryCreate(e, transport: gateway),
    followInterval: const Duration(seconds: 3),
  );
  addTearDown(controller.dispose);
  return controller;
}

void _view(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

/// A change being downloaded keeps a progress animation running, so a fixed
/// number of frames instead of settling (as kovapilot_git_in_place_test).
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The screen on its own; [readOnly] can change while it is open.
Future<void> _pumpScreen(
  WidgetTester tester,
  KovaGitController controller,
  ValueNotifier<bool> readOnly,
) async {
  _view(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: KovaLinkApp.theme(Brightness.dark),
      home: KovaPage(
        title: 'kovapilot 버전',
        backTooltip: KovaRoutes.backToSettings,
        child: ValueListenableBuilder<bool>(
          valueListenable: readOnly,
          builder: (context, value, _) => KovapilotVersionScreen(
            endpoint: _endpoint,
            controller: controller,
            now: DateTime(2026, 11, 30, 19),
            readOnly: value,
          ),
        ),
      ),
    ),
  );
  await _frames(tester);
}

int _restartPosts(FakeKovaGitGateway gateway) =>
    gateway.requests.where((p) => p == '/v1/device/restart').length;

/// The comma came back on the change: the screen stops following it.
Future<void> _finish(WidgetTester tester, FakeKovaGitGateway gateway) async {
  gateway.maintenance = {...gateway.maintenance!, 'phase': 'installed'};
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  testWidgets('read-only copy does not offer preview or application', (
    tester,
  ) async {
    final gateway = FakeKovaGitGateway.sample()..applyEnabled = true;
    final controller = _controller(gateway);
    final readOnly = ValueNotifier(true);
    addTearDown(readOnly.dispose);
    await _pumpScreen(tester, controller, readOnly);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kovaweb-card')), findsOneWidget);
    expect(find.textContaining('브랜치를 선택해 변경'), findsNothing);
    expect(find.textContaining('커밋을 선택해 변경'), findsNothing);
    expect(find.textContaining('지금은 미리보기만'), findsNothing);
    expect(_restartPosts(gateway), 0);
    expect(gateway.applyCalls, 0);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('the app screen on an older comma: queued then staged with '
      'restart allowed, and allowed again after D+brake - nothing is asked or '
      'sent', (tester) async {
    _view(tester);
    final gateway = _olderComma('queued');
    final controller = _controller(gateway);
    await tester.pumpWidget(
      MaterialApp(
        theme: KovaLinkApp.theme(Brightness.dark),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              KovapilotVersionScreen.route(
                endpoint: _endpoint,
                controller: controller,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _frames(tester);
    // The app's route is the read-only screen.
    expect(
      tester
          .widget<KovapilotVersionScreen>(find.byType(KovapilotVersionScreen))
          .readOnly,
      isTrue,
    );
    expect(controller.downloading, isTrue);
    final asked = controller.restartAsk;

    // queued -> staged in place, restart allowed: the older screen asks here.
    gateway.changeInPlace();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(
      controller.status?.maintenance?.phase,
      KovaGitMaintenancePhase.staged,
    );
    expect(controller.status?.restartEnabled, isTrue);
    expect(controller.restartAsk, asked + 1);
    expect(find.byKey(const ValueKey('git-changed-dialog')), findsNothing);
    expect(find.textContaining('지금 재부팅'), findsNothing);
    expect(
      find.byKey(const ValueKey('git-maintenance-staged')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('git-restart-staged')), findsNothing);

    // Restart withdrawn, then allowed again (D+brake): asked again before.
    gateway.restartEnabled = false;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    gateway.restartEnabled = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(controller.restartAsk, asked + 2);
    expect(find.byKey(const ValueKey('git-changed-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('git-restart-staged')), findsNothing);

    expect(gateway.restartCalls, 0);
    expect(_restartPosts(gateway), 0);
    await _finish(tester, gateway);
    expect(gateway.restartCalls, 0);
  });

  testWidgets('a restart question open when the screen becomes read-only '
      'sends nothing when answered 지금 재부팅', (tester) async {
    final gateway = _olderComma('queued');
    final controller = _controller(gateway);
    final readOnly = ValueNotifier(false);
    await _pumpScreen(tester, controller, readOnly);
    gateway.changeInPlace();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    // The older (not read-only) screen asks.
    expect(find.byKey(const ValueKey('git-changed-dialog')), findsOneWidget);
    expect(find.textContaining('새 버전을 실행하려면 재부팅이 필요해요'), findsOneWidget);

    readOnly.value = true;
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('git-changed-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('git-changed-dialog')), findsNothing);
    expect(gateway.restartCalls, 0);
    expect(_restartPosts(gateway), 0);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(_kovawebText),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('git-restart-staged')), findsNothing);
    await _finish(tester, gateway);
    expect(gateway.restartCalls, 0);
  });

  testWidgets('the restart confirmation open when the screen becomes '
      'read-only sends nothing when confirmed', (tester) async {
    // Staged before the screen opened: no automatic question, the button.
    final gateway = _olderComma('staged');
    final controller = _controller(gateway);
    final readOnly = ValueNotifier(false);
    await _pumpScreen(tester, controller, readOnly);
    expect(find.byKey(const ValueKey('git-changed-dialog')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('git-restart-staged')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('git-restart-dialog')), findsOneWidget);

    readOnly.value = true;
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('git-restart-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('git-restart-dialog')), findsNothing);
    expect(gateway.restartCalls, 0);
    expect(_restartPosts(gateway), 0);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(_kovawebText),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('git-restart-staged')), findsNothing);
    await _finish(tester, gateway);
    expect(gateway.restartCalls, 0);
  });

  testWidgets('read-only from the start with a staged change and restart '
      'allowed: no restart button and nothing sent', (tester) async {
    final gateway = _olderComma('staged');
    final controller = _controller(gateway);
    await _pumpScreen(tester, controller, ValueNotifier(true));
    expect(
      find.byKey(const ValueKey('git-maintenance-staged')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('git-restart-staged')), findsNothing);
    expect(find.byKey(const ValueKey('git-changed-dialog')), findsNothing);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey('git-changed-dialog')), findsNothing);
    expect(gateway.restartCalls, 0);
    expect(_restartPosts(gateway), 0);
    await _finish(tester, gateway);
  });
}
