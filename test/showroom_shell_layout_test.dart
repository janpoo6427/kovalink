import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../tool/screenshots/shot_support.dart';
import 'nav_cards_test.dart' as nav;
import 'support/fake_auto_connect.dart';

class _LongStatus extends AutoConnectController {
  _LongStatus()
    : super(
        target: FakeTarget(),
        probe: FakeProbe(),
        listNetworks: () async => [],
      );
  @override
  String get statusLabel => '콤마 찾음 · 휴대폰 연결 아직 허용 안 됨';
}

class _Routes extends NavigatorObserver {
  String? current;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      current = route.settings.name;
}

void main() {
  test(
    "top navigation is independent of footer while clearing scene toggle",
    () {
      for (final size in [const Size(320, 540), const Size(915, 308)]) {
        final old = HudLayout(
          size,
          compact: size.width < 680,
          showNumbers: true,
          textScale: 2,
          navigationSize: const Size(284, 160),
        );
        final external = HudLayout(
          size,
          compact: size.width < 680,
          showNumbers: true,
          textScale: 2,
          navigationSize: const Size(284, 160),
          bottomControlsReserved: true,
        );
        // Navigation is now anchored to the indicators, not the footer.
        expect(external.navigationArea, old.navigationArea);
        if (external.topRibbon) {
          expect(external.navigationArea.top, external.signalRow.top);
          expect(
            external.navigationArea.left,
            greaterThanOrEqualTo(external.signalRow.right + HudLayout.gap),
          );
        } else {
          expect(
            external.navigationArea.top,
            greaterThanOrEqualTo(external.signalRow.bottom + HudLayout.gap),
          );
        }
        expect(
          external.noticeArea.area.bottom,
          lessThanOrEqualTo(size.height - HudLayout.buttonsClear),
        );
        final toggle = Rect.fromLTWH(
          size.width > size.height ? size.width * .34 : 18,
          size.height - 22 - 48,
          48,
          48,
        );
        expect(external.noticeArea.area.overlaps(toggle), isFalse);
        final activeToggle = toggle;
        expect(external.navigationArea.overlaps(activeToggle), isFalse);
      }
    },
  );
  for (final size in [
    const Size(320, 640),
    const Size(412, 915),
    const Size(915, 412),
    const Size(640, 336),
  ]) {
    for (final scale in [1.0, 2.0]) {
      for (final longStatus in [false, true]) {
        testWidgets('shell no overlap $size scale $scale long $longStatus', (
          t,
        ) async {
          await loadReviewFonts();
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final gateway = GatewayController()..mode = GatewayMode.disconnected;
          final auto = longStatus
              ? _LongStatus()
              : AutoConnectController(
                  target: FakeTarget(),
                  probe: FakeProbe(),
                  listNetworks: () async => [],
                );
          final settings = SettingsController(
            store: MemorySettingsStore(),
            initial: const AppSettings(renderQuality: RenderQuality.saver),
          );
          final routes = _Routes();
          await t.pumpWidget(
            MaterialApp(
              navigatorObservers: [routes],
              theme: ThemeData.dark(useMaterial3: true),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  padding: const EdgeInsets.only(top: 24, bottom: 24),
                ),
                child: child!,
              ),
              home: KovaLinkHome(
                enableLegacyRoadForTesting: true,
                simulateDisplayModes: true,
                controller: gateway,
                autoConnect: auto,
                settings: settings,
              ),
            ),
          );
          await t.pumpAndSettle();
          final summary = find.byKey(
            const PageStorageKey('showroom-summary-scroll'),
          );
          final orbit = find.byKey(const ValueKey('park-orbit-gesture'));
          final chip = find.byKey(const ValueKey('auto-connect-chip'));
          final gear = find.byTooltip('설정');
          final controls = [t.getRect(chip), t.getRect(gear)];
          for (final control in controls) {
            expect(control.width, greaterThanOrEqualTo(48));
            expect(control.height, greaterThanOrEqualTo(48));
            expect(control.left, greaterThanOrEqualTo(0));
            expect(control.right, lessThanOrEqualTo(size.width));
            expect(control.bottom, lessThanOrEqualTo(size.height - 24));
            expect(control.overlaps(t.getRect(summary)), isFalse);
            expect(control.overlaps(t.getRect(orbit)), isFalse);
          }
          expect(controls[0].overlaps(controls[1]), isFalse);
          expect(t.getRect(summary).height, greaterThanOrEqualTo(48));
          expect(t.getRect(summary).overlaps(t.getRect(orbit)), isFalse);
          final scroll = t.widget<SingleChildScrollView>(summary).controller!;
          if (scroll.position.maxScrollExtent > 0) {
            await t.drag(summary, const Offset(0, -100));
            await t.pumpAndSettle();
            expect(scroll.offset, greaterThan(0));
          }
          await t.tapAt(t.getRect(summary).center);
          await t.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('vehicle-support-details')),
            findsOneWidget,
          );
          Navigator.of(
            t.element(find.byKey(const ValueKey('vehicle-support-details'))),
          ).pop();
          await t.pumpAndSettle();
          await t.tap(chip);
          await t.pumpAndSettle();
          expect(routes.current, KovaRoutes.connect);
          Navigator.of(
            t.element(find.byKey(const ValueKey('auto-connect-panel'))),
          ).pop();
          await t.pumpAndSettle();
          await t.tap(gear);
          await t.pumpAndSettle();
          expect(routes.current, KovaRoutes.settingsApp);
          Navigator.of(
            // kovalink_mockup_1217: the settings screen's bottom bar.
            t.element(find.byKey(const ValueKey('settings-nav'))),
          ).pop();
          await t.pumpAndSettle();
          // Same full shell in driving mode: navigation remains present,
          // readable without scrolling and entirely above both bottom controls.
          gateway.mode = GatewayMode.demo;
          gateway.scene = RoadScene.fromJson(
            nav.frame(navigation: nav.v2, tbt: nav.turn),
          );
          gateway.notifyListeners();
          await t.pumpAndSettle();
          expect(find.byKey(const ValueKey('tbt-card')), findsOneWidget);
          final viewport = find.byKey(const ValueKey('tbt-card'));
          final navRect = t.getRect(viewport);
          expect(navRect.height, greaterThan(0));
          // Inspect the actual fresh inline instruments, not legacy signs.
          for (final key in [
            'speed-number',
            'fresh-set-speed',
            'gear-plate',
            'fresh-speed-limit',
            'drive-vehicle-support-chip',
          ]) {
            final part = find.byKey(ValueKey(key));
            expect(part, findsOneWidget);
            expect(navRect.overlaps(t.getRect(part)), isFalse);
          }
          final support = t.getRect(
            find.byKey(const ValueKey('drive-vehicle-support-chip')),
          );
          final objects = t.getRect(
            find.byKey(const ValueKey('objects-unavailable')),
          );
          expect(objects.overlaps(support), isFalse);
          expect(objects.top, greaterThanOrEqualTo(support.bottom));
          if (size.width > size.height) {
            expect(
              objects.overlaps(
                t.getRect(find.byKey(const ValueKey("road-view-mode-button"))),
              ),
              isFalse,
            );
            // Responsive side-by-side content needs less height, not a scroll viewport.
            final status = t.getRect(find.text('TMAP 연결 · 0.3초 전 받음'));
            expect(status.bottom, lessThanOrEqualTo(navRect.bottom));
          }

          for (final control in [t.getRect(chip), t.getRect(gear)]) {
            expect(control.overlaps(navRect), isFalse);
          }
          expect(find.text('역삼역 좌회전'), findsOneWidget);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          gateway.dispose();
          auto.dispose();
          settings.dispose();
        });
      }
    }
  }
}
