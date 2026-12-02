import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import '../../test/support/fake_auto_connect.dart';
import 'shot_support.dart';
import 'package:kovalink/src/models/road_scene.dart';
import '../../test/nav_cards_test.dart' as nav;

class _Status extends AutoConnectController {
  _Status()
    : super(
        target: FakeTarget(),
        probe: FakeProbe(),
        listNetworks: () async => [],
      );
  String label = '자동 연결 꺼짐';
  @override
  String get statusLabel => label;
  void refresh() => notifyListeners();
}

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(412, 915),
    const Size(915, 412),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('full showroom shell $size $scale', (t) async {
        await loadReviewFonts();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final gateway = GatewayController()..mode = GatewayMode.disconnected;
        final auto = _Status();
        final settings = SettingsController(
          store: MemorySettingsStore(),
          initial: const AppSettings(renderQuality: RenderQuality.saver),
        );
        final key = GlobalKey();
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(useMaterial3: true),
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
                controller: gateway,
                autoConnect: auto,
                settings: settings,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await saveBoundary(
          t,
          key,
          'shell-${size.width.toInt()}-${size.height.toInt()}-$scale',
        );
        final summary = find.byKey(
          const PageStorageKey('showroom-summary-scroll'),
        );
        final scroll = t.widget<SingleChildScrollView>(summary).controller!;
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await t.pump();
        await saveBoundary(
          t,
          key,
          'shell-scrolled-${size.width.toInt()}-${size.height.toInt()}-$scale',
        );
        auto.label = '콤마 찾음 · 휴대폰 연결 아직 허용 안 됨';
        auto.refresh();
        await t.pumpAndSettle();
        await saveBoundary(
          t,
          key,
          'shell-long-${size.width.toInt()}-${size.height.toInt()}-$scale',
        );
        gateway.mode = GatewayMode.demo;
        gateway.scene = RoadScene.fromJson(
          nav.frame(navigation: nav.v2, tbt: nav.turn),
        );
        gateway.notifyListeners();
        await t.pumpAndSettle();
        await saveBoundary(
          t,
          key,
          'shell-nav-${size.width.toInt()}-${size.height.toInt()}-$scale',
        );
        await t.tap(find.byTooltip("카메라 화면으로 바꾸기"));
        await t.pumpAndSettle();
        await saveBoundary(
          t,
          key,
          "shell-camera-${size.width.toInt()}-${size.height.toInt()}-$scale",
        );
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        gateway.dispose();
        auto.dispose();
        settings.dispose();
      });
    }
  }
}
