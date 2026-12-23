import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_theme.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'section_average_test.dart' as section;
import 'lane_guidance_strip_test.dart' as lanes;
import 'support/fake_auto_connect.dart';
import '../tool/screenshots/shot_support.dart';

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(412, 915),
    const Size(640, 336),
    const Size(915, 412),
    const Size(1200, 900),
  ]) {
    for (final scale in [1.0, 2.0, 3.0]) {
      for (final night in [false, true]) {
        testWidgets('actual Home edge rails $size scale=$scale night=$night', (
          t,
        ) async {
          await loadReviewFonts();
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          Map<String, dynamic> payload(bool signal) => {
            ...lanes.frames['picture'] as Map<String, dynamic>,
            ...section.frame(section: section.contract()),
            'laneGuidance': [
              {
                'directions': ['left'],
                'recommended': true,
              },
              {
                'directions': ['straight'],
                'recommended': false,
              },
            ],
            'leftBlinker': true,
            'rightBlinker': true,
            'trafficSignal': signal
                ? {
                    'state': 'red',
                    'remainingSeconds': 25,
                    'distanceMeters': 150,
                  }
                : null,
            'objects': [
              {
                'id': 1,
                'kind': 'vehicle',
                'distanceMeters': 25,
                'leftMeters': 0,
                'relativeSpeedMps': 0,
                'isLead': true,
              },
            ],
          };
          final g = GatewayController()
            ..mode = GatewayMode.live
            ..lastTelemetryAt = DateTime.now()
            ..scene = RoadScene.fromJson(payload(true));
          final auto = AutoConnectController(
            target: FakeTarget(),
            probe: FakeProbe(),
            listNetworks: () async => [],
          );
          final settings = SettingsController(
            store: MemorySettingsStore(),
            initial: AppSettings(
              renderQuality: RenderQuality.saver,
              sceneTheme: night ? SceneTheme.night : SceneTheme.clear,
            ),
          );
          addTearDown(g.dispose);
          addTearDown(auto.dispose);
          addTearDown(settings.dispose);
          final key = GlobalKey();
          Future<void> pump() async {
            await t.pumpWidget(
              MaterialApp(
                debugShowCheckedModeBanner: false,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                    disableAnimations: true,
                    padding: const EdgeInsets.only(top: 24, bottom: 24),
                  ),
                  child: child!,
                ),
                home: RepaintBoundary(
                  key: key,
                  child: KovaLinkHome(
                    enableLegacyRoadForTesting: true,
                    controller: g,
                    settings: settings,
                    autoConnect: auto,
                  ),
                ),
              ),
            );
            await t.pump(const Duration(milliseconds: 100));
          }

          await pump();
          expect(t.takeException(), isNull);
          Rect rect(String k) => t.getRect(find.byKey(ValueKey(k)));
          final hudBox = t.getRect(find.byType(DriveHud));
          final left = rect('blinker-left'), right = rect('blinker-right');
          expect(right.center.dx - left.center.dx, 50);
          expect(right.right, lessThan(hudBox.center.dx));
          final route = rect('fresh-navigation-rail');
          expect(route.top, closeTo(hudBox.top + 16, 1));
          expect(route.right, closeTo(hudBox.right - 16, 1));
          expect(route.width, lessThanOrEqualTo(hudBox.width * .5));
          final instruments = section.instruments(t, fresh: true)
            ..remove('route');
          final sectionBox = t.getRect(section.sectionFinder());
          for (final entry in instruments.entries) {
            expect(
              route.overlaps(entry.value),
              isFalse,
              reason: 'route vs ${entry.key}: $route ${entry.value}',
            );
            expect(
              sectionBox.overlaps(entry.value),
              isFalse,
              reason: 'section vs ${entry.key}',
            );
          }
          final hud = t.widget<DriveHud>(find.byType(DriveHud));
          expect(
            route.overlaps(hud.projectedEgo!.shift(hudBox.topLeft)),
            isFalse,
          );
          final ego = hud.projectedEgo!.shift(hudBox.topLeft);
          for (final entry in instruments.entries) {
            expect(
              entry.value.overlaps(ego),
              isFalse,
              reason: '${entry.key} vs ego',
            );
          }
          expect(sectionBox.overlaps(ego), isFalse);
          // Home overlays its 48px actions only in low-height landscape.
          final instrumentViewport = rect('fresh-instruments-scroll');
          if (hud.lowHeightRail) {
            expect(
              instrumentViewport.bottom,
              lessThanOrEqualTo(hudBox.bottom - 48),
            );
          }
          for (final entry in instruments.entries.where(
            (e) => e.key != 'signal',
          )) {
            expect(
              instrumentViewport.contains(entry.value.center),
              isTrue,
              reason: '${entry.key} outside visible instrument rail',
            );
          }
          expect(instrumentViewport.contains(sectionBox.center), isTrue);
          final values = instruments.values.toList();
          for (var i = 0; i < values.length; i++) {
            for (var j = i + 1; j < values.length; j++) {
              expect(
                values[i].overlaps(values[j]),
                isFalse,
                reason: 'instrument overlap ${values[i]} ${values[j]}',
              );
            }
          }
          expect(find.text('구간 평균 83'), findsOneWidget);
          expect(find.text('남은 3.0 km'), findsOneWidget);
          expect(find.text('목표 97'), findsOneWidget);
          expect(find.text('역삼역 좌회전'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('lane-guidance-strip')),
            findsOneWidget,
          );
          if (Platform.environment['EDGE_RAIL_SHOTS'] == '1') {
            await saveBoundary(
              t,
              key,
              'edge-${size.width.toInt()}x${size.height.toInt()}-s$scale-${night ? 'night' : 'day'}',
            );
          }
          g.scene = RoadScene.fromJson(payload(false));
          // This is a newly delivered fixture frame, not an expired snapshot.
          g.lastTelemetryAt = DateTime.now();
          await pump();
          expect(rect('blinker-left'), left);
          expect(rect('blinker-right'), right);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
