import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:kovalink/src/features/settings/app_version_footer.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void metadata(String version, String build) =>
      PackageInfo.setMockInitialValues(
        appName: 'KovaLink',
        packageName: 'dev.kova.kovalink',
        version: version,
        buildNumber: build,
        buildSignature: '',
      );

  testWidgets('uses installed version and build, not a release constant', (
    tester,
  ) async {
    metadata('9.8.7', '654');
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AppVersionFooter())),
    );
    await tester.pumpAndSettle();
    expect(find.text('KovaLink 9.8.7 · 빌드 654'), findsOneWidget);
  });

  testWidgets('missing build is omitted; missing version is explicit', (
    tester,
  ) async {
    metadata('2.3.4', '');
    await tester.pumpWidget(const MaterialApp(home: AppVersionFooter()));
    await tester.pumpAndSettle();
    expect(find.text('KovaLink 2.3.4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    metadata('', '');
    await tester.pumpWidget(const MaterialApp(home: AppVersionFooter()));
    await tester.pumpAndSettle();
    expect(find.text('앱 버전을 확인할 수 없습니다'), findsOneWidget);
  });

  testWidgets('app tab ends with version and other tabs exclude it', (
    tester,
  ) async {
    metadata('9.8.7', '654');
    final gateway = GatewayController();
    final settings = SettingsController(store: MemorySettingsStore());
    addTearDown(gateway.dispose);
    addTearDown(settings.dispose);
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: SettingsScreen(controller: gateway, settings: settings),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView).first);
    final children =
        (list.childrenDelegate as SliverChildListDelegate).children;
    expect(children.last, isA<AppVersionFooter>());
    final scroll = tester
        .state<ScrollableState>(
          find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        )
        .position;
    // Lazy sliver extents change as the longer settings help is laid out.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('app-version-footer')),
      300,
      scrollable: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('KovaLink 9.8.7 · 빌드 654').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-tab-install')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-tab-install')));
    await tester.pumpAndSettle();
    expect(find.byType(AppVersionFooter), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
