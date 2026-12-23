import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/road_display_controller.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../tool/screenshots/shot_support.dart';
import 'lane_guidance_strip_test.dart' as nav;

const times = [0, 16, 100, 300, 600, 1199, 1200];
const freshKey = ValueKey('fresh-road-development-surface');

RoadScene fixture({String gear = 'drive', bool fresh = true}) =>
    RoadScene.fromJson({
      ...nav.frames['picture'] as Map<String, dynamic>,
      'gear': gear,
      'telemetryFresh': fresh,
      'monotonicTimeNanos': 1000000000,
      'plannedPath': [
        for (var x = 0; x <= 140; x += 4) {'x': x, 'y': 0},
      ],
      'laneLines': [
        for (final y in [-5.4, -1.8, 1.8, 5.4])
          {
            'points': [
              for (var x = 0; x <= 140; x += 4) {'x': x, 'y': y},
            ],
            'probability': 1,
            'color': 'white',
            'style': 'dashed',
          },
      ],
      'roadEdges': [
        for (final y in [-7.2, 7.2])
          [
            for (var x = 0; x <= 140; x += 4) {'x': x, 'y': y},
          ],
      ],
    });

Iterable<T> painters<T>(WidgetTester t) => t
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .expand((w) => [w.painter, w.foregroundPainter])
    .whereType<T>();

void invariant(WidgetTester t) {
  for (final painter in painters<RoadWorldPainter>(t)) {
    expect(
      painter.director!.showroom,
      1,
      reason: 'Fresh transitions may only use a pure legacy showroom endpoint',
    );
    expect(painter.lightweight, isFalse);
  }
  for (final hud in t.widgetList<DriveHud>(find.byType(DriveHud))) {
    expect(hud.freshStyle, isTrue, reason: 'No old HUD on a target change');
  }
  expect(painters<FreshRoadPainter>(t).length, lessThanOrEqualTo(1));
  expect(painters<FreshWarningPainter>(t).length, lessThanOrEqualTo(1));
  // Never composite two egos or retain an invisible GPU/CPU studio subtree.
  final road = find.byKey(const ValueKey('fresh-road-transition'));
  final studio = find.byKey(const ValueKey('fresh-showroom-transition'));
  expect(road.evaluate().isNotEmpty && studio.evaluate().isNotEmpty, isFalse);
  for (final f in [road, studio]) {
    if (f.evaluate().isNotEmpty) {
      expect(t.widget<Opacity>(f).opacity, greaterThan(0));
    }
  }
  expect(t.takeException(), isNull);
}

Future<void> timeline(
  WidgetTester t, {
  Future<void> Function(int)? capture,
}) async {
  var previous = 0;
  for (final ms in times) {
    await t.pump(Duration(milliseconds: ms - previous));
    invariant(t);
    if (capture != null) await capture(ms);
    previous = ms;
  }
}

class FailingHost extends GpuViewHost {
  GpuViewCallbacks? callbacks;
  @override
  String get label => 'transition-failure-test';
  @override
  Widget build(BuildContext context, GpuViewCallbacks callbacks) {
    this.callbacks = callbacks;
    return const SizedBox();
  }
}

void main() {
  for (final gpu in [false, true]) {
    for (final automatic in [false, true]) {
      testWidgets('timeline default fresh gpu=$gpu automatic=$automatic', (
        t,
      ) async {
        final g = GatewayController()
          ..mode = GatewayMode.demo
          ..scene = fixture();
        final display = RoadDisplayController(g);
        final requests = <GpuSurfaceRequest>[];
        addTearDown(display.dispose);
        addTearDown(g.dispose);
        await t.pumpWidget(
          MaterialApp(
            home: RoadViewScreen(
              enableLegacyRoadForTesting: true,
              controller: g,
              displayController: display,
              renderQuality: gpu ? RenderQuality.auto : RenderQuality.saver,
              gpuSurfaceBuilder: gpu
                  ? (_, request) {
                      requests.add(request);
                      expect(request.director.showroom, 1);
                      return const SizedBox(key: ValueKey('injected-studio'));
                    }
                  : null,
            ),
          ),
        );
        void select(bool park) {
          if (automatic) {
            g.scene = fixture(gear: park ? 'park' : 'drive');
            g.notifyListeners();
          } else {
            display.selectShowroom(park);
          }
        }

        expect(find.byKey(freshKey), findsOneWidget);
        for (final park in [true, false]) {
          select(park);
          await timeline(t);
          expect(find.byKey(freshKey), park ? findsNothing : findsOneWidget);
          if (!park) expect(find.byType(GpuRoadSurface), findsNothing);
        }
        // Reverse on both sides of the midpoint and near the very first tick.
        for (final at in [16, 300, 900]) {
          select(true);
          await t.pump();
          await t.pump(Duration(milliseconds: at));
          invariant(t);
          select(false);
          await t.pump();
          await t.pump(const Duration(milliseconds: 100));
          invariant(t);
          select(true);
          await timeline(t);
          select(false);
          await timeline(t);
          expect(find.byKey(freshKey), findsOneWidget);
        }
        if (gpu) expect(requests, isNotEmpty);
        await t.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets(
    'GPU failure and reverse preserve pure CPU showroom, dispose hidden surface',
    (t) async {
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = fixture();
      final display = RoadDisplayController(g);
      final host = FailingHost();
      addTearDown(display.dispose);
      addTearDown(g.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            enableLegacyRoadForTesting: true,
            controller: g,
            displayController: display,
            gpuViewHost: host,
            gpuRetry: (_, _) => false,
          ),
        ),
      );
      display.selectShowroom(true);
      await t.pump();
      await t.pump(const Duration(milliseconds: 900));
      invariant(t);
      expect(find.byType(GpuRoadSurface), findsOneWidget);
      host.callbacks!.onError('test startup', StateError('injected failure'));
      await t.pump();
      invariant(t);
      expect(find.byType(GpuRoadSurface), findsNothing);
      expect(painters<RoadWorldPainter>(t), hasLength(1));
      display.selectShowroom(false);
      await timeline(t);
      expect(painters<RoadWorldPainter>(t), isEmpty);
      expect(find.byKey(freshKey), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'verified studio survives reversal then unmounts before fresh road',
    (t) async {
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = fixture(gear: 'park');
      final display = RoadDisplayController(g);
      final host = FailingHost();
      addTearDown(display.dispose);
      addTearDown(g.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            enableLegacyRoadForTesting: true,
            controller: g,
            displayController: display,
            gpuViewHost: host,
          ),
        ),
      );
      final element = find.byType(GpuRoadSurface).evaluate().single;
      t.widget<GpuRoadSurface>(find.byType(GpuRoadSurface)).onVerified!();
      await t.pump();
      expect(find.byKey(const ValueKey('gpu-software-underlay')), findsNothing);
      display.selectShowroom(false);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      invariant(t);
      expect(find.byType(GpuRoadSurface).evaluate().single, same(element));
      expect(find.byKey(const ValueKey('gpu-software-underlay')), findsNothing);
      display.selectShowroom(true);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(GpuRoadSurface).evaluate().single, same(element));
      expect(find.byKey(const ValueKey('gpu-software-underlay')), findsNothing);
      display.selectShowroom(false);
      await timeline(t);
      expect(find.byType(GpuRoadSurface), findsNothing);
      expect(element.mounted, isFalse);
      expect(find.byKey(freshKey), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'live stale disconnect and fresh return never expose old road or HUD',
    (t) async {
      final g = GatewayController()
        ..mode = GatewayMode.live
        ..scene = fixture()
        ..lastTelemetryAt = DateTime.now();
      addTearDown(g.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            enableLegacyRoadForTesting: true,
            controller: g,
            renderQuality: RenderQuality.saver,
          ),
        ),
      );
      for (final mode in [GatewayMode.live, GatewayMode.disconnected]) {
        g.mode = mode;
        g.telemetryStale = true;
        g.scene = RoadScene.unavailable;
        g.notifyListeners();
        await t.pump();
        expect(painters<FreshRoadPainter>(t), isEmpty);
        expect(painters<FreshWarningPainter>(t), isEmpty);
        await timeline(t);
        expect(painters<FreshRoadPainter>(t), isEmpty);
        g.mode = GatewayMode.live;
        g.telemetryStale = false;
        g.scene = fixture();
        g.lastTelemetryAt = DateTime.now();
        g.notifyListeners();
        await timeline(t);
        expect(find.byKey(freshKey), findsOneWidget);
      }
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'reduced motion immediately selects only fresh or showroom endpoint',
    (t) async {
      final g = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = fixture();
      final display = RoadDisplayController(g);
      addTearDown(display.dispose);
      addTearDown(g.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: RoadViewScreen(
              enableLegacyRoadForTesting: true,
              controller: g,
              displayController: display,
              renderQuality: RenderQuality.saver,
            ),
          ),
        ),
      );
      for (final park in [true, false, true, false]) {
        display.selectShowroom(park);
        await t.pump();
        invariant(t);
        expect(find.byKey(freshKey), park ? findsNothing : findsOneWidget);
        expect(painters<RoadWorldPainter>(t).length, park ? 1 : 0);
      }
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final size in [const Size(412, 915), const Size(640, 336)]) {
    for (final night in [false, true]) {
      testWidgets('actual home persisted settings $size night=$night timeline', (
        t,
      ) async {
        await loadReviewFonts();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final g = GatewayController()
          ..mode = GatewayMode.demo
          ..scene = fixture();
        final store = MemorySettingsStore();
        final saved = SettingsController(store: store);
        await saved.update(
          (s) => s.copyWith(
            sceneTheme: night ? SceneTheme.night : SceneTheme.clear,
          ),
        );
        final settings = SettingsController(store: store);
        await settings.load();
        saved.dispose();
        addTearDown(settings.dispose);
        addTearDown(g.dispose);
        expect(
          settings.value.sceneTheme,
          night ? SceneTheme.night : SceneTheme.clear,
        );
        expect(settings.value.renderQuality, const AppSettings().renderQuality);
        final boundary = GlobalKey();
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            home: RepaintBoundary(
              key: boundary,
              child: KovaLinkHome(
                enableLegacyRoadForTesting: true,
                controller: g,
                settings: settings,
              ),
            ),
          ),
        );
        expect(find.byKey(freshKey), findsOneWidget);
        final toggle = find.byKey(const ValueKey('road-showroom-toggle'));
        for (final direction in ['to-showroom', 'to-road']) {
          await t.tap(toggle);
          await timeline(
            t,
            capture: Platform.environment['FRESH_TRANSITION_SHOTS'] == '1'
                ? (ms) => saveBoundary(
                    t,
                    boundary,
                    'transition-${size.width.toInt()}x${size.height.toInt()}-${night ? 'night' : 'day'}-$direction-$ms',
                  )
                : null,
          );
        }
        expect(find.byKey(freshKey), findsOneWidget);
        expect(painters<FreshRoadPainter>(t).single.scene, same(g.scene));
        expect(painters<FreshRoadPainter>(t).single.night, night);
        await t.tap(toggle);
        await t.pump();
        await t.pump(const Duration(milliseconds: 900));
        invariant(t);
        await t.tap(toggle);
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        invariant(t);
        await t.tap(toggle);
        await timeline(t);
        await t.tap(toggle);
        await timeline(t);
        expect(find.byKey(freshKey), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
