import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show SceneLayers;
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'lane_guidance_strip_test.dart' as fixture;

void main() {
  for (final enabled in [false, true]) {
    for (final size in [const Size(800, 600), const Size(800, 1200)]) {
      testWidgets('shared HUD no overlap fresh=$enabled $size', (t) async {
        await t.binding.setSurfaceSize(size);
        addTearDown(() => t.binding.setSurfaceSize(null));
        final payload = {...fixture.frames['picture'] as Map<String, dynamic>};
        final g = GatewayController()
          ..mode = GatewayMode.demo
          ..scene = RoadScene.fromJson(payload);
        addTearDown(g.dispose);
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(size: size, disableAnimations: true),
                child: RoadViewScreen(
                  controller: g,
                  enableFreshRoadDevelopment: enabled,
                  layers: const SceneLayers(scenery: false),
                ),
              ),
            ),
          ),
        );
        await t.pump();
        final card = t.getRect(find.byKey(const ValueKey('tbt-card')));
        if (enabled) {
          // Fresh uses inline SET/GEAR rather than the old top-right sign bank.
          for (final key in ['speed-number', 'gear-plate', 'fresh-set-speed']) {
            expect(
              card.overlaps(t.getRect(find.byKey(ValueKey(key)))),
              isFalse,
            );
          }
          expect(card.overlaps(t.getRect(find.byType(SignalPill))), isFalse);
        } else {
          expect(card.top, greaterThanOrEqualTo(114));
          expect(
            card.overlaps(
              Rect.fromLTRB(size.width - 152, 16, size.width - 16, 106),
            ),
            isFalse,
          );
          expect(card.overlaps(const Rect.fromLTWH(180, 16, 64, 90)), isFalse);
        }
        g.scene = RoadScene.fromJson({...payload, 'tbt': null});
        g.notifyListeners();
        await t.pump();
        final lane = find.byKey(const ValueKey('vehicle-lane-guidance'));
        expect(lane, findsOneWidget);
        final rect = t.getRect(lane);
        final hud = t.widget<DriveHud>(find.byType(DriveHud));
        expect(hud.projectedEgo, isNotNull);
        expect(rect.overlaps(hud.projectedEgo!.inflate(16)), isFalse);
        expect(rect.bottom, lessThan(hud.projectedEgo!.top));
        if (enabled) {
          expect(
            rect.overlaps(FreshLiveAdapter.egoBounds(size)!.inflate(16)),
            isFalse,
          );
          expect(
            find.byKey(const ValueKey('fresh-road-development-surface')),
            findsOneWidget,
          );
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
