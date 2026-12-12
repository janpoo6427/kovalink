// Actual SettingsScreen captures; disconnected controllers never access devices.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'shot_support.dart';

void main() {
  for (final (name, size, scale) in [
    ('narrow', const Size(320, 640), 1.0),
    ('portrait', const Size(412, 915), 1.0),
    ('short', const Size(640, 288), 1.0),
    ('narrow_scale3', const Size(320, 640), 3.0),
    ('short_scale3', const Size(640, 288), 3.0),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('pinned tabs $name ${brightness.name}', (tester) async {
        await tester.runAsync(loadReviewFonts);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final gateway = GatewayController();
        final settings = SettingsController(store: MemorySettingsStore());
        addTearDown(gateway.dispose);
        addTearDown(settings.dispose);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: KovaLinkApp.theme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: KovaPage(
                title: '설정',
                child: SettingsScreen(
                  controller: gateway,
                  settings: settings,
                  initialTab: SettingsTab.app,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final prefix = 'pinned_${name}_${brightness.name}';
        await saveBoundary(tester, boundary, '${prefix}_top');
        await tester.drag(
          find.byKey(const PageStorageKey('settings-scroll-app')),
          const Offset(0, -360),
        );
        await tester.pumpAndSettle();
        await saveBoundary(tester, boundary, '${prefix}_scrolled');
        final install = find.descendant(
          of: find.byKey(const ValueKey('settings-tabs')),
          matching: find.widgetWithText(TextButton, '설치 안내'),
        );
        await tester.ensureVisible(install);
        await tester.pumpAndSettle();
        await tester.tap(install);
        await tester.pumpAndSettle();
        await saveBoundary(tester, boundary, '${prefix}_install');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
