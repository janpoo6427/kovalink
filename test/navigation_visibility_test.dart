import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'lane_guidance_strip_test.dart' as nav;
import 'support/settings_nav.dart';

void main() {
  test(
    'navigation default and invalid legacy value are on; copy and storage preserve off',
    () async {
      expect(const AppSettings().showNavigation, isTrue);
      expect(AppSettings.fromJson({}).showNavigation, isTrue);
      expect(
        AppSettings.fromJson({'showNavigation': 'false'}).showNavigation,
        isTrue,
      );
      final store = MemorySettingsStore();
      final settings = SettingsController(store: store);
      await settings.update((s) => s.copyWith(showNavigation: false));
      await settings.update((s) => s.copyWith(showHud: false));
      final restored = SettingsController(store: store);
      await restored.load();
      expect(restored.value.showNavigation, isFalse);
      expect(restored.value.showHud, isFalse);
      expect(
        AppSettings.fromJson(restored.value.toJson()).showNavigation,
        isFalse,
      );
      settings.dispose();
      restored.dispose();
    },
  );
  testWidgets('app settings switch toggles and persists', (t) async {
    final store = MemorySettingsStore();
    final settings = SettingsController(store: store);
    final g = GatewayController();
    addTearDown(settings.dispose);
    addTearDown(g.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(controller: g, settings: settings),
        ),
      ),
    );
    await t.pumpAndSettle();
    // kovalink_mockup_1217: 로드뷰 표시 항목 is on 더 많은 앱 설정.
    await openMoreSettings(t);
    final toggle = find.byKey(const ValueKey('setting-navigation'));
    await t.scrollUntilVisible(
      toggle,
      300,
      scrollable: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(toggle);
    await t.pumpAndSettle();
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(settings.value.showNavigation, isFalse);
    final restored = SettingsController(store: store);
    await restored.load();
    expect(restored.value.showNavigation, isFalse);
    restored.dispose();
    await t.pumpAndSettle();
    await t.ensureVisible(toggle);
    await t.pumpAndSettle();
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(settings.value.showNavigation, isTrue);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'actual Home hides navigation without changing scene and restores latest card',
    (t) async {
      t.view.physicalSize = const Size(800, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final scene = RoadScene.fromJson(
        nav.frames['picture'] as Map<String, dynamic>,
      );
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = scene;
      final settings = SettingsController(
        store: MemorySettingsStore(),
        initial: const AppSettings(autoConnect: false),
      );
      addTearDown(g.dispose);
      addTearDown(settings.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: KovaLinkHome(
            enableLegacyRoadForTesting: true,
            controller: g,
            settings: settings,
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(NavCards), findsOneWidget);
      final before = g.scene;
      await settings.update((s) => s.copyWith(showNavigation: false));
      await t.pump();
      expect(find.byType(NavCards), findsNothing);
      expect(find.byKey(const ValueKey('vehicle-lane-guidance')), findsNothing);
      expect(find.byKey(const ValueKey('speed-number')), findsOneWidget);
      expect(find.byKey(const ValueKey('blinker-left')), findsOneWidget);
      expect(identical(g.scene, before), isTrue);
      expect(t.widget<DriveHud>(find.byType(DriveHud)).showNavigation, isFalse);
      await settings.update((s) => s.copyWith(showNavigation: true));
      await t.pump();
      expect(find.byType(NavCards), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
