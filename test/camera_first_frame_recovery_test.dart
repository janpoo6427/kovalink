// No native transport: exercise the actual first-frame deadline through the UI.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/web_rtc_road_stream.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'camera_vpn_offroad_test.dart' show CheckedLink;
import 'support/fake_wifi_gateway.dart';
import 'web_rtc_lifecycle_test.dart' show FakePeer, FakeRenderer;

void main() {
  testWidgets(
    'VPN signaling without media times out, restores controls, retries only on tap',
    (tester) async {
      final settings = SettingsController(
        store: MemorySettingsStore(),
        initial: AppSettings(
          registeredComma: RegisteredComma(
            pin: fixturePin(pinDeviceA),
            host: '192.168.0.2',
          ),
        ),
      );
      final link = CheckedLink(
        settings: settings,
        tokens: MemoryCommaTokenStore(),
      );
      await link.open(
        KovaDevice(
          host: '100.90.80.70',
          port: 8083,
          secure: true,
          pin: fixturePin(pinDeviceA),
          bindScope: 'tailnet',
          localNetwork: true,
        ),
      );
      final events = <String>[];
      final renderers = <FakeRenderer>[];
      var offers = 0;
      final stream = WebRtcRoadStream(
        firstFrameTimeout: const Duration(seconds: 1),
        rendererFactory: () {
          final renderer = FakeRenderer(events);
          renderers.add(renderer);
          return renderer;
        },
        peerFactory: (_) async => FakePeer(events),
        offerPoster: (uri, {required sdp, required camera, session}) async {
          offers++;
          return (sdp: 'answer', type: 'answer');
        },
      );
      final gateway = GatewayController(roadStream: stream);
      await tester.pumpWidget(
        MaterialApp(
          home: KovaLinkHome(
            controller: gateway,
            link: link,
            cameraEnabled: true,
            gpuSurfaceBuilder: (_, _) => const SizedBox(),
          ),
        ),
      );
      final toggle = find.byKey(const ValueKey('road-view-mode-button'));
      await tester.tap(toggle);
      await tester.pump();
      expect(offers, 1);
      final staleFrame = renderers.single.onFirstFrameRendered!;
      expect(
        tester.widget<RoadViewModeButton>(toggle).mode,
        RoadViewMode.scene,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(stream.status, RoadStreamStatus.error);
      expect(stream.errorMessage, contains('영상이 도착하지 않았어요'));
      expect(events, contains('peer.dispose'));
      expect(
        tester.widget<RoadViewModeButton>(toggle).mode,
        RoadViewMode.scene,
      );
      expect(find.textContaining('영상이 도착하지 않았어요'), findsOneWidget);
      staleFrame();
      await tester.pump();
      expect(stream.hasVideo, isFalse);
      final showroom = find.byKey(const ValueKey('road-showroom-toggle'));
      await tester.tap(showroom);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<RoadViewScreen>(find.byType(RoadViewScreen))
            .displayController!
            .showroom,
        isTrue,
      );
      expect(offers, 1);
      await tester.tap(toggle);
      await tester.pump();
      expect(offers, 2);
      expect(stream.status, RoadStreamStatus.connecting);
      expect(
        tester.widget<RoadViewModeButton>(toggle).mode,
        RoadViewMode.scene,
      );
      await tester.tap(toggle);
      await tester.pump();
      expect(stream.status, RoadStreamStatus.idle);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      gateway.dispose();
      await stream.settled;
      link.dispose();
      settings.dispose();
    },
  );
}
