import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kova_theme.dart';
import 'package:kovalink/src/app/screen_awake.dart';
import 'package:kovalink/src/features/can_setup/can_setup_screen.dart';
import 'package:kovalink/src/services/can_setup_client.dart';

/// The comma's side of the protocol (kovapilot/hud/can_learn.py) on loopback.
class _FakeComma {
  _FakeComma(this._socket) {
    _socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      for (var d = _socket.receive(); d != null; d = _socket.receive()) {
        final text = utf8.decode(d.data);
        expect(text, startsWith('KC1'));
        final request = jsonDecode(text.substring(3)) as Map<String, dynamic>;
        if (request['cmd'] != 'status') commands.add(request);
        if (dropCommands > 0 && request['cmd'] != 'status') {
          dropCommands--;
          continue;
        }
        if (garbage) {
          _socket
            ..send(utf8.encode('KC1{"v":'), d.address, d.port)
            ..send(utf8.encode('{}'), d.address, d.port)
            ..send([0x4B, 0x43, 0x31, 0xff, 0xfe], d.address, d.port);
          continue;
        }
        final reply = {...status, 'id': ?request['id']};
        _socket.send(utf8.encode('KC1${jsonEncode(reply)}'), d.address, d.port);
      }
    });
  }

  static Future<_FakeComma> start() async =>
      _FakeComma(await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0));

  final RawDatagramSocket _socket;
  int get port => _socket.port;
  void close() => _socket.close();

  final commands = <Map<String, dynamic>>[];
  int dropCommands = 0;
  bool garbage = false;
  Map<String, dynamic> status = idle();
}

Map<String, dynamic> idle({
  bool parked = true,
  bool done = false,
  Map<String, dynamic> signals = const {},
}) => {
  'v': 1,
  'car': 'HYUNDAI_IONIQ_5',
  'msgs': 143,
  'parked': parked ? 1 : 0,
  'engaged': 0,
  'builtin': 0,
  'done': done ? 1 : 0,
  'signals': {
    for (final name in ['left', 'right', 'brake', 'door', 'light'])
      name: {'n': 0},
    'bsdL': {'n': 0},
    'bsdR': {'n': 0},
    ...signals,
  },
};

Map<String, dynamic> running(String step, {required bool on}) => {
  ...idle(),
  'step': {'name': step, 'on': on ? 1 : 0, 'i': 2, 'n': 5, 'left': 4.2},
};

/// A client whose status the test sets.
class _ScriptedClient extends CanSetupClient {
  _ScriptedClient() : super(hosts: () => const []);

  final sent = <String>[];
  CanSetupStatus? _now;
  bool online = true;

  void show(Map<String, dynamic> json) {
    _now = CanSetupStatus.fromJson(json);
    notifyListeners();
  }

  @override
  CanSetupStatus? get status => _now;
  @override
  bool get connected => _now != null && online;
  @override
  bool get busy => false;
  @override
  Future<void> start() async {}
  @override
  void runStep(String step) => sent.add('step $step');
  @override
  void skip(String step) => sent.add('skip $step');
  @override
  void cancel() => sent.add('cancel');
  @override
  void finish() => sent.add('finish');
  @override
  void reset() => sent.add('reset');
}

Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 200 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ok(), isTrue);
}

void main() {
  group('client', () {
    late _FakeComma comma;
    late CanSetupClient client;

    setUp(() async {
      comma = await _FakeComma.start();
      client = CanSetupClient(
        hosts: () => ['127.0.0.1'],
        port: comma.port,
        interval: const Duration(milliseconds: 20),
        broadcast: false,
      );
      await client.start();
    });
    tearDown(() {
      client.dispose();
      comma.close();
    });

    test('reads the comma', () async {
      comma.status = {
        ...idle(
          signals: {
            'left': {'n': 3, 'op': 1, 'now': 1},
            'light': {'n': 0, 'fail': 'none'},
          },
        ),
        'drive': {'bsdL': 4, 'bsdR': 0, 'need': 12},
      };
      await _until(() => client.connected);
      final status = client.status!;
      expect(status.car, 'HYUNDAI_IONIQ_5');
      expect(status.parked, isTrue);
      expect(status.signal('left').count, 3);
      expect(status.signal('left').now, isTrue);
      expect(status.signal('light').fail, 'none');
      expect(status.signal('light').known, isFalse);
      expect((status.driveLeft, status.driveNeed), (4, 12));
    });

    test('a lost command is sent again with the same number', () async {
      await _until(() => client.connected);
      comma.dropCommands = 2;
      client.runStep('left');
      expect(client.busy, isTrue);
      await _until(() => !client.busy);
      expect(comma.commands.length, 3);
      expect(comma.commands.map((c) => c['id']).toSet(), hasLength(1));
      expect(comma.commands.first['step'], 'left');
    });

    test('commands given together are carried out in order', () async {
      await _until(() => client.connected);
      client
        ..skip('left')
        ..runStep('right')
        ..finish();
      await _until(() => !client.busy);
      final order = <Object?>[];
      for (final c in comma.commands) {
        if (order.isEmpty || order.last != c['cmd']) order.add(c['cmd']);
      }
      expect(order, ['skip', 'step', 'finish']);
    });

    test('silence is noticed', () async {
      await _until(() => client.connected);
      comma.close();
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      expect(client.connected, isFalse);
      expect(client.status, isNotNull);
    });

    test('an answer that is not ours changes nothing', () async {
      comma.garbage = true;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(client.connected, isFalse);
      comma.garbage = false;
      await _until(() => client.connected);
    });
  });

  group('screen', () {
    late _ScriptedClient client;

    Future<void> open(WidgetTester tester, {Size? size}) async {
      if (size != null) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }
      client = _ScriptedClient();
      await tester.pumpWidget(
        MaterialApp(
          theme: KovaTheme.light(),
          home: Scaffold(body: CanSetupScreen(client: client)),
        ),
      );
    }

    String instruction(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('can-setup-instruction')))
        .data!;

    bool startEnabled(WidgetTester tester) => tester
        .widget<ButtonStyleButton>(
          find.byKey(const ValueKey('can-setup-start')),
        )
        .enabled;

    testWidgets('cannot start without a parked car', (tester) async {
      await open(tester);
      expect(find.text('콤마 찾는 중'), findsOneWidget);
      expect(startEnabled(tester), isFalse);
      client.show(idle(parked: false));
      await tester.pump();
      expect(startEnabled(tester), isFalse);
      client.show({...idle(), 'engaged': 1});
      await tester.pump();
      expect(startEnabled(tester), isFalse);
      client.show(idle());
      await tester.pump();
      expect(startEnabled(tester), isTrue);
    });

    testWidgets('walks through every step and finishes', (tester) async {
      await open(tester);
      client.show(idle());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('can-setup-start')));
      final found = <String, dynamic>{};
      for (final step in ['quiet', 'left', 'right', 'brake', 'door', 'light']) {
        expect(client.sent.last, 'step $step');
        client.show(running(step, on: false));
        await tester.pump();
        if (step != 'quiet') {
          final off = instruction(tester);
          client.show(running(step, on: true));
          await tester.pump();
          expect(instruction(tester), isNot(off));
          expect(find.text('5초 · 2/5'), findsOneWidget);
          found[step] = {'n': 2};
        }
        client.show(idle(signals: found));
        await tester.pump(const Duration(seconds: 3));
      }
      expect(client.sent.last, 'finish');
      client.show(idle(done: true, signals: found));
      await tester.pump();
      expect(find.textContaining('분석을 마쳤어요'), findsOneWidget);
      expect(find.text('찾음 · CAN 2곳'), findsWidgets);
    });

    testWidgets('a step that found nothing can be redone or skipped', (
      tester,
    ) async {
      await open(tester);
      client.show(idle());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('can-setup-start')));
      client.show(running('quiet', on: false));
      client.show(idle());
      await tester.pump(const Duration(seconds: 3));
      client.show(running('left', on: true));
      client.show(
        idle(
          signals: {
            'left': {'n': 0, 'fail': 'none'},
          },
        ),
      );
      await tester.pump();
      expect(instruction(tester), contains('못 찾았어요'));
      await tester.tap(find.byKey(const ValueKey('can-setup-retry')));
      expect(client.sent.last, 'step left');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('can-setup-skip')));
      expect(client.sent.sublist(client.sent.length - 2), [
        'skip left',
        'step right',
      ]);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('can-setup-stop')));
      expect(client.sent.last, 'cancel');
    });

    testWidgets('the display stays on during the setup', (tester) async {
      final calls = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(ScreenAwake.channel, (call) async {
        calls.add(call.arguments);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(ScreenAwake.channel, null),
      );
      Route<void> route(String name) => MaterialPageRoute<void>(
        settings: RouteSettings(name: name),
        builder: (_) => const SizedBox(),
      );
      ScreenAwake()
        ..setForeground(true)
        ..didChangeTop(route(KovaRoutes.canSetup), null)
        ..didChangeTop(route(KovaRoutes.settingsApp), null);
      await tester.pump();
      expect(calls, [true, false]);
    });

    testWidgets('a refusal is explained', (tester) async {
      await open(tester);
      client.show(idle());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('can-setup-start')));
      client.show({...idle(parked: false), 'error': 'park'});
      await tester.pump();
      expect(instruction(tester), contains('P'));
    });

    for (final size in const [Size(360, 740), Size(800, 360)]) {
      testWidgets('fits $size', (tester) async {
        await open(tester, size: size);
        client.show(idle());
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('can-setup-start')));
        client.show(running('quiet', on: false));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
