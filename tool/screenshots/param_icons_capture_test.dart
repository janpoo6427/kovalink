// Deterministic card-focused preview with production widgets and fixture data.
// KOVA_SHOT_DIR=... flutter test tool/screenshots/param_icons_capture_test.dart
// No device transport. The screen shell is a review harness.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../../test/support/fake_kova_gateway.dart';
import 'shot_support.dart';

void main() {
  for (final (name, size, scale) in [
    ('phone_412', const Size(412, 915), 1.0),
    ('narrow_320', const Size(320, 915), 1.0),
    ('large_320', const Size(320, 915), 1.6),
    ('large2x_320', const Size(320, 915), 2.0),
  ]) {
    testWidgets('parameter cards capture $name', (tester) async {
      await tester.runAsync(loadReviewFonts);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final catalog =
          jsonDecode(
                File(
                  'test/fixtures/kova_params_bundle_catalog.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      (catalog['settings'] as List).add(
        (loadKovaCatalogFixture()['settings'] as List).first,
      );
      (catalog['groups'] as List).add(
        (loadKovaCatalogFixture()['groups'] as List).first,
      );
      final fake = FakeKovaGateway(catalog: catalog);
      final kova = KovaParamsController(
        clientFactory: (endpoint, onError) => KovaParamsClient.tryCreate(
          endpoint,
          transport: fake,
          onError: onError,
        ),
        pollInterval: null,
      );
      final settings = SettingsController(store: MemorySettingsStore());
      await settings.setSettingFavorite(
        'navigation.speed_camera_profile',
        true,
      );
      await kova.connect('http://127.0.0.1:18082');
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              fontFamily: 'Roboto',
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
              appBar: AppBar(title: const Text('사용자 설정값')),
              body: AnimatedBuilder(
                animation: Listenable.merge([kova, settings]),
                builder: (context, _) => ListView(
                  children: [
                    for (final key in [
                      'navigation.speed_camera_profile',
                      'navigation.speed_bump_profile',
                      'steering.always_on',
                    ]) ...[
                      KovaSettingTile(
                        setting: kova.document!.setting(key)!,
                        document: kova.document!,
                        controller: kova,
                        settings: settings,
                      ),
                      const Divider(height: 1),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await saveBoundary(tester, boundary, name);
      final toggle = find.byKey(const ValueKey('kova-more-steering.always_on'));
      await tester.scrollUntilVisible(
        toggle,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await saveBoundary(tester, boundary, '${name}_toggle');
      expect(find.byType(Switch), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('kova-toggle-steering.always_on')),
        findsOneWidget,
      );
      await saveBoundary(tester, boundary, '${name}_detail');
      expect(fake.posts, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      kova.dispose();
      settings.dispose();
    });
  }
}
