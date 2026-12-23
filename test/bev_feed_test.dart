import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/features/road_view/road_display_controller.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/services/bev_feed.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/settings/app_settings.dart';

const _calls = MethodChannel('kovalink/bev');
const _status = EventChannel('kovalink/bev/status');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  MockStreamHandlerEventSink? sink;
  final recognize = <Object?>[];
  final guides = <Object?>[];
  var listening = false;

  void module({bool vision = false}) {
    messenger.setMockMethodCallHandler(_calls, (call) async {
      if (call.method == 'isAvailable') return true;
      if (call.method == 'canRecognize') return vision;
      if (call.method == 'setRecognize') recognize.add(call.arguments);
      if (call.method == 'setGuide') guides.add(call.arguments);
      return null;
    });
    messenger.setMockStreamHandler(
      _status,
      MockStreamHandler.inline(
        onListen: (_, events) {
          listening = true;
          sink = events;
        },
        onCancel: (_) => listening = false,
      ),
    );
  }

  setUp(() {
    sink = null;
    listening = false;
    recognize.clear();
    guides.clear();
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_calls, null);
    messenger.setMockStreamHandler(_status, null);
  });

  test('says whether the build recognises camera video', () async {
    for (final vision in [false, true]) {
      module(vision: vision);
      final feed = BevFeed();
      await feed.load();
      expect(feed.available, isTrue);
      expect(feed.canRecognize, vision);
      feed.dispose();
    }
  });

  test('hands the guidance over once per change', () async {
    module();
    final feed = BevFeed();
    Map<String, Object>? at(double meters) => bevGuide(
      RoadScene.fromJson({
        'monotonicTimeNanos': 1,
        'speedMps': 10,
        'tbt': {
          'maneuver': 'turnLeft',
          'distanceMeters': meters,
          'roadName': '세종대로',
          'nextManeuver': 'uTurn',
          'nextDistanceMeters': 320.4,
          'remainingSeconds': 600,
        },
        'laneGuidance': [
          {
            'directions': ['left', 'uTurn'],
            'recommended': true,
          },
          {
            'directions': ['straight', 'right'],
          },
        ],
      }),
    );
    feed.setGuide(at(150)); // nobody to draw it yet
    await feed.load();
    feed
      ..setGuide(at(150.2))
      ..setGuide(at(149.8))
      ..setGuide(at(140))
      ..setGuide(null)
      ..setGuide(null);
    await pumpEventQueue();
    expect(guides, [
      {
        'type': 12,
        'dist': 150,
        'text': '세종대로',
        'nextType': 14,
        'nextDist': 320,
        'goTime': 600,
        'lanes': [3, 40],
        'lanesRec': [1, 0],
      },
      containsPair('dist', 140),
      null,
    ]);
    expect((guides.first! as Map)['lanes'], isA<Int32List>());
    expect(bevGuide(RoadScene.idle), isNull);
    feed.dispose();
  });

  testWidgets('settings offer camera recognition only where it exists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = GatewayController();
    final settings = SettingsController(store: MemorySettingsStore());
    for (final vision in [false, true]) {
      module(vision: vision);
      final feed = BevFeed();
      await feed.load();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              key: ValueKey(vision),
              controller: gateway,
              settings: settings,
              bev: feed,
              onOpenCanSetup: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('settings-open-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('setting-birds-eye')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('setting-birds-eye-vision')),
        vision ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      feed.dispose();
    }
    gateway.dispose();
    settings.dispose();
  });

  test('a build without the module keeps its own road view', () async {
    final feed = BevFeed()..configure(enabled: true, recognize: true);
    await feed.load();
    expect(feed.available, isFalse);
    expect(feed.showing, isFalse);
    feed.dispose();
  });

  testWidgets('shows while frames arrive and holds through a short gap', (
    tester,
  ) async {
    module();
    final feed = BevFeed()..configure(enabled: true, recognize: false);
    await feed.load();
    await tester.pump();
    expect(feed.available, isTrue);
    expect(recognize.last, false);
    expect(feed.showing, isFalse);

    sink!.success({'live': true, 'peer': '192.168.1.7', 'canSet': false});
    await tester.pump();
    expect(feed.showing, isTrue);
    expect(feed.value.peer, '192.168.1.7');

    sink!.success({'live': false, 'peer': '192.168.1.7'});
    await tester.pump(const Duration(seconds: 3));
    expect(feed.showing, isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(feed.showing, isFalse);

    feed.configure(enabled: false, recognize: true);
    await tester.pump();
    expect(listening, isFalse);
    feed.dispose();
  });

  testWidgets('replaces the drive scene only while it is live', (tester) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    module();
    final feed = BevFeed()..configure(enabled: true, recognize: true);
    final gateway = GatewayController();
    final model = ValueNotifier(VehicleModelLoadResult.bundledDefault);
    await tester.pumpWidget(
      MaterialApp(
        home: KovaLinkHome(
          controller: gateway,
          vehicleModel: model,
          bev: feed,
          bevViewBuilder: (_) => const ColoredBox(color: Colors.black),
        ),
      ),
    );
    await feed.load();
    await tester.pump();
    final view = find.byKey(const ValueKey('bev-drive-view'));
    final prompt = find.byKey(const ValueKey('can-setup-prompt'));
    expect(view, findsNothing);

    sink!.success({'live': true, 'peer': '192.168.1.7', 'canSet': false});
    await tester.pump();
    await tester.pump();
    expect(view, findsOneWidget);
    expect(prompt, findsNothing); // not while driving
    sink!.success({
      'live': true,
      'park': true,
      'peer': '192.168.1.7',
      'canSet': false,
    });
    await tester.pump();
    await tester.pump();
    expect(prompt, findsOneWidget);
    await tester.tap(find.byTooltip('닫기'));
    await tester.pump();
    expect(prompt, findsNothing);

    sink!.success({'live': true, 'peer': '192.168.1.7', 'canSet': true});
    await tester.pump();
    expect(view, findsOneWidget);

    feed.configure(enabled: false, recognize: true);
    await tester.pump();
    expect(view, findsNothing);

    await tester.pumpWidget(const SizedBox());
    feed.dispose();
    gateway.dispose();
    model.dispose();
  });

  testWidgets('the driver can still pick the showroom', (tester) async {
    final gateway = GatewayController();
    final display = RoadDisplayController(gateway);
    expect(display.showroom, isTrue);
    display.setOwnFeed(true);
    expect(display.showroom, isFalse);
    display.selectShowroom(true);
    expect(display.showroom, isTrue);
    display.selectShowroom(null);
    expect(display.showroom, isFalse);
    display.setOwnFeed(false);
    expect(display.showroom, isTrue);
    display.dispose();
    gateway.dispose();
  });
}
