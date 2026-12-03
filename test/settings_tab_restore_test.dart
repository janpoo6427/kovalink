import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/app/kova_routes.dart";
import "package:kovalink/src/app/kovalink_home.dart";
import "package:kovalink/src/app/kovalink_pages.dart";
import "package:kovalink/src/features/settings/settings_screen.dart";
import "package:kovalink/src/services/gateway_controller.dart";
import "package:kovalink/src/settings/app_settings.dart";

void main() {
  testWidgets("home reopens last tab after replacement and back", (
    tester,
  ) async {
    final gateway = GatewayController();
    final store = MemorySettingsStore();
    final settings = SettingsController(store: store);
    addTearDown(gateway.dispose);
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: KovaLinkHome(controller: gateway, settings: settings),
      ),
    );
    await tester.tap(find.byTooltip("설정"));
    await tester.pumpAndSettle();
    for (final (tab, label) in [
      (SettingsTab.session, "연결 상태"),
      (SettingsTab.kovapilot, "kovapilot"),
      (SettingsTab.install, "설치 안내"),
      (SettingsTab.app, "앱"),
    ]) {
      await tester.ensureVisible(find.widgetWithText(TextButton, label));
      await tester.tap(find.widgetWithText(TextButton, label));
      await tester.pumpAndSettle();
      expect(settings.value.lastSettingsTab, tab);
      expect(store.data?["lastSettingsTab"], tab.name);
      expect(
        ModalRoute.of(
          tester.element(find.byType(SettingsScreen)),
        )?.settings.name,
        KovaLinkPages.settingsRoute(tab),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
      await tester.tap(find.byTooltip("설정"));
      await tester.pumpAndSettle();
      expect(
        find.byKey(PageStorageKey("settings-scroll-${tab.name}")),
        findsOneWidget,
      );
      expect(
        ModalRoute.of(
          tester.element(find.byType(SettingsScreen)),
        )?.settings.name,
        KovaLinkPages.settingsRoute(tab),
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("new controller restores tab; explicit named route wins", (
    tester,
  ) async {
    final gateway = GatewayController();
    final store = MemorySettingsStore();
    final first = SettingsController(store: store);
    await first.update((s) => s.copyWith(lastSettingsTab: SettingsTab.install));
    first.dispose();
    final settings = SettingsController(store: store);
    await settings.load();
    addTearDown(settings.dispose);
    addTearDown(gateway.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(controller: gateway, settings: settings),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const PageStorageKey("settings-scroll-install")),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: KovaLinkHome(controller: gateway, settings: settings),
      ),
    );
    await tester.tap(find.byTooltip("설정"));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const PageStorageKey("settings-scroll-install")),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    final pages = KovaLinkPages(controller: gateway, settings: settings);
    await tester.pumpWidget(
      MaterialApp(
        onGenerateRoute: pages.onGenerateRoute,
        initialRoute: KovaRoutes.settingsSession,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const PageStorageKey("settings-scroll-session")),
      findsOneWidget,
    );
    expect(settings.value.lastSettingsTab, SettingsTab.session);
    expect(store.data?["lastSettingsTab"], "session");
    await tester.pumpWidget(const SizedBox());
  });
}
