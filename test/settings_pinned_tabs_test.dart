import 'package:flutter/material.dart';
import 'dart:ui' show Tristate;
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';

const _tabs = [
  (SettingsTab.app, '앱'),
  (SettingsTab.kovapilot, 'kovapilot'),
  (SettingsTab.install, '설치 안내'),
];
Finder get _header => find.byKey(const ValueKey('settings-tabs'));
Finder _button(String label) => find.descendant(
  of: _header,
  matching: find.widgetWithText(TextButton, label),
);
Finder _body(SettingsTab tab) =>
    find.byKey(PageStorageKey('settings-scroll-${tab.name}'));
ScrollPosition _position(WidgetTester tester, SettingsTab tab) =>
    tester.widget<ListView>(_body(tab)).controller!.position;

Future<void> _pump(
  WidgetTester tester,
  GatewayController gateway,
  SettingsController settings, {
  required Size size,
  required double scale,
  required Brightness brightness,
  SettingsTab? initialTab = SettingsTab.app,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  await tester.pumpWidget(
    MaterialApp(
      theme: KovaLinkApp.theme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: KovaPage(
        title: '설정',
        child: SettingsScreen(
          controller: gateway,
          settings: settings,
          initialTab: initialTab,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'restored large install tab is visible; manual pan survives rebuild',
    (tester) async {
      final gateway = GatewayController();
      final settings = SettingsController(
        store: MemorySettingsStore(),
        initial: const AppSettings(lastSettingsTab: SettingsTab.install),
      );
      addTearDown(gateway.dispose);
      addTearDown(settings.dispose);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await _pump(
        tester,
        gateway,
        settings,
        size: const Size(320, 640),
        scale: 3,
        brightness: Brightness.dark,
        initialTab: null,
      );
      expect(_body(SettingsTab.install), findsOneWidget);
      final headerRect = tester.getRect(_header);
      // Flutter's Ahem test font makes the equal-width button wider than
      // this viewport at 3x. Verify its complete label when it fits, and its
      // visible center/hit target regardless of this artificial width.
      final installRect = tester.getRect(
        find.descendant(of: _button('설치 안내'), matching: find.text('설치 안내')),
      );
      expect(installRect.left, greaterThanOrEqualTo(headerRect.left - .01));
      expect(installRect.right, lessThanOrEqualTo(headerRect.right + .01));
      expect(_button('설치 안내').hitTestable(), findsOneWidget);
      final horizontal = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.right,
      );
      final position = tester.state<ScrollableState>(horizontal).position;
      expect(position.pixels, greaterThan(0));
      await tester.drag(_header, const Offset(180, 0));
      await tester.pumpAndSettle();
      final manuallyPanned = position.pixels;
      expect(manuallyPanned, lessThan(position.maxScrollExtent));
      await settings.update(
        (value) => value.copyWith(showScenery: !value.showScenery),
      );
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(manuallyPanned, .01));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final size in [
    const Size(320, 640),
    const Size(412, 915),
    const Size(640, 288),
  ]) {
    for (final scale in [1.0, 2.0, 3.0]) {
      for (final brightness in Brightness.values) {
        testWidgets('pinned tabs ${size.width}x${size.height} '
            'scale$scale ${brightness.name}', (tester) async {
          final gateway = GatewayController();
          final settings = SettingsController(store: MemorySettingsStore());
          addTearDown(gateway.dispose);
          addTearDown(settings.dispose);
          addTearDown(tester.view.reset);
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final semantics = tester.ensureSemantics();
          await _pump(
            tester,
            gateway,
            settings,
            size: size,
            scale: scale,
            brightness: brightness,
          );
          // The product intentionally retains its paper palette at night.
          expect(
            Theme.of(tester.element(find.byType(SettingsScreen))).brightness,
            Brightness.light,
          );
          final pinnedRect = tester.getRect(_header);
          expect(
            pinnedRect.height,
            lessThan(100),
            reason: 'single compact row, not stacked tabs',
          );
          final horizontal = find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                (widget.axisDirection == AxisDirection.right ||
                    widget.axisDirection == AxisDirection.left),
          );
          expect(horizontal, findsOneWidget);
          if (size.width == 320 && scale == 3) {
            expect(
              tester
                  .state<ScrollableState>(horizontal)
                  .position
                  .maxScrollExtent,
              greaterThan(0),
              reason: 'large labels remain accessible by horizontal scrolling',
            );
          }
          for (final (tab, label) in _tabs) {
            final button = _button(label);
            expect(button, findsOneWidget);
            await tester.ensureVisible(button);
            await tester.pumpAndSettle();
            expect(button.hitTestable(), findsOneWidget);
            final buttonSize = tester.getSize(button);
            expect(buttonSize.width, greaterThanOrEqualTo(48));
            expect(buttonSize.height, greaterThanOrEqualTo(48));
            await tester.tap(button);
            await tester.pumpAndSettle();
            expect(_body(tab), findsOneWidget);
            expect(settings.value.lastSettingsTab, tab);
            expect(
              tester
                  .getSemantics(
                    find
                        .ancestor(of: button, matching: find.byType(Semantics))
                        .first,
                  )
                  .getSemanticsData()
                  .flagsCollection
                  .isSelected,
              Tristate.isTrue,
            );
            final bodyRect = tester.getRect(_body(tab));
            expect(bodyRect.top, greaterThanOrEqualTo(pinnedRect.bottom));
            expect(
              bodyRect.height,
              greaterThan(80),
              reason: 'short landscape still gives the body a viewport',
            );
            final before = _position(tester, tab).pixels;
            await tester.drag(_body(tab), const Offset(0, -320));
            await tester.pumpAndSettle();
            if (_position(tester, tab).maxScrollExtent > 0) {
              expect(_position(tester, tab).pixels, greaterThan(before));
            }
            expect(
              tester.getRect(_header),
              pinnedRect,
              reason: 'body scrolling must not move the tab strip',
            );
            expect(button.hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
          semantics.dispose();
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  }

  testWidgets('real pinned tab taps preserve each body scroll position', (
    tester,
  ) async {
    final gateway = GatewayController();
    final settings = SettingsController(store: MemorySettingsStore());
    addTearDown(gateway.dispose);
    addTearDown(settings.dispose);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await _pump(
      tester,
      gateway,
      settings,
      size: const Size(320, 640),
      scale: 1,
      brightness: Brightness.light,
    );
    await tester.drag(_body(SettingsTab.app), const Offset(0, -500));
    await tester.pumpAndSettle();
    final appPosition = _position(tester, SettingsTab.app).pixels;
    expect(appPosition, greaterThan(0));
    await tester.ensureVisible(_button('설치 안내'));
    await tester.pumpAndSettle();
    await tester.tap(_button('설치 안내'));
    await tester.pumpAndSettle();
    await tester.drag(_body(SettingsTab.install), const Offset(0, -300));
    await tester.pumpAndSettle();
    final installPosition = _position(tester, SettingsTab.install).pixels;
    expect(installPosition, greaterThan(0));
    await tester.ensureVisible(_button('앱'));
    await tester.pumpAndSettle();
    await tester.tap(_button('앱'));
    await tester.pumpAndSettle();
    expect(_position(tester, SettingsTab.app).pixels, closeTo(appPosition, 1));
    await tester.ensureVisible(_button('설치 안내'));
    await tester.pumpAndSettle();
    await tester.tap(_button('설치 안내'));
    await tester.pumpAndSettle();
    expect(
      _position(tester, SettingsTab.install).pixels,
      closeTo(installPosition, 1),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
