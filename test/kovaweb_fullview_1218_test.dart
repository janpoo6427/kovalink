// kovaweb_fullview_1218 (janpoo 12/18 07:47 '뒤로가기 할 수 있는 appBar만 두고
// 화면에 가득차게 view'): 콤마 설정 웹 is one bar - back to the settings
// summary, a short title and the tab's tools - over a page that takes
// everything under it, edge to edge, and stops above the system's bottom
// inset. Updated 12/19: compact app navigation retained; no detail header, no
// header or address line above the page. kovaweb's own page (its tabs and
// content), the comma's own profile, the TLS rules and the waiting / problem
// screens with 접속 시도 are as before.
// 'layout' fails on 921024fe (the screen before this change); 'unchanged'
// passes on both. A stand-in page (support/kovaweb_page_fakes.dart): no
// WebView, no network.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/settings/kova_info_screen.dart';
import 'package:kovalink/src/features/settings/kovaweb_policy.dart';
import 'package:kovalink/src/features/settings/kovaweb_tab.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';

import 'support/kovaweb_page_fakes.dart';
import 'support/settings_nav.dart';

const _host = '192.168.0.5';
final _pin = GatewayPin.ofSpki(utf8.encode('fullview comma'));

Finder get _bar => find.byKey(const ValueKey('kova-settings-header'));
Finder get _page => find.byKey(const ValueKey('fake-web-$_host'));
Finder _inBar(String key) =>
    find.descendant(of: _bar, matching: find.byKey(ValueKey(key)));

class _Web {
  _Web({required this.fail}) {
    keeper = KovawebCookieKeeper(settings: settings, stores: stores);
  }

  final settings = SettingsController(
    store: MemorySettingsStore(),
    initial: AppSettings(
      registeredComma: RegisteredComma(pin: _pin, host: _host),
    ),
  );
  late final link = CommaLink(
    settings: settings,
    tokens: MemoryCommaTokenStore(),
  );
  final gateway = GatewayController();
  final stores = PageStores();
  late final KovawebCookieKeeper keeper;
  final surfaces = <PageSurface>[];

  /// The next page does not open.
  bool fail;
  int connects = 0;

  KovawebSurface make(KovawebSurfaceHost host) {
    final made = PageSurface(host, stores, failLoad: fail);
    surfaces.add(made);
    return made;
  }

  void dispose() {
    keeper.dispose();
    link.dispose();
    gateway.dispose();
    settings.dispose();
  }
}

/// The app's settings page (KovaLinkPages.settingsPage) on a phone with
/// [padding] for its system bars; 콤마 설정 웹 opened from the summary.
Future<_Web> _pump(
  WidgetTester tester, {
  Size size = const Size(412, 915),
  EdgeInsets padding = const EdgeInsets.only(top: 24, bottom: 48),
  double textScale = 1,
  bool fail = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final web = _Web(fail: fail);
  await tester.pumpWidget(
    MaterialApp(
      theme: KovaLinkApp.theme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          padding: padding,
          viewPadding: padding,
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: SafeArea(
          bottom: false,
          child: SettingsScreen(
            controller: web.gateway,
            settings: web.settings,
            link: web.link,
            initialTab: SettingsTab.app,
            kovawebCookies: web.keeper,
            kovawebSurfaceFactory: web.make,
            onOpenConnect: () => web.connects++,
            onOpenRoadView: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await openSettingsTab(tester, SettingsTab.kovapilot);
  return web;
}

Future<void> _unmount(WidgetTester tester, _Web web) async {
  await tester.pumpWidget(const SizedBox.shrink());
  web.dispose();
}

void main() {
  group('layout', () {
    for (final (name, size, padding, scale) in [
      (
        'phone 412 with a navigation bar',
        const Size(412, 915),
        const EdgeInsets.only(top: 24, bottom: 48),
        1.0,
      ),
      (
        'gesture phone 393',
        const Size(393, 852),
        const EdgeInsets.only(top: 47, bottom: 34),
        1.0,
      ),
      (
        'landscape 915 with a cutout',
        const Size(915, 412),
        const EdgeInsets.only(left: 48, bottom: 24),
        1.0,
      ),
      (
        'small 320 at text x2',
        const Size(320, 640),
        const EdgeInsets.only(top: 24, bottom: 16),
        2.0,
      ),
      (
        'small 320 at text x3',
        const Size(320, 640),
        const EdgeInsets.only(top: 24, bottom: 16),
        3.0,
      ),
    ]) {
      testWidgets('the page fills between compact bars: $name', (tester) async {
        final web = await _pump(
          tester,
          size: size,
          padding: padding,
          textScale: scale,
        );
        expect(web.surfaces, hasLength(1));
        web.surfaces.single.finish();
        await tester.pumpAndSettle();

        // One row on top: under the status bar, side to side in the safe
        // area.
        final bar = tester.getRect(_bar);
        expect(bar.top, closeTo(padding.top, .01));
        expect(bar.left, closeTo(padding.left, .01));
        expect(bar.right, closeTo(size.width - padding.right, .01));
        expect(bar.height, equals(48));
        // Its way back, the short title and the three tools, 48 px each.
        final back = _inBar('settings-back');
        expect(back.hitTestable(), findsOneWidget);
        expect(tester.getSize(back).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(back).height, greaterThanOrEqualTo(48));
        expect(
          tester.widget<Text>(_inBar('settings-detail-title')).data,
          '콤마 설정 웹',
        );
        Rect? before;
        for (final key in ['kova-refresh', 'kova-more']) {
          final tool = _inBar(key);
          expect(tool.hitTestable(), findsOneWidget, reason: key);
          final box = tester.getRect(tool);
          expect(box.width, greaterThanOrEqualTo(48), reason: key);
          expect(box.height, greaterThanOrEqualTo(48), reason: key);
          expect(
            box.right,
            lessThanOrEqualTo(size.width - padding.right + .01),
            reason: key,
          );
          if (before != null) {
            expect(box.left, greaterThanOrEqualTo(before.right - .01));
          }
          before = box;
        }

        // Nothing else above or below the page.
        expect(
          find.byKey(const ValueKey('settings-detail-header')),
          findsNothing,
        );
        expect(find.text('콤마의 설정을 바꿉니다.'), findsNothing);
        expect(find.byKey(const ValueKey('settings-nav')), findsOneWidget);
        expect(find.byKey(const ValueKey('kovaweb-about')), findsNothing);
        expect(find.text(KovawebText.title), findsNothing);
        expect(find.textContaining('$_host:'), findsNothing);

        // The page: edge to edge right under the bar, down to the system's
        // bottom inset (never under the navigation or gesture bar).
        final page = tester.getRect(_page);
        expect(page.left, closeTo(padding.left, .01));
        expect(page.right, closeTo(size.width - padding.right, .01));
        expect(page.top, closeTo(bar.bottom, .01));
        final nav = tester.getRect(find.byKey(const ValueKey('settings-nav')));
        expect(nav.height, closeTo(48 + padding.bottom, .01));
        expect(page.bottom, closeTo(nav.top, .01));
        for (final key in ['connect', 'road-view', 'settings']) {
          final button = find.byKey(ValueKey('settings-nav-$key'));
          expect(button.hitTestable(), findsOneWidget);
          expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        }
        expect(tester.takeException(), isNull);
        await _unmount(tester, web);
      });
    }

    testWidgets('while the page loads, its progress line is on the page\'s '
        'top edge, right under the bar', (tester) async {
      final web = await _pump(tester);
      expect(web.surfaces.single.loads, 1);
      final bar = tester.getRect(_bar);
      final page = tester.getRect(_page);
      final line = tester.getRect(
        find.byKey(const ValueKey('kovaweb-loading')),
      );
      expect(page.left, closeTo(0, .01));
      expect(page.right, closeTo(412, .01));
      expect(page.top, closeTo(bar.bottom, .01));
      expect(page.bottom, closeTo(915 - 48 - 48, .01));
      expect(line.top, closeTo(bar.bottom, .01));
      expect(line.left, closeTo(page.left, .01));
      expect(line.right, closeTo(page.right, .01));
      expect(find.byKey(const ValueKey('settings-nav')), findsOneWidget);
      // 다시 열기 waits for the page, as before.
      expect(
        tester.widget<IconButton>(_inBar('kova-refresh')).onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
      await _unmount(tester, web);
    });

    testWidgets('a page that does not open: the problem and 접속 시도 right '
        'under the bar, above the bottom inset, with where it is tried', (
      tester,
    ) async {
      final web = await _pump(tester, fail: true);
      await tester.pumpAndSettle();
      final bar = tester.getRect(_bar);
      final problem = find.byKey(const ValueKey('kovaweb-problem'));
      expect(
        find.text(KovawebText.problem(KovawebProblem.unreachable)),
        findsOneWidget,
      );
      final retry = find.byKey(const ValueKey('kovaweb-try'));
      expect(retry.hitTestable(), findsOneWidget);
      expect(tester.getRect(problem).top, greaterThanOrEqualTo(bar.bottom));
      expect(tester.getRect(retry).bottom, lessThanOrEqualTo(915 - 48));
      // With no page, the line about where it opens and its address stays.
      expect(find.byKey(const ValueKey('kovaweb-about')), findsOneWidget);
      expect(find.textContaining('$_host:8085'), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-nav')), findsOneWidget);
      // The list ends above the bottom inset itself (no bottom bar does).
      final list = tester.widget<ListView>(
        find.byKey(const PageStorageKey('settings-scroll-kovapilot')),
      );
      expect((list.padding! as EdgeInsets).bottom, equals(32));
      expect(tester.takeException(), isNull);
      await _unmount(tester, web);
    });
  });

  group('unchanged', () {
    testWidgets('접속 시도 opens a page that did not open; 다시 열기 opens a '
        'shown page again in a new view of the same profile', (tester) async {
      final web = await _pump(tester, fail: true);
      await tester.pumpAndSettle();
      expect(web.surfaces, hasLength(1));
      expect(find.byKey(const ValueKey('kovaweb-try')), findsOneWidget);
      web.fail = false;
      await tester.tap(find.byKey(const ValueKey('kovaweb-try')));
      await tester.pump();
      expect(web.surfaces, hasLength(2));
      expect(web.surfaces.last.loads, 1);
      web.surfaces.last.finish();
      await tester.pumpAndSettle();
      expect(_page, findsOneWidget);
      expect(find.byKey(const ValueKey('kovaweb-try')), findsNothing);
      expect(find.byKey(const ValueKey('kovaweb-loading')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('kova-refresh')));
      await tester.pump();
      expect(web.surfaces, hasLength(3));
      expect(web.surfaces.last.loads, 1);
      expect(
        web.settings.value.kovawebProfiles.active[_pin.hex],
        web.surfaces.last.host.profile,
      );
      expect(find.byKey(const ValueKey('kovaweb-loading')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _unmount(tester, web);
    });

    for (final way in ['back arrow', 'system back']) {
      testWidgets('back from the page is the settings summary: $way', (
        tester,
      ) async {
        final web = await _pump(tester);
        web.surfaces.single.finish();
        await tester.pumpAndSettle();
        expect(_page, findsOneWidget);
        if (way == 'back arrow') {
          await tester.tap(find.byKey(const ValueKey('settings-back')));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(
          find.byKey(const PageStorageKey('settings-scroll-app')),
          findsOneWidget,
        );
        expect(_page, findsNothing);
        expect(web.settings.value.lastSettingsTab, SettingsTab.app);
        // In again: a new view, in the comma's own profile.
        await openSettingsTab(tester, SettingsTab.kovapilot);
        expect(web.surfaces, hasLength(2));
        expect(web.surfaces.last.loads, 1);
        expect(
          web.settings.value.kovawebProfiles.active[_pin.hex],
          web.surfaces.last.host.profile,
        );
        expect(tester.takeException(), isNull);
        await _unmount(tester, web);
      });
    }

    testWidgets('장치 연결 and Git·차량 정보 still open from the screen', (
      tester,
    ) async {
      final web = await _pump(tester);
      web.surfaces.single.finish();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kova-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kova-open-connect')));
      await tester.pump();
      expect(web.connects, 1);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kova-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kova-open-info')));
      await tester.pumpAndSettle();
      expect(find.byType(KovaInfoScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _unmount(tester, web);
    });
  });
}
