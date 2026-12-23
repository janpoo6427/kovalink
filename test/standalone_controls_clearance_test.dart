import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show SceneLayers;
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'lane_guidance_strip_test.dart' as fixture;

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(640, 360),
    const Size(800, 600),
    const Size(800, 1200),
  ]) {
    for (final scale in [1.0, 2.0]) {
      for (final fresh in [false, true]) {
        testWidgets('standalone action clearance $size $scale fresh=$fresh', (
          t,
        ) async {
          await t.binding.setSurfaceSize(size);
          addTearDown(() => t.binding.setSurfaceSize(null));
          final g = GatewayController()
            ..mode = GatewayMode.demo
            ..scene = RoadScene.fromJson({
              ...fixture.frames['picture'] as Map<String, dynamic>,
              'tbt': null,
              'laneGuidance': [],
            });
          addTearDown(g.dispose);
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(scale),
                    padding: const EdgeInsets.only(bottom: 24),
                    disableAnimations: true,
                  ),
                  child: RoadViewScreen(
                    enableLegacyRoadForTesting: true,
                    controller: g,
                    enableFreshRoadDevelopment: fresh,
                    layers: const SceneLayers(scenery: false),
                  ),
                ),
              ),
            ),
          );
          await t.pump();
          final button = find.byKey(const ValueKey('road-view-mode-button'));
          final rect = t.getRect(button);
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));
          expect(rect.bottom, lessThanOrEqualTo(size.height - 24));
          expect(rect.left, greaterThanOrEqualTo(0));
          if (size.width >= 680 && scale == 1 && fresh) {
            expect(
              rect.overlaps(FreshLiveAdapter.egoBounds(size)!.inflate(12)),
              isFalse,
            );
            final projection = FreshProjection(size);
            final pts = <Offset>[];
            for (final x in [-11.0, -6.4]) {
              for (final y in [2.575, 4.425]) {
                for (final z in [0.0, 1.45]) {
                  final p = projection.project(
                    ScenePoint(forwardMeters: x, leftMeters: y, upMeters: z),
                  );
                  if (p != null) pts.add(p);
                }
              }
            }
            final rear = Rect.fromLTRB(
              pts.map((p) => p.dx).reduce((a, b) => a < b ? a : b),
              pts.map((p) => p.dy).reduce((a, b) => a < b ? a : b),
              pts.map((p) => p.dx).reduce((a, b) => a > b ? a : b),
              pts.map((p) => p.dy).reduce((a, b) => a > b ? a : b),
            );
            expect(rect.overlaps(rear), isFalse);
          }
          await t.tap(button);
          await t.pump();
          expect(find.byTooltip('카메라에 도로 겹쳐 보기'), findsOneWidget);
          await t.tap(button);
          await t.pump();
          expect(find.byTooltip('3D 화면으로 바꾸기'), findsOneWidget);
          await t.tap(button);
          await t.pump();
          expect(find.byTooltip('카메라 화면으로 바꾸기'), findsOneWidget);
          await t.tap(find.byKey(const ValueKey('road-showroom-toggle')));
          await t.pump();
          final summary = t.getRect(
            find.byKey(const PageStorageKey('showroom-summary-scroll')),
          );
          final toggle = t.getRect(
            find.byKey(const ValueKey('road-showroom-toggle')),
          );
          expect(summary.height, greaterThan(0));
          expect(summary.overlaps(toggle), isFalse);
          expect(toggle.bottom, lessThanOrEqualTo(size.height - 24));
          expect(toggle.height, greaterThanOrEqualTo(48));
          await t.tap(find.byKey(const ValueKey('road-showroom-toggle')));
          await t.pump();
          expect(
            find.byKey(const ValueKey('road-view-mode-button')),
            findsOneWidget,
          );
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
