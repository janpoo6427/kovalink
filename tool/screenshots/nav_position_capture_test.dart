import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/connect/auto_connect_panel.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../../test/nav_cards_test.dart' as fixture;
import '../../test/support/fake_auto_connect.dart';
import 'shot_support.dart';

void main() {
  for (final size in [
    const Size(412, 915),
    const Size(915, 412),
    const Size(320, 640),
    const Size(1200, 900),
  ]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('navigation ${size.width} ${size.height} scale $scale', (
        t,
      ) async {
        await loadReviewFonts();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final controller = GatewayController()
          ..mode = GatewayMode.live
          ..lastTelemetryAt = DateTime.now()
          ..scene = RoadScene.fromJson({
            ...fixture.frame(navigation: fixture.v2, tbt: fixture.turn),
            'objects': <Object>[],
            'engaged': true,
            'gear': 'drive',
          });
        final auto = AutoConnectController(
          target: FakeTarget(),
          probe: FakeProbe(),
          listNetworks: () async => [],
        );
        final settings = SettingsController(
          store: MemorySettingsStore(),
          initial: const AppSettings(renderQuality: RenderQuality.saver),
        );
        addTearDown(controller.dispose);
        addTearDown(auto.dispose);
        addTearDown(settings.dispose);
        final key = GlobalKey();
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                padding: const EdgeInsets.only(top: 24, bottom: 24),
              ),
              child: child!,
            ),
            home: RepaintBoundary(
              key: key,
              child: KovaLinkHome(
                controller: controller,
                settings: settings,
                autoConnect: auto,
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 100));
        expect(t.takeException(), isNull);
        final card = t.getRect(
          find.byKey(const ValueKey('navigation-card-scroll')),
        );
        debugPrint(
          'NAV_RECT $size scale=$scale card=$card settings=${t.getRect(find.byTooltip('설정'))}',
        );
        if (const bool.fromEnvironment('VERIFY_NAV_POSITION')) {
          expect(card.overlaps(t.getRect(find.byTooltip('설정'))), isFalse);
          expect(
            card.overlaps(t.getRect(find.byType(AutoConnectStatusChip))),
            isFalse,
          );
          expect(card.right, closeTo(size.width - HudLayout.margin, 0.1));
          expect(card.top, greaterThanOrEqualTo(24));
          expect(card.bottom, lessThan(size.height - 100));
        }
        await saveBoundary(
          t,
          key,
          'nav-${size.width.toInt()}-${size.height.toInt()}-$scale',
        );
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
