import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/connect/auto_connect_panel.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/features/road_view/hud/vehicle_lane_guidance.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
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
    const Size(915, 412),
    const Size(320, 640),
    const Size(1200, 900),
    const Size(640, 336),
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
        final card = t.getRect(find.byKey(const ValueKey('tbt-card')));
        final lanes = t.getRect(
          find.byKey(const ValueKey('vehicle-lane-guidance')),
        );
        final signals = t.getRect(find.byType(SignalPill));
        expect(card.top, greaterThanOrEqualTo(signals.bottom + HudLayout.gap));
        expect(lanes.top, card.bottom);
        expect(find.text('차로 안내'), findsNothing);
        final effective =
            MediaQuery.textScalerOf(
              t.element(find.byType(DriveHud)),
            ).scale(14) /
            14;
        debugPrint('EFFECTIVE_SCALE $size requested=$scale actual=$effective');
        final hudElement = t.element(find.byType(DriveHud));
        final hud = t.widget<DriveHud>(find.byType(DriveHud));
        final hudSize = t.getSize(find.byType(DriveHud));
        final layout = HudLayout(
          hudSize,
          compact: hud.compact,
          showNumbers: hud.showNumbers,
          bottomInset: MediaQuery.paddingOf(hudElement).bottom,
          bottomControlsReserved: hud.bottomControlsReserved,
          lowHeightRail: hud.lowHeightRail,
          textScale: effective,
          navigationSize: NavCards.measure(
            hudElement,
            controller.scene,
            maxWidth: HudLayout.navigationMaxWidth(
              hudSize,
              lowHeightRail: hud.lowHeightRail,
            ),
            landscape: hudSize.width > hudSize.height,
            showLanes: true,
          ),
        );
        debugPrint(
          'NAV_SHIFT $size requested=$scale oldTop=${layout.previousNavigationTop} '
          'newTop=${layout.navigationArea.top} rise=${layout.navigationRise} half=${layout.navigationRise / 2} '
          'projectedEgo=${hud.projectedEgo}',
        );
        final cap = homeTextScaleCap(Size(size.width, size.height - 48));
        expect(effective, scale < cap ? scale : cap);
        for (final element in find.byType(CustomPaint).evaluate()) {
          final painter = (element.widget as CustomPaint).painter;
          if (painter is RoadWorldPainter) {
            final box = element.renderObject! as RenderBox;
            final recorder = ui.PictureRecorder();
            Rect? ego;
            RoadWorldPainter(
              scene: painter.scene,
              vehicle: painter.vehicle,
              viewpoint: painter.viewpoint,
              theme: painter.theme,
              layers: painter.layers,
              egoMesh: painter.egoMesh,
              director: painter.director,
              options: painter.options,
              onVehicleDrawn: (object, pose, stats) {
                if (object == null) ego = stats.bounds;
              },
            ).paint(Canvas(recorder), box.size);
            recorder.endRecording().dispose();
            if (ego != null) {
              final globalEgo = ego!.shift(box.localToGlobal(Offset.zero));
              expect(lanes.overlaps(globalEgo), isFalse);
              for (final control in [
                find.byTooltip('설정'),
                find.byType(AutoConnectStatusChip),
                find.byKey(const ValueKey('road-view-mode-button')),
              ]) {
                expect(
                  globalEgo.overlaps(t.getRect(control)),
                  isFalse,
                  reason: 'rendered ego must not be hidden behind footer',
                );
              }
              expect(
                globalEgo.bottom,
                lessThanOrEqualTo(t.getRect(find.byTooltip('설정')).bottom),
              );
              expect(
                card.overlaps(globalEgo),
                isFalse,
                reason:
                    'navigation must not cover the rendered ego: $globalEgo',
              );
            }
            // Release1.0.46 portrait camera equations, evaluated on the same
            // fixture/viewport/model. This is analytic baseline evidence, not
            // a separately-rendered release capture.
            if (hudSize.height > hudSize.width) {
              final baseFrame = SceneDirector().update(
                controller.scene,
                box.size,
                viewpoint: painter.viewpoint,
                vehicle: painter.vehicle,
              );
              final baseCamera = baseFrame.camera as PerspectiveCamera;
              final baseEgo = VehicleLaneGuidance.projectEgo(
                baseFrame,
                box.size,
                painter.vehicle,
              )!;
              final available =
                  (layout.previousNavigationTop -
                          24 -
                          layout.cockpitArea.bottom -
                          16)
                      .clamp(32.0, double.infinity);
              final fit =
                  (available /
                          (baseEgo.bottom - baseCamera.horizonY).clamp(
                            1.0,
                            double.infinity,
                          ))
                      .clamp(.12, .80);
              final bottom =
                  baseCamera.center.dy +
                  (baseEgo.bottom - baseCamera.center.dy) * fit;
              final oldCamera = available < 200
                  ? PerspectiveCamera(
                      eye: const V3(-14, 0, 4),
                      pitchRadians: .05,
                      focalPixels: (available * 2.2).clamp(
                        0,
                        box.size.width * .625,
                      ),
                      center: Offset(
                        box.size.width / 2,
                        layout.cockpitArea.bottom + 30,
                      ),
                      viewportSize: box.size,
                    )
                  : PerspectiveCamera(
                      eye: baseCamera.eye,
                      pitchRadians: baseCamera.pitchRadians,
                      yawRadians: baseCamera.yawRadians,
                      focalPixels: baseCamera.focalPixels * fit,
                      center: Offset(
                        baseCamera.center.dx,
                        baseCamera.center.dy -
                            (bottom - layout.previousNavigationTop + 24),
                      ),
                      viewportSize: box.size,
                    );
              final oldEgo = VehicleLaneGuidance.projectEgo(
                DirectorFrame(
                  camera: oldCamera,
                  rollRadians: baseFrame.rollRadians,
                ),
                box.size,
                painter.vehicle,
              )!;
              final nextEgo = hud.projectedEgo!;
              debugPrint(
                'BASELINE_EGO_ANALYTIC $size requested=$scale old=$oldEgo new=$nextEgo '
                'centerDown=${nextEgo.center.dy - oldEgo.center.dy} bottomDown=${nextEgo.bottom - oldEgo.bottom}',
              );
              expect(nextEgo.center.dy, greaterThan(oldEgo.center.dy));
            }
            debugPrint(
              'EGO_RECT $size scale=$scale local=$ego origin=${box.localToGlobal(Offset.zero)}',
            );
          }
        }
        debugPrint(
          'NAV_RECT $size scale=$scale card=$card settings=${t.getRect(find.byTooltip('설정'))}',
        );
        {
          final speed = t.getRect(find.byKey(const ValueKey('speed-number')));
          final set = t.getRect(find.byType(SetSpeedSign));
          final limit = t.getRect(find.byType(SpeedLimitSign));
          final gear = t.getRect(find.byType(GearRow));
          expect(set.width, 64);
          expect(limit.width, 64);
          expect(
            limit.left - set.right,
            8,
          ); // Existing source spacing, unchanged.
          expect(set.top, limit.top);
          expect(set.overlaps(speed), isFalse);
          expect(set.overlaps(gear), isFalse);
          expect(card.overlaps(t.getRect(find.byType(SignalPill))), isFalse);
          expect(
            t
                .getRect(
                  find.byKey(const ValueKey('drive-vehicle-support-chip')),
                )
                .overlaps(t.getRect(find.byType(SignalPill))),
            isFalse,
          );
          if (scale == 1 && size.width < size.height) {
            expect(set.top, closeTo(speed.top, .01));
            // Full home fixture measured before the fix: both portrait
            // cards ended at y=431; signs were at y=114 instead of y=38.
            expect(set.top, 40); // Baseline safe-area 24 + speedTop 16.
            expect(speed.height, greaterThanOrEqualTo(36));
            final instruction = t.getRect(find.text('역삼역 좌회전'));
            expect(instruction.top, greaterThanOrEqualTo(card.top));
            expect(instruction.bottom, lessThanOrEqualTo(card.bottom));
          }
          expect(
            card.overlaps(
              t.getRect(find.byKey(const ValueKey('road-view-mode-button'))),
            ),
            isFalse,
          );
          expect(card.overlaps(t.getRect(find.byTooltip('설정'))), isFalse);
          expect(
            card.overlaps(t.getRect(find.byType(AutoConnectStatusChip))),
            isFalse,
          );
          expect(card.right, closeTo(size.width - HudLayout.margin, 0.1));
          expect(card.top, greaterThanOrEqualTo(24));
          expect(lanes.bottom, lessThanOrEqualTo(size.height - 24));
        }
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('tbt-card')),
            matching: find.byType(Scrollable),
          ),
          findsNothing,
        );
        for (final text in [
          '역삼역 좌회전',
          '다음 1.2 km',
          '목적지까지 12.3 km · 14분',
          'TMAP 연결 · 0.3초 전 받음',
        ]) {
          final found = find.text(text);
          expect(found, findsOneWidget);
          final bounds = t.getRect(found);
          expect(bounds.top, greaterThanOrEqualTo(card.top));
          expect(bounds.bottom, lessThanOrEqualTo(card.bottom));
          expect(bounds.left, greaterThanOrEqualTo(card.left));
          expect(bounds.right, lessThanOrEqualTo(card.right));
        }
        final support = t.getRect(
          find.byKey(const ValueKey('drive-vehicle-support-chip')),
        );
        for (final control in [
          find.byTooltip('설정'),
          find.byType(AutoConnectStatusChip),
          find.byKey(const ValueKey('road-view-mode-button')),
        ]) {
          expect(support.overlaps(t.getRect(control)), isFalse);
          expect(card.overlaps(t.getRect(control)), isFalse);
          expect(control.hitTestable(), findsOneWidget);
        }
        if (size == const Size(640, 336)) {
          await t.tap(find.byTooltip('카메라 화면으로 바꾸기'));
          await t.pump();
          expect(find.byKey(const ValueKey('camera-notice')), findsOneWidget);
          await t.tap(find.byTooltip('카메라에 도로 겹쳐 보기'));
          await t.pump();
        }
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
