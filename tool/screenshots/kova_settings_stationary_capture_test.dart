import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_theme.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import '../../test/support/fake_kova_gateway.dart';
import 'shot_support.dart';

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('ignition-on parked saving detail $scale', (t) async {
      await t.runAsync(loadReviewFonts);
      t.view.physicalSize = const Size(320, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final fake = FakeKovaGateway(offroad: false)..parked = true;
      final c = KovaParamsController(
        pollInterval: null,
        clientFactory: (e, onError) =>
            KovaParamsClient.tryCreate(e, transport: fake, onError: onError),
      );
      addTearDown(c.dispose);
      await c.connect('http://127.0.0.1:18082');
      final boundary = GlobalKey();
      await t.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            theme: KovaTheme.light(),
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: SafeArea(
                child: SingleChildScrollView(
                  child: KovaSettingTile(
                    setting: c.document!.setting('steering.always_on')!,
                    document: c.document!,
                    controller: c,
                    detail: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('시동이 켜져 있어도'), findsOneWidget);
      await t.ensureVisible(find.textContaining('시동이 켜져 있어도'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await saveBoundary(t, boundary, 'parked-setting-scale${scale.toInt()}');
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
