// Deterministic screenshots: in-memory transport only, no real endpoints.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../../test/support/fake_kova_gateway.dart';
import 'shot_support.dart';

void main() {
  for (final (name, size, scale) in [
    ('portrait320', const Size(320, 640), 1.0),
    ('portrait412', const Size(412, 915), 1.0),
    ('landscape640', const Size(640, 360), 1.0),
    ('largefont2', const Size(320, 640), 2.0),
  ]) {
    testWidgets('header capture $name', (tester) async {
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
      addTearDown(kova.dispose);
      addTearDown(gateway.dispose);
      addTearDown(settings.dispose);
      await kova.connect('http://127.0.0.1:18082');
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: KovaLinkApp.theme(Brightness.light),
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
                kovaParams: kova,
                settings: settings,
                initialTab: SettingsTab.app,
                onOpenConnect: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, '${name}_app');
      // Exercise the real tab selection, not a second unrelated screenshot tree.
      final tab = find.widgetWithText(TextButton, 'kovapilot');
      tester.widget<TextButton>(tab).onPressed!();
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, '${name}_overview');
      if (scale > 1) {
        await tester.ensureVisible(
          find.byKey(const ValueKey('kova-open-info')),
        );
        await tester.pumpAndSettle();
        await saveBoundary(tester, boundary, '${name}_header');
      }
      await tester.tap(find.byKey(const ValueKey('kova-open-info')));
      await tester.pumpAndSettle();
      await saveBoundary(tester, boundary, '${name}_info');
      expect(tester.takeException(), isNull);
      expect(fake.posts, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
