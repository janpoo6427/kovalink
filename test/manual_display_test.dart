import 'package:flutter/material.dart';
import 'support/active_road_surface.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/road_display_controller.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../tool/screenshots/shot_support.dart';
import 'footer_mode_test.dart' show FooterLongStatus;
import 'nav_cards_test.dart' as nav;

void main() => manualDisplayTests();
void manualDisplayTests({bool capture = false}) {
  for (final size in [
    const Size(320, 640),
    const Size(640, 288),
    const Size(800, 480),
    const Size(1280, 720),
  ]) {
    for (final scale in [1.0, 3.0]) {
      testWidgets('manual display actual frame $size scale $scale', (t) async {
        await loadReviewFonts();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final gateway = GatewayController()
          ..mode = GatewayMode.demo
          ..scene = RoadScene.fromJson(
            nav.frame(navigation: nav.v2, tbt: nav.turn),
          );
        final source = gateway.scene;
        final auto = FooterLongStatus();
        final settings = SettingsController(
          store: MemorySettingsStore(),
          initial: const AppSettings(renderQuality: RenderQuality.saver),
        );
        final boundary = GlobalKey();
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: RepaintBoundary(
              key: boundary,
              child: KovaLinkHome(
                enableLegacyRoadForTesting: true,
                simulateDisplayModes: true,
                controller: gateway,
                settings: settings,
                autoConnect: auto,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final toggle = find.byKey(const ValueKey('road-showroom-toggle'));
        void layout() {
          final controls = [
            find.byKey(const ValueKey('road-view-mode-button')),
            toggle,
            find.byKey(const ValueKey('auto-connect-chip')),
            find.byTooltip('설정'),
          ];
          for (var i = 0; i < controls.length; i++) {
            final r = t.getRect(controls[i]);
            expect(r.width, greaterThanOrEqualTo(48));
            expect(r.height, greaterThanOrEqualTo(48));
            expect(r.left, greaterThanOrEqualTo(0));
            expect(r.right, lessThanOrEqualTo(size.width));
            expect(r.bottom, lessThanOrEqualTo(size.height));
            for (final other in controls.skip(i + 1)) {
              expect(r.overlaps(t.getRect(other)), isFalse);
            }
            for (final key in [
              'tbt-card',
              'drive-speed-pair',
              'objects-unavailable',
              'drive-vehicle-support-chip',
              'showroom-summary-scroll',
            ]) {
              final part = find.byKey(
                key == 'showroom-summary-scroll'
                    ? PageStorageKey(key)
                    : ValueKey(key),
              );
              if (part.evaluate().isNotEmpty) {
                expect(
                  r.overlaps(t.getRect(part)),
                  isFalse,
                  reason: '$key overlaps $r',
                );
              }
            }
          }
          expect(t.takeException(), isNull);
        }

        for (final showroom in [false, true, false]) {
          expect(activeRoadSurface(t).director.showroom, showroom ? 1 : 0);
          expect(
            activeRoadSurface(t).painter,
            showroom ? isA<RoadWorldPainter>() : isA<FreshRoadPainter>(),
          );
          expect(activeRoadSurface(t).scene, same(source));
          expect(
            find.byTooltip(
              showroom ? '로드뷰로 전환 · 화면만 변경' : '차량 3D 보기로 전환 · 화면만 변경',
            ),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('park-orbit-gesture')),
            showroom ? findsOneWidget : findsNothing,
          );
          expect(gateway.scene, same(source));
          layout();
          if (capture) {
            await saveBoundary(
              t,
              boundary,
              'manual-display-${size.width.toInt()}-${size.height.toInt()}-$scale-${showroom ? 'showroom' : 'road'}',
            );
          }
          await t.tap(toggle);
          await t.pumpAndSettle();
        }
        // Reverse a tween, then reverse it again: destination and actual frame agree.
        await t.tap(toggle);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(toggle);
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        await t.tap(toggle);
        await t.pumpAndSettle();
        expect(activeRoadSurface(t).director.showroom, 0);
        expect(find.byTooltip('차량 3D 보기로 전환 · 화면만 변경'), findsOneWidget);
        // Existing camera mode remains selected through a manual showroom detour.
        await t.tap(find.byKey(const ValueKey('road-view-mode-button')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('camera-notice')), findsOneWidget);
        await t.tap(toggle);
        await t.pumpAndSettle();
        expect(activeRoadSurface(t).director.showroom, 1);
        expect(find.byKey(const ValueKey('camera-notice')), findsNothing);
        await t.tap(toggle);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('camera-notice')), findsOneWidget);
        expect(
          t.widget<RoadViewModeButton>(find.byType(RoadViewModeButton)).mode,
          RoadViewMode.camera,
        );
        // Manual road wins over gear and disconnect without changing source data.
        gateway.mode = GatewayMode.disconnected;
        gateway.notifyListeners();
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('road-view-mode-button')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('road-view-mode-button')));
        await t.pumpAndSettle();
        expect(activeRoadSurface(t).director.showroom, 0);
        expect(activeRoadSurface(t).scene, same(RoadScene.idle));
        expect(gateway.scene, same(source));
        expect(find.byTooltip('차량 3D 보기로 전환 · 화면만 변경'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        gateway.dispose();
        auto.dispose();
        settings.dispose();
      });
    }
  }
  testWidgets(
    'manual wins over fresh D, P and expiry; null restores automatic',
    (t) async {
      final gateway = GatewayController()
        ..mode = GatewayMode.live
        ..scene = RoadScene.fromJson(nav.frame())
        ..lastTelemetryAt = DateTime.now();
      final display = RoadDisplayController(gateway);
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: RoadViewScreen(
              enableLegacyRoadForTesting: true,
              controller: gateway,
              displayController: display,
              renderQuality: RenderQuality.saver,
            ),
          ),
        ),
      );
      expect(display.automaticShowroom, isFalse);
      display.selectShowroom(true);
      await t.pump();
      expect(activeRoadSurface(t).director.showroom, 1);
      final moving = gateway.scene;
      gateway.notifyListeners();
      await t.pump();
      expect(activeRoadSurface(t).director.showroom, 1);
      expect(gateway.scene, same(moving));
      display.selectShowroom(false);
      await t.pump();
      gateway.scene = RoadScene.fromJson({...nav.frame(), 'gear': 'park'});
      gateway.notifyListeners();
      await t.pump();
      expect(display.automaticShowroom, isTrue);
      expect(activeRoadSurface(t).director.showroom, 0);
      gateway.scene = moving;
      gateway.lastTelemetryAt = DateTime.now();
      gateway.notifyListeners();
      await t.pump();
      await t.pump(const Duration(seconds: 3));
      expect(display.automaticShowroom, isTrue);
      expect(activeRoadSurface(t).director.showroom, 0);
      display.selectShowroom(null);
      await t.pump();
      expect(activeRoadSurface(t).director.showroom, 1);
      await t.pumpWidget(const SizedBox());
      display.dispose();
      gateway.dispose();
    },
  );

  testWidgets(
    'selection controllers replace detach dispose and reduced motion',
    (t) async {
      final a = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = RoadScene.fromJson(nav.frame());
      final b = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = RoadScene.fromJson({...nav.frame(), 'gear': 'park'});
      final first = RoadDisplayController(a), second = RoadDisplayController(b);
      Future<void> mount(
        RoadDisplayController? display,
        GatewayController gateway,
      ) async {
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: RoadViewScreen(
                enableLegacyRoadForTesting: true,
                controller: gateway,
                displayController: display,
                renderQuality: RenderQuality.saver,
              ),
            ),
          ),
        );
        await t.pump();
      }

      await mount(first, a);
      expect(activeRoadSurface(t).director.showroom, 0);
      first.toggle();
      await t.pump();
      expect(activeRoadSurface(t).director.showroom, 1);
      await mount(second, b);
      first.toggle();
      await t.pump();
      expect(activeRoadSurface(t).director.showroom, 1);
      second.selectShowroom(false);
      await t.pump();
      expect(activeRoadSurface(t).director.showroom, 0);
      await mount(null, b);
      second.toggle();
      await t.pump();
      expect(activeRoadSurface(t).director.showroom, 1);
      await t.tap(find.byKey(const ValueKey('road-showroom-toggle')));
      await t.pump();
      expect(activeRoadSurface(t).director.showroom, 0);
      await mount(null, a);
      expect(activeRoadSurface(t).director.showroom, 0);
      await t.pumpWidget(const SizedBox());
      first.dispose();
      second.dispose();
      a.notifyListeners();
      b.notifyListeners();
      a.dispose();
      b.dispose();
      expect(t.takeException(), isNull);
    },
  );
}
