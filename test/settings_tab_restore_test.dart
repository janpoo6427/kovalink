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
        initialRoute: KovaRoutes.settingsKovapilot,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const PageStorageKey("settings-scroll-kovapilot")),
      findsOneWidget,
    );
    expect(settings.value.lastSettingsTab, SettingsTab.kovapilot);
    expect(store.data?["lastSettingsTab"], "kovapilot");
    await tester.pumpWidget(const SizedBox());
  });

  test(
    "legacy saved session migrates once and preserves unrelated settings",
    () async {
      final store = MemorySettingsStore({
        "lastSettingsTab": "session",
        "speedUnit": "mph",
        "showScenery": false,
        "favoriteSettingKeys": ["future.key"],
        "lastDeviceEndpoint": "http://192.168.0.40:8082",
      });
      final settings = SettingsController(store: store);
      addTearDown(settings.dispose);
      await settings.load();
      await Future<void>.delayed(Duration.zero);

      expect(settings.value.lastSettingsTab, SettingsTab.kovapilot);
      expect(store.data?["lastSettingsTab"], "kovapilot");
      expect(store.data?["speedUnit"], "mph");
      expect(settings.value.showScenery, isFalse);
      expect(settings.value.favoriteSettingKeys, {"future.key"});
      expect(settings.value.lastDeviceEndpoint, "http://192.168.0.40:8082");
      expect(store.writes, 1);

      final restored = SettingsController(store: store);
      addTearDown(restored.dispose);
      await restored.load();
      await Future<void>.delayed(Duration.zero);
      expect(restored.value.lastSettingsTab, SettingsTab.kovapilot);
      expect(restored.value, settings.value);
      expect(store.writes, 1, reason: "migration is not repeated on next load");
    },
  );

  testWidgets("legacy session route falls back to canonical kovapilot route", (
    tester,
  ) async {
    final gateway = GatewayController();
    final store = MemorySettingsStore();
    final settings = SettingsController(
      store: store,
      initial: const AppSettings(lastSettingsTab: SettingsTab.install),
    );
    addTearDown(gateway.dispose);
    addTearDown(settings.dispose);
    final pages = KovaLinkPages(controller: gateway, settings: settings);
    expect(
      KovaLinkPages.settingsRoute(SettingsTab.session),
      KovaRoutes.settingsKovapilot,
    );
    await tester.pumpWidget(
      MaterialApp(
        onGenerateRoute: pages.onGenerateRoute,
        initialRoute: KovaRoutes.settingsSession,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      ModalRoute.of(tester.element(find.byType(SettingsScreen)))?.settings.name,
      KovaRoutes.settingsKovapilot,
    );
    expect(
      find.byKey(const PageStorageKey("settings-scroll-kovapilot")),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey("kova-settings-header")), findsOneWidget);
    expect(find.byKey(const ValueKey("kova-open-connect")), findsOneWidget);
    expect(find.byKey(const ValueKey("session-card")), findsNothing);
    expect(find.text("연결 상태"), findsNothing);
    expect(settings.value.lastSettingsTab, SettingsTab.kovapilot);
    expect(store.data?["lastSettingsTab"], "kovapilot");
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("direct initialTab.session falls back to kovapilot", (
    tester,
  ) async {
    final gateway = GatewayController();
    final store = MemorySettingsStore();
    final settings = SettingsController(
      store: store,
      initial: const AppSettings(lastSettingsTab: SettingsTab.install),
    );
    addTearDown(gateway.dispose);
    addTearDown(settings.dispose);
    var openedConnect = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(
            controller: gateway,
            settings: settings,
            initialTab: SettingsTab.session,
            onOpenConnect: () => openedConnect++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const PageStorageKey("settings-scroll-kovapilot")),
      findsOneWidget,
    );
    expect(
      find.byKey(const PageStorageKey("settings-scroll-session")),
      findsNothing,
    );
    expect(find.byKey(const ValueKey("kova-settings-header")), findsOneWidget);
    expect(find.byKey(const ValueKey("session-card")), findsNothing);
    expect(find.byKey(const ValueKey("settings-connect-entry")), findsNothing);
    expect(find.text("연결 상태"), findsNothing);
    expect(settings.value.lastSettingsTab, SettingsTab.kovapilot);
    expect(store.data?["lastSettingsTab"], "kovapilot");
    await tester.ensureVisible(find.byKey(const ValueKey("kova-open-connect")));
    await tester.tap(find.byKey(const ValueKey("kova-open-connect")));
    await tester.pump();
    expect(openedConnect, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
