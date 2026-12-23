import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// One signal of the car: found in its raw CAN, read by openpilot, or not.
@immutable
class CanSignal {
  const CanSignal({
    this.count = 0,
    this.byOpenpilot = false,
    this.skipped = false,
    this.fail,
    this.now,
  });

  factory CanSignal.fromJson(Object? raw) {
    final json = raw is Map ? raw : const <String, Object?>{};
    final now = json['now'];
    return CanSignal(
      count: json['n'] is int ? json['n'] as int : 0,
      byOpenpilot: json['op'] == 1,
      skipped: json['skip'] == 1,
      fail: json['fail'] is String ? json['fail'] as String : null,
      now: now is int ? now == 1 : null,
    );
  }

  /// Places in the car's CAN that carry it.
  final int count;
  final bool byOpenpilot;
  final bool skipped;

  /// 'none' (nothing answered to it) or 'moved' (the car left P); null = ok.
  final String? fail;

  /// On or off right now, null when unknown.
  final bool? now;

  bool get known => count > 0 || byOpenpilot;
}

/// The guided step running on the comma.
@immutable
class CanStep {
  const CanStep({
    required this.name,
    required this.on,
    required this.part,
    required this.parts,
    required this.left,
  });

  static CanStep? fromJson(Object? raw) {
    if (raw is! Map || raw['name'] is! String) return null;
    final left = raw['left'];
    return CanStep(
      name: raw['name'] as String,
      on: raw['on'] == 1,
      part: raw['i'] is int ? raw['i'] as int : 1,
      parts: raw['n'] is int ? raw['n'] as int : 1,
      left: left is num ? left.toDouble() : 0,
    );
  }

  final String name;

  /// The driver should hold the switch on (else off).
  final bool on;
  final int part;
  final int parts;

  /// Seconds left of this part.
  final double left;
}

@immutable
class CanSetupStatus {
  const CanSetupStatus({
    this.car = '',
    this.messages = 0,
    this.parked = false,
    this.engaged = false,
    this.builtin = false,
    this.done = false,
    this.signals = const {},
    this.step,
    this.driveLeft,
    this.driveRight,
    this.driveNeed = 0,
    this.error,
  });

  factory CanSetupStatus.fromJson(Map<String, dynamic> json) {
    final signals = json['signals'];
    final drive = json['drive'];
    return CanSetupStatus(
      car: json['car'] is String ? json['car'] as String : '',
      messages: json['msgs'] is int ? json['msgs'] as int : 0,
      parked: json['parked'] == 1,
      engaged: json['engaged'] == 1,
      builtin: json['builtin'] == 1,
      done: json['done'] == 1,
      signals: {
        if (signals is Map)
          for (final entry in signals.entries)
            '${entry.key}': CanSignal.fromJson(entry.value),
      },
      step: CanStep.fromJson(json['step']),
      driveLeft: drive is Map && drive['bsdL'] is int
          ? drive['bsdL'] as int
          : null,
      driveRight: drive is Map && drive['bsdR'] is int
          ? drive['bsdR'] as int
          : null,
      driveNeed: drive is Map && drive['need'] is int
          ? drive['need'] as int
          : 0,
      error: json['error'] is String ? json['error'] as String : null,
    );
  }

  /// openpilot's name of the car.
  final String car;

  /// Different CAN messages heard so far.
  final int messages;
  final bool parked;
  final bool engaged;

  /// kovapilot already has this car's own signals (Volkswagen MEB).
  final bool builtin;
  final bool done;
  final Map<String, CanSignal> signals;
  final CanStep? step;

  /// Passing cars used so far to find the blind-spot warnings while driving;
  /// null when nothing is being learned.
  final int? driveLeft;
  final int? driveRight;
  final int driveNeed;

  /// Why the last command was refused.
  final String? error;

  CanSignal signal(String name) => signals[name] ?? const CanSignal();
}

/// Talks to kovapilot's CAN learner (openpilot/kovapilot/hud/can_learn.py)
/// over UDP on the comma's Wi-Fi. It asks for guided steps and reads the
/// state. The only thing it can change on the comma is the display profile
/// of the bird's-eye view: no CAN is sent and no driving setting is touched.
class CanSetupClient extends ChangeNotifier {
  CanSetupClient({
    required this.hosts,
    this.port = defaultPort,
    this.interval = const Duration(milliseconds: 200),
    this.broadcast = true,
  });

  static const defaultPort = 5774;
  static const _magic = [0x4B, 0x43, 0x31]; // KC1
  static const _silence = Duration(seconds: 2);

  /// Where the comma may be, best guess first.
  final Iterable<String> Function() hosts;
  final int port;
  final Duration interval;

  /// Also ask the whole subnet until something answers.
  final bool broadcast;

  RawDatagramSocket? _socket;
  Timer? _timer;
  InternetAddress? _comma;
  final Stopwatch _sinceReply = Stopwatch();

  /// Commands not answered yet, sent one after another.
  final _pending = <Map<String, Object?>>[];
  int _id = DateTime.now().millisecondsSinceEpoch & 0x3fffffff;
  bool _disposed = false;
  bool _wasConnected = false;

  CanSetupStatus? _status;
  CanSetupStatus? get status => _status;

  bool get connected =>
      _status != null &&
      _sinceReply.isRunning &&
      _sinceReply.elapsed < _silence;

  /// A command is still on its way.
  bool get busy => _pending.isNotEmpty;

  Future<void> start() async {
    if (_socket != null || _disposed) return;
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    if (_disposed) {
      socket.close();
      return;
    }
    socket.broadcastEnabled = true;
    _socket = socket;
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      for (var d = socket.receive(); d != null; d = socket.receive()) {
        _receive(d);
      }
    }, onError: (Object _) {});
    _timer = Timer.periodic(interval, (_) => _tick());
    _tick();
  }

  /// Runs one guided step: 'quiet', 'left', 'right', 'brake', 'door', 'light'.
  void runStep(String step) => _command('step', step);
  void skip(String step) => _command('skip', step);
  void cancel() => _command('cancel');
  void finish() => _command('finish');
  void reset() => _command('reset');

  void _command(String cmd, [String? step]) {
    _pending.add({'cmd': cmd, 'step': ?step, 'id': ++_id});
    _tick();
  }

  void _tick() {
    if (_disposed) return;
    if (_wasConnected != connected) {
      _wasConnected = connected;
      if (!connected) _comma = null; // it may have another address now
      notifyListeners();
    }
    _send(_pending.firstOrNull ?? const {'cmd': 'status'});
  }

  void _send(Map<String, Object?> message) {
    final socket = _socket;
    if (socket == null) return;
    final data = [..._magic, ...utf8.encode(jsonEncode(message))];
    final comma = _comma;
    final targets = <InternetAddress>{
      if (comma != null)
        comma
      else ...[
        for (final host in hosts()) ?InternetAddress.tryParse(host),
        if (broadcast) InternetAddress('255.255.255.255'),
      ],
    };
    for (final target in targets) {
      try {
        socket.send(data, target, port);
      } on SocketException {
        // Wi-Fi is down for a moment; the next tick tries again.
      }
    }
  }

  void _receive(Datagram datagram) {
    final data = datagram.data;
    if (_disposed || data.length < 5 || data.length > 4096) return;
    for (var i = 0; i < _magic.length; i++) {
      if (data[i] != _magic[i]) return;
    }
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(data.sublist(_magic.length)));
    } on FormatException {
      return;
    }
    if (json is! Map<String, dynamic>) return;
    if (_comma != null && datagram.address != _comma) return;
    // An answer from before the running command says nothing about it.
    if (_pending.firstOrNull case final pending?) {
      if (json['error'] == 'starting' || json['id'] != pending['id']) return;
      _pending.removeAt(0);
      if (_pending.isNotEmpty) scheduleMicrotask(_tick);
    }
    _comma = datagram.address;
    if (json['error'] == 'starting') return;
    _status = CanSetupStatus.fromJson(json);
    _sinceReply
      ..reset()
      ..start();
    _wasConnected = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _socket?.close();
    super.dispose();
  }
}
