import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'shot_support.dart';

void main() {
  testWidgets('app settings version footer capture', (tester) async {
    await tester.runAsync(loadReviewFonts);
    // This tool is a flutter_test capture, outside the default test/ suite.
    // ignore: invalid_use_of_visible_for_testing_member
    PackageInfo.setMockInitialValues(
      appName: 'KovaLink',
      packageName: 'dev.kova.kovalink',
      version: '1.0.46',
      buildNumber: '47',
      buildSignature: '',
    );
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    final gateway = GatewayController();
    final settings = SettingsController(store: MemorySettingsStore());
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: KovaLinkApp.theme(Brightness.dark),
          home: KovaPage(
            title: '설정',
            child: SettingsScreen(controller: gateway, settings: settings),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Lazy sliver extents change as the longer settings help is laid out.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('app-version-footer')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await saveBoundary(tester, key, 'app-version-bottom');
    expect(find.text('KovaLink 1.0.46 · 빌드 46').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    gateway.dispose();
    settings.dispose();
    tester.view.reset();
  });
}
