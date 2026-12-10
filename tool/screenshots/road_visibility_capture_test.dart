import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../../test/nav_cards_test.dart' as fixture;
import '../../test/support/fake_auto_connect.dart';
import 'shot_support.dart';

void main() {
  for (final size in [
    const Size(412, 915),
    const Size(800, 360),
    const Size(915, 364),
    const Size(1280, 480),
    const Size(640, 288),
  ]) {
    for (final scale in [1.0, 3.0]) {
      testWidgets('navigation stack ${size.width} ${size.height} scale $scale', (
        t,
      ) async {
        await loadReviewFonts();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final controller = GatewayController()
          ..mode = GatewayMode.live
          ..lastTelemetryAt = DateTime.now()
          ..scene = RoadScene.fromJson({
            ...fixture.frame(navigation: fixture.v2, tbt: fixture.turn),
            'leftBlinker': true,
            'laneGuidance': [
              {
                'directions': ['left'],
                'recommended': true,
              },
              {
                'directions': ['straight'],
                'recommended': false,
              },
              {
                'directions': ['straight', 'right'],
                'recommended': false,
              },
            ],
            'objects': <Object>[],
            'engaged': true,
            'gear': 'drive',
          });
        final auto = AutoConnectController(
          target: FakeTarget(),
          probe: FakeProbe(),
          listNetworks: () async => [],
        );
        final settings = SettingsController(
          store: MemorySettingsStore(),
          initial: const AppSettings(renderQuality: RenderQuality.saver),
        );
        addTearDown(controller.dispose);
        addTearDown(auto.dispose);
        addTearDown(settings.dispose);
        final key = GlobalKey();
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                padding: const EdgeInsets.only(top: 24, bottom: 24),
              ),
              child: child!,
            ),
            home: RepaintBoundary(
              key: key,
              child: KovaLinkHome(
                controller: controller,
                settings: settings,
                autoConnect: auto,
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 100));
        await saveBoundary(
          t,
          key,
          'nav-stack-${size.width.toInt()}-${size.height.toInt()}-$scale',
        );
        expect(t.takeException(), isNull);
        final signals = t.getRect(find.byType(SignalPill));
        final card = t.getRect(find.byKey(const ValueKey('tbt-card')));
        final lanes = t.getRect(
          find.byKey(const ValueKey('vehicle-lane-guidance')),
        );
        final signs = t
            .getRect(find.byType(SetSpeedSign))
            .expandToInclude(t.getRect(find.byType(SpeedLimitSign)));
        final support = t.getRect(
          find.byKey(const ValueKey('drive-vehicle-support-chip')),
        );
        final footer = t.getRect(find.byKey(const ValueKey('home-action-row')));
        final hud = t.widget<DriveHud>(find.byType(DriveHud));
        final origin = t.getTopLeft(find.byType(DriveHud));
        final ego = hud.projectedEgo?.shift(origin);
        final painter = t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((w) => w.painter)
            .whereType<RoadWorldPainter>()
            .single;
        debugPrint(
          'GEOMETRY $size scale=$scale signal=$signals card=$card lanes=$lanes signs=$signs support=$support footer=$footer ego=$ego horizon=${painter.director?.camera.horizonY}',
        );
        if (size.width > size.height) {
          final cam = painter.director!.camera;
          final roadTop = card.bottom > lanes.bottom
              ? card.bottom
              : lanes.bottom;
          for (final distance in [30.0, 60.0, 100.0]) {
            final point = cam.project(V3(distance, 0, 0))!.offset + origin;
            final left = cam.project(V3(distance, 1.75, 0))!.offset + origin;
            final right = cam.project(V3(distance, -1.75, 0))!.offset + origin;
            debugPrint(
              'FORWARD $size scale=$scale meters=$distance point=$point laneWidth=${right.dx - left.dx} visible=${point.dy >= roadTop && (ego == null || point.dy < ego.top)}',
            );
            expect(point.dy, greaterThanOrEqualTo(roadTop));
            expect(point.dy, lessThan(ego!.top));
          }
          debugPrint(
            'FORWARD_GAP $size scale=$scale pixels=${ego!.top - roadTop}',
          );
          expect(card.left, greaterThanOrEqualTo(signals.right));
          expect(card.top, signals.top);
          expect(support.overlaps(footer), isFalse);
          expect(signs.overlaps(footer), isFalse);
          expect(card.overlaps(signs), isFalse);
          {
            expect(card.overlaps(ego), isFalse);
            expect(lanes.overlaps(ego), isFalse);
            expect(signs.overlaps(ego), isFalse);
            expect(footer.overlaps(ego), isFalse);
          }
        }
        if (size.width > size.height) {
          final initialSignal = signals;
          final initialFooter = footer;
          // Stop/start keeps shell viewport and signal/controls fixed.
          controller.scene = RoadScene.fromJson({
            ...fixture.frame(navigation: fixture.v2, tbt: fixture.turn),
            'speedMps': 0.0,
            'objects': <Object>[],
            'engaged': true,
          });
          controller.notifyListeners();
          await t.pump();
          expect(t.getRect(find.byType(SignalPill)), initialSignal);
          expect(
            t.getRect(find.byKey(const ValueKey('home-action-row'))),
            initialFooter,
          );
          // No-nav and missing-object notice retain their original meaning.
          controller.scene = RoadScene.fromJson({
            ...fixture.frame(),
            'speedMps': 16.0,
          });
          controller.notifyListeners();
          await t.pump();
          await t.pump(const Duration(milliseconds: 600));
          expect(find.byType(TbtCard), findsNothing);
          expect(
            find.byKey(const ValueKey('objects-unavailable')),
            findsOneWidget,
          );
          final nextHud = t.widget<DriveHud>(find.byType(DriveHud));
          expect(nextHud.projectedEgo, isNotNull);
          expect(nextHud.projectedEgo!.isFinite, isTrue);
          expect(
            t
                .getRect(find.byKey(const ValueKey('objects-unavailable')))
                .overlaps(
                  t.getRect(find.byKey(const ValueKey('home-action-row'))),
                ),
            isFalse,
          );
          expect(t.takeException(), isNull);
        }
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
