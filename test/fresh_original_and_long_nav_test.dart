import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/fresh_road_frame.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_presentation_catalog.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/fresh_six_demo.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../tool/screenshots/shot_support.dart';
import 'nav_cards_test.dart' as nav;
import 'lane_guidance_strip_test.dart' as lanes;

void main() {
  testWidgets('original approved exact scene frame and actual default', (
    t,
  ) async {
    await loadReviewFonts();
    t.view.physicalSize = const Size(960, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final scene = freshSixDemo();
    final g = GatewayController()
      ..mode = GatewayMode.demo
      ..scene = scene;
    addTearDown(g.dispose);
    final settings = SettingsController(
      store: MemorySettingsStore(const AppSettings().toJson()),
    );
    await settings.load();
    addTearDown(settings.dispose);
    final key = GlobalKey();
    for (final actual in [false, true]) {
      await t.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: RepaintBoundary(
            key: key,
            child: actual
                ? KovaLinkHome(
                    enableLegacyRoadForTesting: true,
                    controller: g,
                    settings: settings,
                  )
                : Scaffold(
                    body: FreshRoadFrame(
                      scene: scene,
                      night: false,
                      syntheticStyles: {
                        for (final e in FreshPresentationStyle.values.indexed)
                          e.$1: e.$2,
                      },
                    ),
                  ),
          ),
        ),
      );
      await t.pump();
      if (Platform.environment['FRESH_PARITY_SHOTS'] == '1') {
        await saveBoundary(
          t,
          key,
          actual ? 'original-input-default' : 'original-input-reference',
        );
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    }
  });
  for (final scale in [2.0, 3.0]) {
    testWidgets('small night populated Korean navigation scale=$scale', (
      t,
    ) async {
      await loadReviewFonts();
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = RoadScene.fromJson({
          ...lanes.frames['picture'] as Map<String, dynamic>,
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
          ...nav.frame(
            navigation: nav.v2,
            tbt: {
              ...nav.turn,
              'mainText': '서울특별시 강남구 테헤란로 역삼역 사거리에서 좌회전',
              'roadName': '테헤란로 역삼역 사거리',
              'nextRoadName': '서울특별시 강변북로 잠실대교 방향',
              'remainingDistanceMeters': 12300,
              'remainingSeconds': 840,
            },
          ),
          'engaged': true,
          'setSpeedMps': 25.0,
          'objects': [
            {
              'id': 1,
              'kind': 'vehicle',
              'distanceMeters': 14,
              'leftMeters': 0,
              'relativeSpeedMps': 0,
              'isLead': true,
            },
          ],
          'plannedPath': [
            for (var x = 0; x <= 100; x += 2) {'x': x, 'y': 0},
          ],
          'laneLines': [
            for (final y in [-2, 2])
              {
                'points': [
                  for (var x = 0; x <= 100; x += 2) {'x': x, 'y': y},
                ],
                'probability': 1,
              },
          ],
        });
      addTearDown(g.dispose);
      final settings = SettingsController(
        store: MemorySettingsStore(
          const AppSettings(sceneTheme: SceneTheme.night).toJson(),
        ),
      );
      await settings.load();
      addTearDown(settings.dispose);
      final key = GlobalKey();
      await t.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: RepaintBoundary(
            key: key,
            child: KovaLinkHome(
              enableLegacyRoadForTesting: true,
              controller: g,
              settings: settings,
            ),
          ),
        ),
      );
      await t.pump();
      if (Platform.environment['FRESH_PARITY_SHOTS'] == '1') {
        await saveBoundary(t, key, 'long-nav-320-night-s$scale');
      }
      expect(find.text('300 m'), findsOneWidget);
      expect(find.text('서울특별시 강남구 테헤란로 역삼역 사거리에서 좌회전'), findsOneWidget);
      expect(find.text('다음 1.2 km'), findsOneWidget);
      expect(find.text('목적지까지 12.3 km · 14분'), findsOneWidget);
      final signalRect = t.getRect(find.byType(SignalPill));
      final limitRect = t.getRect(
        find.byKey(const ValueKey("fresh-speed-limit")),
      );
      expect(
        signalRect.overlaps(limitRect),
        isFalse,
        reason: "signal=$signalRect limit=$limitRect",
      );
      final hud = t.widget<DriveHud>(find.byType(DriveHud));
      final card = t.getRect(
        find.byKey(const ValueKey('fresh-navigation-scroll')),
      );
      final lane = t.getRect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
      );
      expect(
        card.overlaps(hud.projectedEgo!),
        isFalse,
        reason: 'card=$card ego=${hud.projectedEgo}',
      );
      expect(lane.height, greaterThan(0));
      final scrolling = t.widget<SingleChildScrollView>(
        find.byKey(const ValueKey('fresh-navigation-scroll')),
      );
      expect(scrolling.child, isNotNull);
      if (scrolling.controller!.position.maxScrollExtent > 0) {
        expect(
          find.byKey(const ValueKey('fresh-navigation-scroll-hint')),
          findsOneWidget,
        );
        final hintBefore = t.getRect(
          find.byKey(const ValueKey('fresh-navigation-scroll-hint')),
        );
        expect(hintBefore.overlaps(card), isFalse);
        expect(hintBefore.top, greaterThanOrEqualTo(card.bottom));
        await t.drag(
          find.byKey(const ValueKey('fresh-navigation-scroll')),
          const Offset(0, -400),
        );
        await t.pumpAndSettle();
        expect(scrolling.controller!.offset, greaterThan(0));
        expect(find.text('300 m'), findsOneWidget);
        expect(
          t.getRect(find.byKey(const ValueKey('fresh-navigation-scroll-hint'))),
          hintBefore,
        );
        final visibleLane = t.getRect(
          find.byKey(const ValueKey('lane-guidance-strip')),
        );
        final pinned = t.getRect(
          find.byKey(const ValueKey('fresh-pinned-maneuver')),
        );
        expect(
          visibleLane,
          t
              .getRect(find.byKey(const ValueKey("vehicle-lane-guidance")))
              .deflate(0)
              .intersect(visibleLane),
        );
        expect(visibleLane.bottom, lessThanOrEqualTo(card.top));
        final statusRect = t.getRect(find.textContaining("TMAP 연결"));
        expect(
          card.contains(statusRect.center),
          isTrue,
          reason: "status=$statusRect viewport=$card",
        );
        expect(visibleLane.bottom, lessThan(hud.projectedEgo!.top));
        expect(pinned.bottom, lessThanOrEqualTo(visibleLane.top));
        if (Platform.environment['FRESH_PARITY_SHOTS'] == '1') {
          await saveBoundary(t, key, 'long-nav-320-night-s$scale-scrolled');
        }
      }

      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }
}
