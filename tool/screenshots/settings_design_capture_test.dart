// Settings-only deterministic review. Fake transport; never contacts a device.
import "package:flutter/material.dart";
import "package:kovalink/src/settings/app_settings.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/settings/settings_screen.dart";
import "package:kovalink/src/kova_params/kova_params_client.dart";
import "package:kovalink/src/kova_params/kova_params_controller.dart";
import "package:kovalink/src/services/gateway_controller.dart";
import "../../test/support/fake_kova_gateway.dart";
import "shot_support.dart";

void main() {
  for (final (name, size, scale) in [
    ("phone", const Size(412, 915), 1.0),
    ("narrow", const Size(320, 640), 1.0),
    ("large", const Size(320, 640), 1.6),
    ("large2x", const Size(320, 640), 2.0),
    ("landscape", const Size(915, 412), 1.0),
  ]) {
    testWidgets("settings design $name", (tester) async {
      await tester.runAsync(loadReviewFonts);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fake = FakeKovaGateway();
      final kova = KovaParamsController(
        clientFactory: (endpoint, onError) => KovaParamsClient.tryCreate(
          endpoint,
          transport: fake,
          onError: onError,
        ),
        pollInterval: null,
      );
      final gateway = GatewayController();
      final settings = SettingsController(store: MemorySettingsStore());
      await kova.connect("http://127.0.0.1:18082");
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              fontFamily: "Roboto",
              brightness: Brightness.dark,
              colorScheme: const ColorScheme.dark(
                primary: Color(0xFF58F2C2),
                surface: Color(0xFF111820),
              ),
              scaffoldBackgroundColor: const Color(0xFF070B10),
              useMaterial3: true,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: SettingsScreen(
                controller: gateway,
                settings: settings,
                kovaParams: kova,
                initialTab: SettingsTab.kovapilot,
                now: () => kova.lastReadAt!,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, "${name}_overview");
      await tester.scrollUntilVisible(
        find.byKey(const PageStorageKey("kova-group-panel-steering")),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const PageStorageKey("kova-group-panel-steering")),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey("kova-setting-steering.always_on")),
      );
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, "${name}_detail");
      final more = find.byKey(const ValueKey('kova-more-steering.always_on'));
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, "${name}_focused");
      await tester.pageBack();
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('kova-settings-search'));
      await tester.ensureVisible(search);
      await tester.enterText(search, '시험 단계');
      await tester.pumpAndSettle();
      final numeric = find.byKey(const ValueKey('kova-more-e2e.level'));
      await tester.ensureVisible(numeric);
      await tester.pumpAndSettle();
      await tester.tap(numeric);
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, "${name}_numeric");
      await tester.ensureVisible(
        find.byKey(const ValueKey('kova-input-e2e.level')),
      );
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, "${name}_numeric_input");
      await tester.pageBack();
      await tester.pumpAndSettle();
      final star = find.byKey(const ValueKey("kova-favorite-e2e.level"));
      await tester.ensureVisible(star);
      await tester.pumpAndSettle();
      await tester.tap(star);
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, "${name}_favorite_row");
      final favorites = find.byKey(const ValueKey("kova-filter-favorites"));
      await tester.ensureVisible(favorites);
      await tester.pumpAndSettle();
      await tester.tap(favorites);
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, "${name}_favorites_filter");
      await tester.ensureVisible(star);
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, "${name}_favorites_result");
      expect(fake.posts, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      kova.dispose();
      gateway.dispose();
      settings.dispose();
    });
  }
}
