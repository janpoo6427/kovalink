import "dart:async";
import "package:kovalink/src/settings/app_settings.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/settings/settings_screen.dart";
import "package:kovalink/src/kova_params/kova_params_client.dart";
import "package:kovalink/src/kova_params/kova_params_controller.dart";
import "package:kovalink/src/services/gateway_controller.dart";
import "support/fake_kova_gateway.dart";

void main() {
  late FakeKovaGateway fake;
  late KovaParamsController kova;
  late GatewayController gateway;
  late SettingsController settings;
  late MemorySettingsStore store;
  setUp(() async {
    fake = FakeKovaGateway();
    kova = KovaParamsController(
      clientFactory: (endpoint, onError) => KovaParamsClient.tryCreate(
        endpoint,
        transport: fake,
        onError: onError,
      ),
      pollInterval: null,
    );
    gateway = GatewayController();
    store = MemorySettingsStore();
    settings = SettingsController(store: store);
    await kova.connect("http://127.0.0.1:18082");
  });
  tearDown(() {
    kova.dispose();
    gateway.dispose();
    settings.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    double scale = 1,
    Size size = const Size(412, 915),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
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
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    "favorites are explicit local-only selections and survive recreation",
    (tester) async {
      settings.dispose();
      settings = SettingsController(store: store);
      settings.setSettingFavorite("missing.catalog.key", true);
      await tester.pump();
      await pump(tester);
      final reads = fake.gets;
      final search = find.byKey(const ValueKey("kova-settings-search"));
      await tester.enterText(search, "시험 단계");
      await tester.pumpAndSettle();
      final star = find.byKey(const ValueKey("kova-favorite-e2e.level"));
      await tester.ensureVisible(star);
      await tester.pumpAndSettle();
      expect(tester.getSize(star).height, greaterThanOrEqualTo(48));
      await tester.tap(star);
      await tester.pumpAndSettle();
      expect(settings.value.favoriteSettingKeys, {
        "missing.catalog.key",
        "e2e.level",
      });
      final filter = find.byKey(const ValueKey("kova-filter-favorites"));
      await tester.ensureVisible(filter);
      await tester.pumpAndSettle();
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.pump();
      settings.dispose();
      settings = SettingsController(store: store);
      await tester.runAsync(settings.load);
      expect(settings.value.favoriteSettingKeys, {
        "missing.catalog.key",
        "e2e.level",
      }, reason: "persisted selection");
      await pump(tester);
      expect(tester.widget<TextField>(search).controller!.text, "시험 단계");
      expect(
        find.byKey(const ValueKey("kova-setting-e2e.level")),
        findsOneWidget,
      );
      await tester.ensureVisible(star);
      await tester.pumpAndSettle();
      await tester.tap(star);
      await tester.pumpAndSettle();
      expect(settings.value.favoriteSettingKeys, {"missing.catalog.key"});
      expect(find.byKey(const ValueKey("kova-search-empty")), findsOneWidget);
      expect(fake.gets, reads);
      expect(fake.posts, isEmpty);
    },
  );

  testWidgets(
    "hidden and missing favorites stay stored without leaking catalog entries",
    (tester) async {
      final entries = (fake.catalog["settings"] as List)
          .cast<Map<String, dynamic>>();
      final hidden = entries.firstWhere((e) => e["hidden"] == true);
      final hiddenKey = hidden["key"] as String;
      settings.setSettingFavorite(hiddenKey, true);
      settings.setSettingFavorite("e2e.level", true);
      settings.setSettingFavorite("future.unknown", true);
      entries.removeWhere((e) => e["key"] == "e2e.level");
      await kova.refresh();
      await pump(tester);
      final reads = fake.gets;
      final filter = find.byKey(const ValueKey("kova-filter-favorites"));
      await tester.ensureVisible(filter);
      await tester.pumpAndSettle();
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey("kova-search-empty")), findsOneWidget);
      expect(find.byKey(ValueKey("kova-favorite-$hiddenKey")), findsNothing);
      expect(settings.value.favoriteSettingKeys, {
        hiddenKey,
        "e2e.level",
        "future.unknown",
      });
      expect(fake.gets, reads);
      expect(fake.posts, isEmpty);
    },
  );

  testWidgets(
    "favorite storage failure is visible without claiming vehicle save",
    (tester) async {
      settings.dispose();
      settings = SettingsController(store: _FailingStore());
      await pump(tester);
      final reads = fake.gets;
      await tester.enterText(
        find.byKey(const ValueKey("kova-settings-search")),
        "시험 단계",
      );
      await tester.pumpAndSettle();
      final star = find.byKey(const ValueKey("kova-favorite-e2e.level"));
      await tester.ensureVisible(star);
      await tester.pumpAndSettle();
      await tester.tap(star);
      await tester.pumpAndSettle();
      expect(settings.storageError, isNotNull);
      expect(find.text(settings.storageError!), findsOneWidget);
      expect(settings.value.favoriteSettingKeys, {"e2e.level"});
      expect(fake.posts, isEmpty);
      expect(fake.gets, reads);
    },
  );

  testWidgets(
    "local title and description search preserves runtime truth without requests",
    (tester) async {
      await pump(tester);
      final reads = fake.gets;
      final search = find.byKey(const ValueKey("kova-settings-search"));
      await tester.enterText(search, "항시");
      await tester.pumpAndSettle();
      expect(find.text("항시 조향"), findsOneWidget);
      expect(find.byKey(const ValueKey("kova-group-e2e")), findsNothing);
      expect(find.text("아직 차에서 동작 안 함"), findsOneWidget);
      await tester.enterText(search, "정수 범위");
      await tester.pumpAndSettle();
      expect(find.text("시험 단계"), findsOneWidget);
      expect(find.text("시험 배율"), findsNothing);
      await tester.enterText(search, "없는설정xyz");
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey("kova-search-empty")), findsOneWidget);
      await tester.tap(find.byTooltip("검색 지우기"));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey("kova-group-steering")), findsOneWidget);
      expect(find.byKey(const ValueKey("kova-group-e2e")), findsOneWidget);
      expect(fake.gets, reads);
      expect(fake.posts, isEmpty);
    },
  );

  testWidgets("hidden entries never appear in local search", (tester) async {
    await pump(tester);
    await tester.enterText(
      find.byKey(const ValueKey("kova-settings-search")),
      "숨긴",
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey("kova-search-empty")), findsOneWidget);
    expect(fake.posts, isEmpty);
  });

  testWidgets(
    "single vertical scroll survives refresh with category expansion",
    (tester) async {
      await pump(tester);
      final vertical = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      expect(vertical, findsOneWidget);
      expect(
        tester.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility,
        isTrue,
      );
      await tester.ensureVisible(
        find.byKey(const PageStorageKey("kova-group-panel-e2e")),
      );
      await tester.tap(
        find.byKey(const PageStorageKey("kova-group-panel-e2e")),
      );
      await tester.pumpAndSettle();
      await tester.drag(vertical, const Offset(0, -500));
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(vertical).position;
      final before = position.pixels;
      expect(before, greaterThan(0));
      await kova.refresh();
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(before, 1));
      expect(
        find.byKey(const ValueKey("kova-setting-e2e.level")),
        findsOneWidget,
      );
      expect(fake.posts, isEmpty);
    },
  );

  testWidgets(
    "bundle member search retains sibling controls and clears back to categories",
    (tester) async {
      fake.catalog["bundles"] = [
        {
          "id": "test.numeric",
          "groupId": "e2e",
          "order": 100,
          "title": {"ko": "숫자 조정"},
        },
      ];
      for (final setting
          in (fake.catalog["settings"] as List).cast<Map<String, dynamic>>()) {
        if (setting["key"] == "e2e.level" || setting["key"] == "e2e.gain") {
          setting["bundleId"] = "test.numeric";
        }
      }
      await kova.refresh();
      await pump(tester);
      await tester.enterText(
        find.byKey(const ValueKey("kova-settings-search")),
        "시험 단계",
      );
      await tester.pumpAndSettle();
      final bundle = find.byKey(
        const ValueKey("kova-bundle-open-test.numeric"),
      );
      await tester.ensureVisible(bundle);
      await tester.pumpAndSettle();
      await tester.tap(bundle);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey("kova-setting-e2e.level")),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey("kova-setting-e2e.gain")),
        findsOneWidget,
      );
      final favorite = find.byKey(const ValueKey("kova-favorite-e2e.level"));
      await tester.ensureVisible(favorite);
      await tester.pumpAndSettle();
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      final filter = find.byKey(const ValueKey("kova-filter-favorites"));
      await tester.ensureVisible(filter);
      await tester.pumpAndSettle();
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey("kova-setting-e2e.gain")),
        findsOneWidget,
      );
      expect(settings.value.favoriteSettingKeys, {"e2e.level"});
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await pump(tester);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey("kova-settings-search")),
            )
            .controller!
            .text,
        "시험 단계",
      );
      expect(
        find.byKey(const ValueKey("kova-setting-e2e.level")),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey("kova-setting-e2e.gain")),
        findsOneWidget,
      );
      expect(fake.posts, isEmpty);
    },
  );

  testWidgets("tab change retains main position and expansion", (tester) async {
    await pump(tester);
    await tester.ensureVisible(
      find.byKey(const PageStorageKey("kova-group-panel-e2e")),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const PageStorageKey("kova-group-panel-e2e")));
    await tester.pumpAndSettle();
    final app = tester.widget<TextButton>(find.widgetWithText(TextButton, "앱"));
    final vertical = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.drag(vertical, const Offset(0, -480));
    await tester.pumpAndSettle();
    final before = tester.state<ScrollableState>(vertical).position.pixels;
    // Invoke the captured selection callback without changing saved position.
    app.onPressed!();
    await tester.pumpAndSettle();
    tester
        .widget<TextButton>(find.widgetWithText(TextButton, "kovapilot"))
        .onPressed!();
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(vertical).position.pixels,
      closeTo(before, 1),
    );
    expect(
      find.byKey(const ValueKey("kova-setting-e2e.level")),
      findsOneWidget,
    );
    expect(fake.posts, isEmpty);
  });

  for (final size in [const Size(320, 640), const Size(915, 412)]) {
    testWidgets("large text search and controls fit $size", (tester) async {
      await pump(tester, size: size, scale: 2.0);
      final search = find.byKey(const ValueKey("kova-settings-search"));
      await tester.scrollUntilVisible(
        search,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(search, "시험");
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(fake.posts, isEmpty);
    });
  }
  testWidgets('real route destruction retains scroll and expanded category', (
    tester,
  ) async {
    await pump(tester);
    await tester.ensureVisible(
      find.byKey(const PageStorageKey('kova-group-panel-e2e')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const PageStorageKey('kova-group-panel-e2e')));
    await tester.pumpAndSettle();
    final vertical = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.drag(vertical, const Offset(0, -480));
    await tester.pumpAndSettle();
    final before = tester.state<ScrollableState>(vertical).position.pixels;
    expect(before, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await pump(tester);
    expect(
      tester.state<ScrollableState>(vertical).position.pixels,
      closeTo(before, 1),
    );
    expect(
      find.byKey(const ValueKey('kova-setting-e2e.level')),
      findsOneWidget,
    );
    expect(fake.posts, isEmpty);
  });

  testWidgets('detail navigation, numeric boundaries and runtime truth', (
    tester,
  ) async {
    await pump(tester, size: const Size(320, 640), scale: 2);
    final search = find.byKey(const ValueKey('kova-settings-search'));
    await tester.scrollUntilVisible(
      search,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.enterText(search, '시험 단계');
    await tester.pumpAndSettle();
    final more = find.byKey(const ValueKey('kova-more-e2e.level'));
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('kova-details-e2e.level')),
      findsOneWidget,
    );
    expect(find.text('바로 적용됨'), findsNothing);
    final minus = find.byKey(const ValueKey('kova-step-e2e.level--1'));
    final plus = find.byKey(const ValueKey('kova-step-e2e.level-1'));
    await tester.ensureVisible(plus);
    await tester.pumpAndSettle();
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(fake.posts.single['value'], 4);
    expect(tester.getSize(plus).width, greaterThanOrEqualTo(48));
    final input = find.byKey(const ValueKey('kova-input-e2e.level'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '11');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(fake.posts.length, 1);
    expect(find.text('0–10 사이로 골라 주세요.'), findsOneWidget);
    await tester.enterText(input, '0');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(fake.posts.last['value'], 0);
    expect(tester.widget<IconButton>(minus).onPressed, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kova-settings-search')), findsOneWidget);
    expect(tester.widget<TextField>(search).controller!.text, '시험 단계');
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'detail keeps saved and pending separate and disables repeat writes',
    (tester) async {
      await pump(tester);
      await tester.enterText(
        find.byKey(const ValueKey('kova-settings-search')),
        '시험 단계',
      );
      await tester.pumpAndSettle();
      final more = find.byKey(const ValueKey('kova-more-e2e.level'));
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      final plus = find.byKey(const ValueKey('kova-step-e2e.level-1'));
      await tester.ensureVisible(plus);
      await tester.pumpAndSettle();
      fake.hold = Completer<void>();
      await tester.tap(plus);
      await tester.pump();
      expect(find.text('보내는 중… · 저장 확인 전'), findsOneWidget);
      expect(kova.document!.setting('e2e.level')!.value, 3);
      expect(kova.pending['e2e.level'], 4);
      expect(tester.widget<IconButton>(plus).onPressed, isNull);
      fake.hold!.complete();
      await tester.pumpAndSettle();
      expect(kova.document!.setting('e2e.level')!.value, 4);
      expect(find.textContaining('저장했어요'), findsOneWidget);
      expect(find.text('바로 적용됨'), findsNothing);
      // A transport failure is not reported as successful application.
      fake.nextPost = FakePostMode.fail;
      await tester.ensureVisible(plus);
      await tester.pumpAndSettle();
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(kova.notices['e2e.level']!.kind, KovaNoticeKind.failed);
      expect(find.textContaining('차에 저장된 값을 다시 불러왔어요'), findsOneWidget);
      expect(kova.document!.setting('e2e.level')!.value, 4);
      expect(fake.posts.length, 2);
    },
  );
}

class _FailingStore extends MemorySettingsStore {
  @override
  Future<void> write(Map<String, dynamic> json) async =>
      throw StateError("disk full");
}
