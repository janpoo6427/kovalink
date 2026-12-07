import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/connect/auto_connect_panel.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'footer_mode_test.dart';
import '../tool/screenshots/shot_support.dart';

void main() {
  testWidgets('existing connection header fits 320 at 300 percent text', (
    t,
  ) async {
    await loadReviewFonts();
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final auto = FooterLongStatus();
    final settings = SettingsController(store: MemorySettingsStore());
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(3)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: AutoConnectPanel(controller: auto, settings: settings),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('auto-connect-switch')).hitTestable(),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox());
    auto.dispose();
    settings.dispose();
  });
}
