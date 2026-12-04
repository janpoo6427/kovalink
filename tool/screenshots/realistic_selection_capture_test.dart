import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';
import 'shot_support.dart';

void main() {
  testWidgets('both model choices persist through actual settings taps', (
    tester,
  ) async {
    await tester.runAsync(loadReviewFonts);
    tester.view.physicalSize = const Size(1000, 3600);
    tester.view.devicePixelRatio = 1;
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('sculpted_selection_'),
    ))!;
    final settings = SettingsController(store: MemorySettingsStore());
    final library = VehicleModelLibrary(storageRoot: () async => root);
    final key = GlobalKey();
    final controller = GatewayController();
    final model = ValueNotifier(VehicleModelLoadResult.bundledDefault);
    await tester.pumpWidget(
      MaterialApp(
        theme: KovaLinkApp.theme(Brightness.dark),
        home: RepaintBoundary(
          key: key,
          child: SettingsScreen(
            controller: controller,
            settings: settings,
            vehicleModel: model,
            library: library,
          ),
        ),
      ),
    );
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    for (final id in ['kovalink-sedan', 'kovalink-basic']) {
      final tile = find.byKey(ValueKey('model-$id'));
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(settings.value.vehicleModelId, id);
      model.value = (await tester.runAsync(() => library.load(id)))!;
      await tester.pump();
      await saveBoundary(tester, key, 'selected-$id');
    }
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => root.delete(recursive: true));
    tester.view.reset();
    controller.dispose();
    model.dispose();
  });
}
