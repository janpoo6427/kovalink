import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_pages.dart';
import 'package:kovalink/src/features/settings/install_guide_panel.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

void main() {
  testWidgets('offline guide tab and exact address clipboard', (tester) async {
    final gateway = GatewayController();
    addTearDown(gateway.dispose);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsScreen(controller: gateway)),
      ),
    );
    await tester.ensureVisible(find.text('설치 안내'));
    await tester.tap(find.text('설치 안내'));
    await tester.pumpAndSettle();
    expect(find.text('KovaPilot 설치하기'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('copy-install-address')),
    );
    await tester.tap(find.byKey(const ValueKey('copy-install-address')));
    await tester.pumpAndSettle();
    expect(copied, 'https://tinyurl.com/kovapilot');
    expect(find.text(InstallGuidePanel.installAddress), findsOneWidget);
    // Shorter instructions still retain installation and data-loss warnings.
    expect(find.textContaining('주행 중 설치는 금지'), findsOneWidget);
    expect(find.textContaining('설치 중 전원을 끄지'), findsOneWidget);
    expect(find.textContaining('최소 12 GiB'), findsOneWidget);
    await tester.ensureVisible(find.text('교체·재설치'));
    expect(find.textContaining('설정·주행 기록을 백업'), findsOneWidget);
    expect(find.textContaining('앱의 브랜치 변경을 쓰지'), findsOneWidget);
    expect(gateway.mode, GatewayMode.disconnected);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  // kovalink_mockup_1217 (승인 시안 01): 설치 안내 is a detail of the summary,
  // so back comes to the summary first, then home.
  testWidgets('install named route replaces the summary; back returns to it, '
      'then home', (tester) async {
    final gateway = GatewayController();
    addTearDown(gateway.dispose);
    final pages = KovaLinkPages(controller: gateway);
    expect(
      KovaLinkPages.settingsRoute(SettingsTab.install),
      KovaRoutes.settingsInstall,
    );
    await tester.pumpWidget(
      MaterialApp(
        onGenerateRoute: pages.onGenerateRoute,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  Navigator.of(context).pushNamed(KovaRoutes.settingsApp),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('설치 안내'));
    await tester.tap(find.text('설치 안내'));
    await tester.pumpAndSettle();
    expect(
      ModalRoute.of(
        tester.element(find.byType(InstallGuidePanel)),
      )?.settings.name,
      KovaRoutes.settingsInstall,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(InstallGuidePanel), findsNothing);
    expect(
      ModalRoute.of(
        tester.element(find.byKey(const ValueKey('settings-nav'))),
      )?.settings.name,
      KovaRoutes.settingsApp,
    );
    expect(find.text('open-settings'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('open-settings'), findsOneWidget);
    expect(find.byType(InstallGuidePanel), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [320.0, 412.0, 800.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('guide readable at $width and text scale $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 915);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final gateway = GatewayController();
        addTearDown(gateway.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 915),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: SettingsScreen(
                  controller: gateway,
                  initialTab: SettingsTab.install,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(ListView), const Offset(0, -1800));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
