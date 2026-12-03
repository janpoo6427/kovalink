import 'dart:convert';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'dart:io';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:flutter/material.dart';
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
    const Size(915, 412),
    const Size(320, 640),
    const Size(1200, 900),
    const Size(640, 336),
  ]) {
    for (final adjacentDistance in [10, 1]) {
      for (final scale in [1.0, 1.5, 2.0]) {
        testWidgets(
          'navigation ${size.width} ${size.height} scale $scale adjacent $adjacentDistance',
          (t) async {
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
                "laneLines": [
                  for (final y in [5.4, 1.8, -1.8, -5.4])
                    {
                      "points": [
                        for (var x = 0; x <= 160; x += 8)
                          {"x": x, "y": y, "z": 0},
                      ],
                    },
                ],
                'plannedPath': [
                  for (var x = 0; x <= 120; x += 4) {'x': x, 'y': 0, 'z': 0},
                ],
                'objects': [
                  {
                    "id": 1,
                    "kind": "vehicle",
                    "distanceMeters": 14,
                    "leftMeters": 0,
                    "relativeSpeedMps": -1,
                    "isLead": true,
                  },
                  {
                    "id": 2,
                    "kind": "vehicle",
                    "distanceMeters": adjacentDistance,
                    "leftMeters": -3.6,
                    "relativeSpeedMps": 1,
                  },
                ],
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
              initial: const AppSettings(renderQuality: RenderQuality.auto),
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
                            'ROAD REDESIGN · TEST DATA · NOT DEVICE',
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
            final nav = find.byType(NavCards);
            final mode = find.byKey(const ValueKey("road-view-mode-button"));
            if (nav.evaluate().isNotEmpty && mode.evaluate().isNotEmpty) {
              expect(
                t.getRect(nav).overlaps(t.getRect(mode)),
                isFalse,
                reason: "view switch must not cover route or lane arrows",
              );
            }
            final hud = t.widget<DriveHud>(find.byType(DriveHud));
            final hudOrigin = t.getTopLeft(find.byType(DriveHud));
            final ego = hud.projectedEgo!.shift(hudOrigin);
            final cockpit = t.getRect(
              find.byKey(const ValueKey("drive-cockpit-plate")),
            );
            expect(
              ego.overlaps(cockpit),
              isFalse,
              reason: "ego clears instruments",
            );
            expect(
              ego.overlaps(t.getRect(nav)),
              isFalse,
              reason: "ego clears route",
            );
            final paint = t
                .widgetList<CustomPaint>(find.byType(CustomPaint))
                .firstWhere((w) => w.painter is RoadWorldPainter);
            final camera =
                (paint.painter! as RoadWorldPainter).director!.camera;
            // Same reported adjacent vehicle center as the synthetic scene.
            final adjacent =
                camera
                    .project(V3(adjacentDistance.toDouble(), -3.6, .8))!
                    .offset +
                hudOrigin;
            expect(
              t.getRect(nav).contains(adjacent),
              isFalse,
              reason: "adjacent vehicle center clears guidance rail",
            );
            if (size.width == 320 && scale == 2) {
              expect(
                ego.width,
                greaterThanOrEqualTo(28),
                reason: "large-text portrait retains recognizable ego width",
              );
            }
            for (final object in controller.scene.objects) {
              for (final x in [
                object.distanceMeters - object.length / 2,
                object.distanceMeters + object.length / 2,
              ]) {
                for (final y in [
                  object.leftMeters - object.width / 2,
                  object.leftMeters + object.width / 2,
                ]) {
                  for (final z in [0.0, object.height]) {
                    final point = camera.project(V3(x, y, z));
                    if (point == null) continue;
                    final screen = point.offset + hudOrigin;
                    expect(
                      t.getRect(nav).contains(screen),
                      isFalse,
                      reason: "reported vehicle corners clear route",
                    );
                    expect(
                      cockpit.contains(screen),
                      isFalse,
                      reason: "reported vehicle corners clear cockpit",
                    );
                  }
                }
              }
            }
            await saveBoundary(
              t,
              key,
              '${const String.fromEnvironment('LANE_PHASE', defaultValue: 'road-redesign')}-${size.width.toInt()}-${size.height.toInt()}-$scale-adj$adjacentDistance',
            );
            expect(t.takeException(), isNull);
            await t.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }
}
