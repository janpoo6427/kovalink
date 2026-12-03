import 'dart:ui' as ui;
import 'package:kovalink/src/features/road_view/hud/vehicle_lane_guidance.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/connect/auto_connect_panel.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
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
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('navigation ${size.width} ${size.height} scale $scale', (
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
            ...fixture.frame(
              navigation: fixture.v2,
              tbt: {
                ...fixture.turn,
                'maneuver': 'turnRight',
                'mainText': '역삼역 우회전',
              },
            ),
            'laneGuidance':
                (jsonDecode(
                      File(
                        'test/fixtures/lane_guidance_frames.json',
                      ).readAsStringSync(),
                    )
                    as Map<String, dynamic>)['picture']['laneGuidance'],
            'objects': <Object>[],
            'engaged': true,
            'setSpeedMps': 16.67,
            'speedLimitKph': 120,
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
              child: Stack(
                fit: StackFit.expand,
                children: [
                  KovaLinkHome(
                    controller: controller,
                    settings: settings,
                    autoConnect: auto,
                  ),
                  const Positioned(
                    top: 2,
                    left: 4,
                    child: Material(
                      color: Colors.white,
                      child: Text(
                        'FIXTURE · NOT VEHICLE EVIDENCE',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.deepPurple,
                          backgroundColor: Colors.white,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 100));
        await saveBoundary(
          t,
          key,
          '${const String.fromEnvironment('LANE_PHASE', defaultValue: 'vehicle-after')}-${size.width.toInt()}-${size.height.toInt()}-$scale',
        );
        expect(t.takeException(), isNull);
        if (const String.fromEnvironment(
              'LANE_PHASE',
              defaultValue: 'vehicle-after',
            ) ==
            'vehicle-after') {
          for (final e in find.byType(VehicleLaneGuidance).evaluate()) {
            final w = e.widget as VehicleLaneGuidance;
            debugPrint(
              'PLACEMENT ego=${w.ego} size=${w.layout.size} nav=${w.layout.navigationArea} result=${VehicleLaneGuidance.placement(w.ego, w.layout, 4, scale)}',
            );
          }
          final guide = find.byKey(const ValueKey('vehicle-lane-guidance'));
          {
            expect(guide, findsOneWidget);
            final strip = t.getRect(
              find.byKey(const ValueKey('lane-guidance-strip')),
            );
            expect(strip.height, 26);
            final badge = t.getRect(guide);
            final glyph = t.renderObject<RenderBox>(
              find.byKey(const ValueKey('lane-combined-arrow-2')),
            );
            final paintedGlyph = MatrixUtils.transformRect(
              glyph.getTransformTo(null),
              Offset.zero & glyph.size,
            );
            expect(paintedGlyph.width, greaterThanOrEqualTo(24));
            expect(paintedGlyph.height, greaterThanOrEqualTo(20));

            final title = find.text('차로 안내');
            if (title.evaluate().isNotEmpty) {
              expect(t.getRect(title).bottom, lessThanOrEqualTo(strip.top));
              expect(strip.bottom, lessThanOrEqualTo(badge.bottom - 6));
            } else {
              expect(find.text('차로'), findsOneWidget);
              expect(strip.bottom, lessThanOrEqualTo(badge.bottom - 2));
            }
            debugPrint('BADGE_RECT $size scale=$scale $badge');
            for (final index in [2, 3]) {
              final marker = find.byKey(ValueKey('lane-recommendation-$index'));
              final markerBox = t.renderObject<RenderBox>(marker);
              debugPrint(
                'MARKER $size scale=$scale index=$index rect=${t.getRect(marker)} cell=${t.getRect(find.byKey(ValueKey("guidance-lane-$index")))}',
              );
              final markerRect = t.getRect(marker);
              final cell = t.getRect(
                find.byKey(ValueKey('guidance-lane-$index')),
              );
              expect(markerRect.height, 3);
              expect(markerRect.width, greaterThanOrEqualTo(16));
              expect(cell.bottom - markerRect.bottom, greaterThanOrEqualTo(2));
              expect(markerRect.left - cell.left, greaterThanOrEqualTo(5));
              // Check painted pixels, not only widget boxes, to catch clips or
              // later siblings covering the marker in the actual full screen.
              await t.runAsync(() async {
                final boundary =
                    key.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary;
                final image = await boundary.toImage();
                final bytes = (await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                ))!;
                final origin = boundary.localToGlobal(Offset.zero);
                final x = (markerRect.center.dx - origin.dx).floor();
                final y = (markerRect.top - origin.dy).round();
                for (var dy = 0; dy < 3; dy++) {
                  for (var dx = -8; dx < 8; dx++) {
                    final offset = ((y + dy) * image.width + x + dx) * 4;
                    for (var channel = 0; channel < 3; channel++) {
                      expect(
                        bytes.getUint8(offset + channel),
                        255,
                        reason:
                            'recommendation must paint 16x3 solid white pixels',
                      );
                    }
                  }
                }
                image.dispose();
              });
              RenderObject child = markerBox;
              while (child.parent != null) {
                final parent = child.parent!;
                final clip = parent.describeApproximatePaintClip(child);
                final markerInParent = MatrixUtils.transformRect(
                  markerBox.getTransformTo(parent),
                  Offset.zero & markerBox.size,
                );
                if (clip != null) {
                  debugPrint(
                    'PAINT_CLIP ${parent.runtimeType} clip=$clip marker=$markerInParent',
                  );
                  expect(
                    clip.left,
                    lessThanOrEqualTo(markerInParent.left + .01),
                  );
                  expect(clip.top, lessThanOrEqualTo(markerInParent.top + .01));
                  expect(
                    clip.right,
                    greaterThanOrEqualTo(markerInParent.right - .01),
                  );
                  expect(
                    clip.bottom,
                    greaterThanOrEqualTo(markerInParent.bottom - .01),
                  );
                }
                child = parent;
              }
            }
          }
        }
        final card = t.getRect(find.byKey(const ValueKey('tbt-card')));
        final effective =
            MediaQuery.textScalerOf(
              t.element(find.byType(DriveHud)),
            ).scale(14) /
            14;
        debugPrint('EFFECTIVE_SCALE $size requested=$scale actual=$effective');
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
              final badge = find.byKey(const ValueKey('vehicle-lane-guidance'));
              if (badge.evaluate().isNotEmpty) {
                final rect = t.getRect(badge);
                expect(
                  rect.top,
                  greaterThan(globalEgo.bottom),
                  reason: 'lane badge below actual drawn vehicle',
                );
                expect(rect.overlaps(card), isFalse);
                for (final control in [
                  find.byTooltip('설정'),
                  find.byType(AutoConnectStatusChip),
                  find.byKey(const ValueKey('road-view-mode-button')),
                ]) {
                  expect(rect.overlaps(t.getRect(control)), isFalse);
                }
              }
              expect(
                card.overlaps(globalEgo),
                isFalse,
                reason:
                    'navigation must not cover the rendered ego: $globalEgo',
              );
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
          expect(limit.left - set.right, 12);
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
            expect(set.top, 38);
            expect(speed.height, greaterThanOrEqualTo(36));
            final instruction = t.getRect(find.text('역삼역 우회전'));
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
          expect(card.bottom, lessThan(size.height - 80));
        }
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('tbt-card')),
            matching: find.byType(Scrollable),
          ),
          findsNothing,
        );
        for (final text in [
          '역삼역 우회전',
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
          expect(
            find.byKey(const ValueKey('vehicle-lane-guidance')),
            findsNothing,
          );
          final notice = t.getRect(find.byKey(const ValueKey('camera-notice')));
          expect(
            card.overlaps(notice),
            isFalse,
            reason: 'lane guidance must clear camera notice',
          );
          await saveBoundary(
            t,
            key,
            '${const String.fromEnvironment('LANE_PHASE', defaultValue: 'vehicle-after')}-camera-640-336-$scale',
          );
          await t.tap(find.byTooltip('카메라에 도로 겹쳐 보기'));
          await t.pump();
        }
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
