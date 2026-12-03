import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/features/settings/kova_info_screen.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'support/fake_kova_gateway.dart';
import '../tool/screenshots/shot_support.dart';

class HeldRead extends FakeKovaGateway {
  Completer<void>? readHold;
  @override
  Future<KovaHttpResponse> get(Uri uri, Duration timeout) async {
    if (uri.path == '/v1/kova-params') await readHold?.future;
    return super.get(uri, timeout);
  }
}

KovaParamsController controller(HeldRead fake) => KovaParamsController(
  clientFactory: (endpoint, onError) =>
      KovaParamsClient.tryCreate(endpoint, transport: fake, onError: onError),
  pollInterval: null,
);

void main() {
  testWidgets(
    'refresh guards disconnected, connecting, pending and repeated taps; retries stale',
    (tester) async {
      final fake = HeldRead();
      final kova = controller(fake);
      addTearDown(kova.dispose);
      var connects = 0;
      var infos = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                KovaParamsPanel(
                  controller: kova,
                  address: null,
                  onOpenConnect: () => connects++,
                  onOpenInfo: () => infos++,
                ),
              ],
            ),
          ),
        ),
      );
      final refresh = find.byKey(const ValueKey('kova-refresh'));
      expect(tester.widget<IconButton>(refresh).onPressed, isNull);
      expect(fake.gets, 0);
      fake.readHold = Completer<void>();
      final connect = kova.connect('http://127.0.0.1:18082');
      await tester.pump();
      expect(kova.status, KovaLinkStatus.connecting);
      expect(tester.widget<IconButton>(refresh).onPressed, isNull);
      fake.readHold!.complete();
      await connect;
      fake.readHold = null;
      await tester.pump();
      expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
      fake.readHold = Completer<void>();
      final before = fake.gets;
      await tester.tap(refresh);
      await tester.pump();
      expect(tester.widget<IconButton>(refresh).onPressed, isNull);
      await tester.tap(refresh);
      fake.readHold!.complete();
      fake.readHold = null;
      await tester.pumpAndSettle();
      expect(fake.gets, before + 1);
      kova.pending['e2e.level'] = 1;
      kova.notifyListeners();
      await tester.pump();
      expect(tester.widget<IconButton>(refresh).onPressed, isNull);
      kova.pending.clear();
      fake.down = true;
      await kova.refresh();
      await tester.pump();
      expect(kova.status, KovaLinkStatus.stale);
      expect(find.byKey(const ValueKey('kova-error')), findsOneWidget);
      expect(find.text('다시 연결될 때까지 바꿀 수 없어요.'), findsOneWidget);
      expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
      fake.down = false;
      fake.offroad = false;
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(kova.status, KovaLinkStatus.connected);
      expect(find.byKey(const ValueKey('kova-error')), findsNothing);
      expect(find.byKey(const ValueKey('kova-onroad-banner')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kova-open-connect')));
      await tester.tap(find.byKey(const ValueKey('kova-open-info')));
      expect(connects, 1);
      expect(infos, 1);
      expect(fake.posts, isEmpty);
      expect(find.byKey(const ValueKey('kova-connection-card')), findsNothing);
    },
  );

  for (final (size, scale) in [
    (const Size(320, 640), 1.0),
    (const Size(412, 915), 1.0),
    (const Size(640, 360), 1.0),
    (const Size(320, 640), 2.0),
  ]) {
    testWidgets('header targets and no overflow ${size.width} scale $scale', (
      tester,
    ) async {
      await tester.runAsync(loadReviewFonts);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fake = HeldRead();
      final kova = controller(fake);
      final gateway = GatewayController();
      addTearDown(kova.dispose);
      addTearDown(gateway.dispose);
      await kova.connect('http://127.0.0.1:18082');
      await tester.pumpWidget(
        MaterialApp(
          theme: KovaLinkApp.theme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: SettingsScreen(
              controller: gateway,
              kovaParams: kova,
              initialTab: SettingsTab.kovapilot,
              onOpenConnect: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final keys = ['kova-refresh', 'kova-open-connect', 'kova-open-info'];
      final boxes = keys
          .map((key) => tester.getRect(find.byKey(ValueKey(key))))
          .toList();
      for (final box in boxes) {
        expect(box.width, greaterThanOrEqualTo(48));
        expect(box.height, greaterThanOrEqualTo(48));
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(size.width));
      }
      expect(boxes[0].right, lessThanOrEqualTo(boxes[1].left));
      expect(boxes[1].right, lessThanOrEqualTo(boxes[2].left));
      expect(find.byTooltip('장치 연결'), findsOneWidget);
      expect(find.byTooltip('Git·차량 정보'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const ValueKey('kova-open-info')));
      await tester.tap(find.byKey(const ValueKey('kova-open-info')));
      await tester.pumpAndSettle();
      expect(find.byType(KovaInfoScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey('model-selection-entry')),
        findsOneWidget,
      );
      expect(fake.posts, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'information hub uses saved vehicle snapshot without reads or writes',
    (tester) async {
      final fake = HeldRead();
      final kova = controller(fake);
      final gateway = GatewayController();
      final saved = ValueNotifier<VehicleSupportSnapshot?>(
        VehicleSupportSnapshot(
          featureIds: const [],
          checkedAt: DateTime(2026, 12, 3),
          identity: 'saved-pin',
          vehicleInfo: VehicleInfoSnapshot.fromJson({
            'schemaVersion': 1,
            'selectedVehicleName': 'IONIQ 9',
            'vehicleSource': 'auto_fingerprint',
            'supportedFeatures': <Object?>[],
            'models': {
              'running': 'none',
              'modelV2Fresh': false,
              'local': {'state': 'not_loaded'},
              'big': {'state': 'not_built'},
            },
          }),
        ),
      );
      addTearDown(kova.dispose);
      addTearDown(gateway.dispose);
      addTearDown(saved.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KovaInfoScreen(
              gateway: gateway,
              kova: kova,
              vehicleSupport: saved,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('마지막 확인:'), findsOneWidget);
      expect(find.text('IONIQ 9'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('vehicle-support-chip')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('vehicle-features-card')), findsNothing);
      expect(find.text('이 차량의 운행 기능'), findsNothing);
      expect(find.byKey(const ValueKey('vehicle-info-details')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('vehicle-support-chip')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('vehicle-support-details')),
        findsOneWidget,
      );
      expect(find.text('인식된 차량'), findsOneWidget);
      expect(find.text('로컬 모델'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('빅모델'),
        150,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('vehicle-support-details')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('빅모델'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('vehicle-info-details')),
        findsOneWidget,
      );
      expect(fake.gets, 0);
      expect(fake.posts, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
