import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../tool/screenshots/shot_support.dart';
import 'nav_cards_test.dart' as nav;
import 'support/fake_auto_connect.dart';

class FooterLongStatus extends AutoConnectController {
  FooterLongStatus()
    : super(
        target: FakeTarget(),
        probe: FakeProbe(),
        listNetworks: () async => [],
      );
  @override
  String get statusLabel => '콤마 찾음 · 휴대폰 연결 아직 허용 안 됨';
}

void main() => footerModeTests();

void footerModeTests({bool capture = false}) {
  for (final size in [
    const Size(320, 640),
    const Size(412, 915),
    const Size(640, 336),
    const Size(915, 412),
  ]) {
    for (final scale in [1.0, 3.0]) {
      testWidgets('footer mode cycle $size scale $scale', (t) async {
        await loadReviewFonts();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final gateway = GatewayController()
          ..mode = GatewayMode.demo
          ..scene = RoadScene.fromJson(
            nav.frame(navigation: nav.v2, tbt: nav.turn),
          );
        final auto = FooterLongStatus();
        final settings = SettingsController(
          store: MemorySettingsStore(),
          initial: const AppSettings(renderQuality: RenderQuality.saver),
        );
        final boundary = GlobalKey();
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(useMaterial3: true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                padding: const EdgeInsets.only(top: 24, bottom: 24),
              ),
              child: child!,
            ),
            home: RepaintBoundary(
              key: boundary,
              child: KovaLinkHome(
                simulateDisplayModes: true,
                controller: gateway,
                settings: settings,
                autoConnect: auto,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final button = find.byKey(const ValueKey('road-view-mode-button'));
        final row = find.byKey(const ValueKey('home-action-row'));
        final chip = find.byKey(const ValueKey('auto-connect-chip'));
        final gear = find.byTooltip('설정');
        void checkLayout() {
          expect(button, findsOneWidget);
          expect(find.descendant(of: row, matching: button), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(RoadViewScreen),
              matching: find.byType(RoadViewModeButton),
            ),
            findsNothing,
          );
          final controls = [
            t.getRect(button),
            t.getRect(chip),
            t.getRect(gear),
          ];
          expect(controls.first.left, t.getRect(row).left);
          expect(controls.first.size, const Size(48, 48));
          for (var i = 0; i < controls.length; i++) {
            final rect = controls[i];
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(size.width));
            expect(rect.bottom, lessThanOrEqualTo(size.height - 24));
            expect(rect.height, greaterThanOrEqualTo(48));
            for (final other in controls.skip(i + 1)) {
              expect(rect.overlaps(other), isFalse);
              expect(rect.right, lessThanOrEqualTo(other.left));
            }
            for (final key in [
              'tbt-card',
              'drive-speed-pair',
              'objects-unavailable',
              'drive-vehicle-support-chip',
            ]) {
              final part = find.byKey(ValueKey(key));
              if (part.evaluate().isNotEmpty) {
                expect(
                  rect.overlaps(t.getRect(part)),
                  isFalse,
                  reason: '$key ${t.getRect(part)} overlaps footer $rect',
                );
              }
            }
          }
          expect(t.takeException(), isNull);
        }

        for (final mode in RoadViewMode.values) {
          checkLayout();
          expect(t.widget<RoadViewModeButton>(button).mode, mode);
          expect(
            find.byKey(const ValueKey('camera-notice')),
            mode == RoadViewMode.scene ? findsNothing : findsOneWidget,
          );
          if (capture) {
            await saveBoundary(
              t,
              boundary,
              'footer-${size.width.toInt()}-${size.height.toInt()}-$scale-${mode.name}',
            );
          }
          await t.tap(button);
          await t.pumpAndSettle();
        }
        expect(t.widget<RoadViewModeButton>(button).mode, RoadViewMode.scene);
        expect(find.byKey(const ValueKey('camera-notice')), findsNothing);
        // Route transitions must not reset the selection or intercept a sibling.
        await t.tap(button);
        await t.pumpAndSettle();
        await t.tap(chip);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: "connect route");
        final panel = find.byKey(const ValueKey('auto-connect-panel'));
        expect(
          ModalRoute.of(t.element(panel))!.settings.name,
          KovaRoutes.connect,
        );
        Navigator.of(t.element(panel)).pop();
        await t.pumpAndSettle();
        await t.tap(gear);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: "settings route");
        // kovalink_mockup_1217: the settings screen's bottom bar (no tab bar).
        final tabs = find.byKey(const ValueKey('settings-nav'));
        expect(
          ModalRoute.of(t.element(tabs))!.settings.name,
          KovaRoutes.settingsApp,
        );
        Navigator.of(t.element(tabs)).pop();
        await t.pumpAndSettle();
        expect(t.widget<RoadViewModeButton>(button).mode, RoadViewMode.camera);
        expect(find.byKey(const ValueKey('camera-notice')), findsOneWidget);
        // Rebuilding the shell between its Column/short-landscape Stack keeps mode.
        gateway.scene = RoadScene.fromJson({
          ...nav.frame(navigation: nav.v2, tbt: nav.turn),
          'speedMps': 0,
        });
        gateway.notifyListeners();
        await t.pumpAndSettle();
        expect(t.widget<RoadViewModeButton>(button).mode, RoadViewMode.camera);
        expect(find.byKey(const ValueKey('camera-notice')), findsOneWidget);
        // Showroom remains authoritative in P; mode choice is kept for return to D.
        gateway.scene = RoadScene.fromJson({
          ...nav.frame(),
          "gear": "park",
          "speedMps": 0,
        });
        gateway.notifyListeners();
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey("park-orbit-gesture")),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey("camera-notice")), findsNothing);
        await t.tap(button);
        await t.pumpAndSettle();
        expect(t.widget<RoadViewModeButton>(button).mode, RoadViewMode.overlay);
        expect(
          find.byKey(const ValueKey("park-orbit-gesture")),
          findsOneWidget,
        );
        gateway.scene = RoadScene.fromJson(
          nav.frame(navigation: nav.v2, tbt: nav.turn),
        );
        gateway.notifyListeners();
        await t.pumpAndSettle();
        expect(t.widget<RoadViewModeButton>(button).mode, RoadViewMode.overlay);
        expect(find.byKey(const ValueKey("camera-notice")), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        gateway.dispose();
        auto.dispose();
        settings.dispose();
      });
    }
  }

  testWidgets(
    'optional shell mode attaches, switches and detaches; standalone retains cycle',
    (t) async {
      final gateway = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = RoadScene.fromJson(nav.frame());
      final first = ValueNotifier(RoadViewMode.scene);
      final second = ValueNotifier(RoadViewMode.overlay);
      Future<void> mount(ValueNotifier<RoadViewMode>? mode) async {
        await t.pumpWidget(
          MaterialApp(
            home: RoadViewScreen(
              enableLegacyRoadForTesting: true,
              controller: gateway,
              modeController: mode,
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await mount(first);
      expect(find.byType(RoadViewModeButton), findsNothing);
      first.value = RoadViewMode.camera;
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('camera-notice')), findsOneWidget);
      await mount(second);
      first.value = RoadViewMode.scene;
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('camera-notice')), findsOneWidget);
      await mount(null);
      expect(
        t.widget<RoadViewModeButton>(find.byType(RoadViewModeButton)).mode,
        RoadViewMode.overlay,
      );
      await t.tap(find.byType(RoadViewModeButton));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('camera-notice')), findsNothing);
      await t.tap(find.byType(RoadViewModeButton));
      await t.pumpAndSettle();
      expect(
        t.widget<RoadViewModeButton>(find.byType(RoadViewModeButton)).mode,
        RoadViewMode.camera,
      );
      await t.tap(find.byType(RoadViewModeButton));
      await t.pumpAndSettle();
      expect(
        t.widget<RoadViewModeButton>(find.byType(RoadViewModeButton)).mode,
        RoadViewMode.overlay,
      );
      await t.pumpWidget(const SizedBox());
      first.dispose();
      second.dispose();
      gateway.dispose();
    },
  );
}
