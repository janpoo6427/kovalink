import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/connect/tailscale_vpn_card.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';

import 'support/fake_wifi_gateway.dart';

void main() {
  late SettingsController settings;
  late CommaLink link;
  late FakeWifiGateway g;
  String? clipboard;

  setUp(() {
    HttpOverrides.global = null;
    settings = SettingsController(store: MemorySettingsStore());
    link = CommaLink(settings: settings, tokens: MemoryCommaTokenStore());
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
  });

  tearDown(() async {
    link.dispose();
    settings.dispose();
    await g.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  void labTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox());
        link.session?.close();
        await tester.pump();
      }
    });
  }

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(done(), isTrue);
  }

  Future<void> start(
    WidgetTester tester, {
    bool owner = true,
    double scale = 1,
  }) async {
    await tester.runAsync(() async {
      g = await FakeWifiGateway.start(address: '127.0.0.2', localNetwork: true);
      await link.open(
        KovaDevice(
          host: g.address,
          port: g.port,
          bindScope: 'wifi',
          secure: true,
          localNetwork: true,
          pin: fixturePin(pinDeviceA),
        ),
      );
      if (owner) {
        await link.requestOwnerCode();
        await link.confirmOwnerCode(g.pairCode);
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: KovaLinkApp.theme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(children: [TailscaleVpnCard(link: link)]),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('lab-access-open')));
    await until(tester, () => find.text('실험실 키 없음').evaluate().isNotEmpty);
  }

  Future<void> add(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const ValueKey('lab-access-add')));
    await tester.tap(find.byKey(const ValueKey('lab-access-add')));
    await tester.pumpAndSettle();
    expect(find.textContaining('sudo'), findsOneWidget);
    expect(g.labWrites, isEmpty);
    await tester.tap(find.text('추가하고 SSH 켜기'));
    await until(
      tester,
      () => find
          .byKey(const ValueKey('lab-access-hostname'))
          .evaluate()
          .isNotEmpty,
    );
  }

  labTest('owner explicit add/copy; no writes on open or cancel', (
    tester,
  ) async {
    await start(tester);
    await open(tester);
    expect(g.labWrites, isEmpty);
    expect(find.byKey(const ValueKey('lab-access-hostname')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('lab-access-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(g.labWrites, isEmpty);
    await add(tester);
    await tester.tap(find.byKey(const ValueKey('lab-access-copy')));
    await tester.pumpAndSettle();
    expect(clipboard, g.labHostname);
    expect(g.labWrites, ['install']);
    expect(g.labBodies, ['']);
  });

  labTest('canChange false disables add and outdated is visible', (
    tester,
  ) async {
    await start(tester);
    g.labCanChange = false;
    g.labState = 'outdated';
    await tester.tap(find.byKey(const ValueKey('lab-access-open')));
    await until(tester, () => find.text('실험실 키 업데이트 필요').evaluate().isNotEmpty);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('lab-access-add')))
          .onPressed,
      isNull,
    );
    expect(find.textContaining('지금은 키를 추가할 수 없어요'), findsOneWidget);
    expect(g.labWrites, isEmpty);
  });

  labTest('successful install with null hostname has no copy', (tester) async {
    await start(tester);
    g.labHostname = null;
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('lab-access-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('추가하고 SSH 켜기'));
    await until(
      tester,
      () => find.textContaining('hostname은 지금 확인할 수 없어요').evaluate().isNotEmpty,
    );
    expect(find.text('실험실 키 있음'), findsOneWidget);
    expect(find.byKey(const ValueKey('lab-access-copy')), findsNothing);
    expect(g.labWrites, ['install']);
  });

  labTest('non-owner key action disabled', (tester) async {
    await start(tester, owner: false);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('lab-access-open')))
          .onPressed,
      isNull,
    );
    expect(g.labReads, 0);
  });

  labTest('409 and malformed replies never show success or copy', (
    tester,
  ) async {
    await start(tester);
    await open(tester);
    g.offroad = false;
    await tester.tap(find.byKey(const ValueKey('lab-access-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('추가하고 SSH 켜기'));
    await until(
      tester,
      () => find.textContaining('키를 추가해 주세요').evaluate().isNotEmpty,
    );
    expect(find.byKey(const ValueKey('lab-access-copy')), findsNothing);
    g.offroad = true;
    g.labResponse = {'installed': true};
    await tester.tap(find.byKey(const ValueKey('lab-access-refresh')));
    await until(
      tester,
      () => find.textContaining('응답 형식').evaluate().isNotEmpty,
    );
    expect(find.byKey(const ValueKey('lab-access-copy')), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('lab-access-add')))
          .onPressed,
      isNull,
    );
  });

  labTest('changing registered device clears hostname immediately', (
    tester,
  ) async {
    await start(tester);
    await open(tester);
    await add(tester);
    await tester.runAsync(
      () => settings.update(
        (value) => value.copyWith(
          registeredComma: RegisteredComma(
            pin: fixturePin(pinDeviceB),
            host: '127.0.0.3',
            port: 443,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('lab-access-copy')), findsNothing);
    expect(find.textContaining('콤마가 바뀌었어요'), findsOneWidget);
  });

  for (final size in [const Size(320, 568), const Size(800, 400)]) {
    labTest('dialog fits $size with 2x text', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await start(tester, scale: 2);
      await open(tester);
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('lab-access-refresh')).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('닫기').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('lab-access-add')).hitTestable(),
        findsOneWidget,
      );
    });
  }
}
