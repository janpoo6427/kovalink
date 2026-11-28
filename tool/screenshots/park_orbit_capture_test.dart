import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'shot_support.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';

class CaptureParams extends KovaParamsController {
  CaptureParams() : super(pollInterval: null);
  @override
  KovaLinkStatus get status => KovaLinkStatus.connected;
}

RoadScene parked(String gear) => RoadScene.fromJson({
  'schemaVersion': 2,
  'monotonicTimeNanos': 1000000000,
  'gear': gear,
  'speedMps': 0,
  'roadType': 'city',
  'plannedPath': [
    for (var x = 0; x <= 120; x += 5) {'x': x, 'y': 0},
  ],
  'leftLane': [
    for (var x = 0; x <= 120; x += 5) {'x': x, 'y': 1.8},
  ],
  'rightLane': [
    for (var x = 0; x <= 120; x += 5) {'x': x, 'y': -1.8},
  ],
});
void main() {
  testWidgets('park showroom portrait and landscape transition captures', (
    tester,
  ) async {
    await tester.runAsync(loadReviewFonts);
    for (final entry in [
      ('portrait', const Size(412, 915)),
      ('landscape', const Size(915, 412)),
    ]) {
      tester.view.physicalSize = entry.$2;
      tester.view.devicePixelRatio = 1;
      final gateway = GatewayController()
        ..mode = GatewayMode.live
        ..lastTelemetryAt = DateTime.now()
        ..scene = parked('park');
      // Synthetic vehicle support document: visual test only, never app data.
      final params = CaptureParams()
        ..document = KovaParamsDocument.fromJson({
          'schemaVersion': 1,
          'revision': 1,
          'groups': [],
          'settings': [
            {
              'key': 'capture.features',
              'groupId': 'capture',
              'title': 'capture',
              'type': 'boolean',
              'dependencies': [
                for (final id in [
                  'independentLateralControl',
                  'openpilotLongitudinalApplied',
                  'blindSpotMonitor',
                  'blinkerOutput',
                ])
                  {'condition': id, 'title': id, 'state': 'met'},
              ],
            },
          ],
        });
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: KovaLinkApp.theme(Brightness.dark),
            home: Scaffold(
              body: RoadViewScreen(
                controller: gateway,
                kovaParams: params,
                renderQuality: RenderQuality.saver,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await saveBoundary(tester, key, 'showroom-${entry.$1}-park');
      final orbit = find.byKey(const ValueKey('park-orbit-gesture'));
      expect(orbit, findsOneWidget);
      await tester.drag(orbit, Offset(entry.$2.width * .23, 0));
      await tester.pump();
      await saveBoundary(tester, key, 'orbit-${entry.$1}-rotated');
      expect(find.byKey(const ValueKey('road-view-mode-button')), findsNothing);
      gateway.scene = parked('drive');
      gateway.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await saveBoundary(tester, key, 'showroom-${entry.$1}-transition');
      await tester.pump(const Duration(milliseconds: 600));
      await saveBoundary(tester, key, 'showroom-${entry.$1}-drive');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      gateway.dispose();
      params.dispose();
      tester.view.reset();
    }
  });
}
