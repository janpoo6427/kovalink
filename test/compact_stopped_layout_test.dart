import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/app/kovalink_home.dart";
import "package:kovalink/src/models/road_scene.dart";
import "package:kovalink/src/services/auto_connect_controller.dart";
import "package:kovalink/src/services/gateway_controller.dart";
import "package:kovalink/src/settings/app_settings.dart";
import "support/fake_auto_connect.dart";

void main() {
  for (final reported in [false, true]) {
    testWidgets("stopped D no-nav mode clears status objects=$reported", (
      t,
    ) async {
      t.view.physicalSize = const Size(640, 336);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final controller = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = RoadScene.fromJson({
          "gear": "drive",
          "speedMps": 0,
          "monotonicTimeNanos": 1000000000,
          if (reported) "objects": [],
        });
      final settings = SettingsController(store: MemorySettingsStore());
      final auto = AutoConnectController(
        target: FakeTarget(),
        probe: FakeProbe(),
        listNetworks: () async => [],
      );
      addTearDown(controller.dispose);
      addTearDown(settings.dispose);
      addTearDown(auto.dispose);
      await t.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(padding: const EdgeInsets.only(top: 24, bottom: 24)),
            child: child!,
          ),
          home: KovaLinkHome(
            enableLegacyRoadForTesting: true,
            simulateDisplayModes: true,
            controller: controller,
            settings: settings,
            autoConnect: auto,
          ),
        ),
      );
      await t.pump();
      final mode = t.getRect(
        find.byKey(const ValueKey("road-view-mode-button")),
      );
      final missing = find.byKey(const ValueKey("objects-unavailable"));
      if (!reported) {
        expect(missing, findsOneWidget);
        expect(mode.overlaps(t.getRect(missing)), isFalse);
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }
}
