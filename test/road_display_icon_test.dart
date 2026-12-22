import 'dart:io';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/road_display_controller.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import '../tool/screenshots/shot_support.dart';
import 'fresh_showroom_transition_test.dart' show fixture;

const toggleKey = ValueKey('road-showroom-toggle');

void expectDestination(WidgetTester t, {required bool showroom}) {
  final toggle = find.byKey(toggleKey);
  final destination = showroom ? '로드뷰' : '차량 3D 보기';
  expect(
    find.descendant(of: toggle, matching: find.byType(Text)),
    findsNothing,
  );
  expect(
    find.descendant(
      of: toggle,
      matching: find.byIcon(
        showroom ? Icons.add_road_rounded : Icons.directions_car_rounded,
      ),
    ),
    findsOneWidget,
  );
  final tooltip = t.widget<Tooltip>(
    find.byTooltip('$destination로 전환 · 화면만 변경'),
  );
  expect(tooltip.excludeFromSemantics, isTrue);
  expect(tooltip.triggerMode, TooltipTriggerMode.longPress);
  final size = t.getSize(toggle);
  expect(size.width, greaterThanOrEqualTo(48));
  expect(size.height, greaterThanOrEqualTo(48));
  final data = t.getSemantics(toggle).getSemanticsData();
  expect(data.label, '$destination로 전환');
  expect(data.tooltip, isEmpty);
  expect(data.flagsCollection.isButton, isTrue);
  expect(data.hasAction(SemanticsAction.tap), isTrue);
  expect(t.takeException(), isNull);
}

void main() {
  testWidgets(
    'destination icons have one accessible button name and long press tooltip',
    (t) async {
      final semantics = t.ensureSemantics();
      final gateway = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = fixture();
      final display = RoadDisplayController(gateway);
      addTearDown(display.dispose);
      addTearDown(gateway.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AnimatedBuilder(
                animation: display,
                builder: (_, _) => RoadDisplayButton(controller: display),
              ),
            ),
          ),
        ),
      );
      for (final showroom in [false, true, false]) {
        expectDestination(t, showroom: showroom);
        final destination = showroom ? '로드뷰' : '차량 3D 보기';
        expect(find.bySemanticsLabel('$destination로 전환'), findsOneWidget);
        await t.longPress(find.byKey(toggleKey));
        await t.pump(const Duration(milliseconds: 200));
        expect(find.text('$destination로 전환 · 화면만 변경'), findsOneWidget);
        expect(
          display.showroom,
          showroom,
          reason: 'Long press does not toggle',
        );
        Tooltip.dismissAllToolTips();
        await t.pumpAndSettle();
        await t.tap(find.byKey(toggleKey));
        await t.pumpAndSettle();
        expect(display.showroom, !showroom);
      }
      await t.pumpWidget(const SizedBox());
      semantics.dispose();
    },
  );

  for (final actualHome in [true, false]) {
    for (final size in [const Size(320, 640), const Size(640, 288)]) {
      for (final night in [false, true]) {
        testWidgets(
          'icon control ${actualHome ? 'actual-home' : 'standalone'} $size night=$night',
          (t) async {
            await loadReviewFonts();
            t.view.physicalSize = size;
            t.view.devicePixelRatio = 1;
            addTearDown(t.view.reset);
            final semantics = t.ensureSemantics();
            final gateway = GatewayController()
              ..mode = GatewayMode.demo
              ..scene = fixture();
            final theme = night ? SceneTheme.night : SceneTheme.clear;
            final settings = SettingsController(
              store: MemorySettingsStore(),
              initial: AppSettings(
                sceneTheme: theme,
                renderQuality: RenderQuality.saver,
              ),
            );
            addTearDown(settings.dispose);
            addTearDown(gateway.dispose);
            final boundary = GlobalKey();
            await t.pumpWidget(
              MaterialApp(
                debugShowCheckedModeBanner: false,
                home: RepaintBoundary(
                  key: boundary,
                  child: actualHome
                      ? KovaLinkHome(controller: gateway, settings: settings)
                      : Scaffold(
                          body: RoadViewScreen(
                            controller: gateway,
                            theme: theme,
                            renderQuality: RenderQuality.saver,
                          ),
                        ),
                ),
              ),
            );
            await t.pumpAndSettle();
            for (final showroom in [false, true, false]) {
              expectDestination(t, showroom: showroom);
              final rect = t.getRect(find.byKey(toggleKey));
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.top, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(size.width));
              expect(rect.bottom, lessThanOrEqualTo(size.height));
              if (Platform.environment['ROAD_ICON_SHOTS'] == '1') {
                await saveBoundary(
                  t,
                  boundary,
                  'icon-${actualHome ? 'home' : 'standalone'}-${size.width.toInt()}x${size.height.toInt()}-${night ? 'night' : 'day'}-${showroom ? 'showroom' : 'road'}',
                );
              }
              await t.tap(find.byKey(toggleKey));
              await t.pumpAndSettle();
            }
            await t.pumpWidget(const SizedBox());
            semantics.dispose();
          },
        );
      }
    }
  }
}
