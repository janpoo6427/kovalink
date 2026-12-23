import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kovalink/src/app/kova_theme.dart';
import 'package:kovalink/src/services/can_setup_client.dart';

/// What the driver is asked in one guided step.
class _Guide {
  const _Guide(this.name, this.title, this.icon, this.on, this.off);
  final String name;
  final String title;
  final IconData icon;
  final String on;
  final String off;
}

const _quiet = _Guide(
  'quiet',
  '가만히 두기',
  Icons.pan_tool_outlined,
  '',
  '아무것도 만지지 말고 기다리세요',
);

const _guides = [
  _Guide(
    'left',
    '왼쪽 깜빡이',
    Icons.turn_left_rounded,
    '왼쪽 깜빡이를 켜 두세요',
    '깜빡이를 끄고 기다리세요',
  ),
  _Guide(
    'right',
    '오른쪽 깜빡이',
    Icons.turn_right_rounded,
    '오른쪽 깜빡이를 켜 두세요',
    '깜빡이를 끄고 기다리세요',
  ),
  _Guide(
    'brake',
    '브레이크',
    Icons.do_not_step_rounded,
    '브레이크를 밟고 계세요',
    '브레이크에서 발을 떼고 기다리세요',
  ),
  _Guide(
    'door',
    '운전석 문',
    Icons.sensor_door_outlined,
    '운전석 문을 열어 두세요',
    '운전석 문을 닫고 기다리세요',
  ),
  _Guide(
    'light',
    '전조등',
    Icons.light_mode_outlined,
    '전조등(하향등)을 켜 두세요',
    '전조등을 끄고 기다리세요',
  ),
];

enum _Phase { overview, running, found, failed }

/// 차량 CAN 신호 설정: every car sends other CAN messages, so once per car
/// the driver switches a few things on and off while parked and the comma
/// finds which bits follow. The result feeds the bird's-eye view only.
class CanSetupScreen extends StatefulWidget {
  const CanSetupScreen({required this.client, super.key});

  /// Owned by this screen: started here and disposed with it.
  final CanSetupClient client;

  @override
  State<CanSetupScreen> createState() => _CanSetupScreenState();
}

class _CanSetupScreenState extends State<CanSetupScreen> {
  CanSetupClient get _client => widget.client;

  var _phase = _Phase.overview;
  List<_Guide> _queue = const [];
  int _at = 0;

  /// The comma has shown the asked step running.
  bool _seen = false;
  bool? _lastOn;
  String? _refused;
  Timer? _next;

  /// 'moved', or 'none' for the step that found nothing.
  String? _why;

  _Guide get _guide => _queue[_at];

  @override
  void initState() {
    super.initState();
    _client.addListener(_changed);
    unawaited(_client.start().catchError((Object _) {}));
  }

  @override
  void dispose() {
    _next?.cancel();
    _client.removeListener(_changed);
    _client.dispose();
    super.dispose();
  }

  void _start(List<_Guide> queue) {
    setState(() {
      _queue = queue;
      _at = 0;
    });
    _run();
  }

  void _run() {
    _next?.cancel();
    setState(() {
      _phase = _Phase.running;
      _seen = false;
      _lastOn = null;
      _refused = null;
      _why = null;
    });
    _client.runStep(_guide.name);
  }

  void _advance() {
    _next?.cancel();
    if (_at + 1 < _queue.length) {
      _at++;
      _run();
      return;
    }
    _client.finish();
    setState(() => _phase = _Phase.overview);
  }

  void _skip() {
    if (_guide.name != _quiet.name) _client.skip(_guide.name);
    _advance();
  }

  void _stop() {
    _next?.cancel();
    _client.cancel();
    setState(() => _phase = _Phase.overview);
  }

  void _changed() {
    if (!mounted) return;
    final status = _client.status;
    if (_phase == _Phase.running && status != null && !_client.busy) {
      final step = status.step;
      if (step != null && step.name == _guide.name) {
        _seen = true;
        if (_lastOn != null && _lastOn != step.on) {
          unawaited(HapticFeedback.heavyImpact());
          unawaited(SystemSound.play(SystemSoundType.click));
        }
        _lastOn = step.on;
      } else if (status.error != null && !_seen) {
        _refused = status.error;
        _phase = _Phase.failed;
      } else if (_seen && step == null) {
        _finished(status);
      }
    }
    setState(() {});
  }

  void _finished(CanSetupStatus status) {
    final fail = _guide.name == _quiet.name
        ? (status.parked && !status.engaged ? null : 'moved')
        : status.signal(_guide.name).fail;
    if (fail != null) {
      _why = fail;
      _phase = _Phase.failed;
      return;
    }
    _phase = _Phase.found;
    _next?.cancel();
    _next = Timer(const Duration(seconds: 2), _advance);
  }

  Future<void> _reset() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('분석 결과를 지울까요?'),
        content: const Text('이 차에서 찾은 CAN 신호를 콤마에서 지우고 처음부터 다시 찾아요.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) _client.reset();
  }

  @override
  Widget build(BuildContext context) {
    final status = _client.status;
    final connected = _client.connected;
    final wizard = _phase != _Phase.overview;
    return PopScope(
      canPop: !wizard,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _stop();
      },
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              if (wizard)
                _wizard(context, status, connected)
              else ...[
                _overview(context, status, connected),
                if (status != null) _SignalList(status: status),
                const _Safety(),
                if (status != null && status.signals.values.any((s) => s.known))
                  TextButton(
                    key: const ValueKey('can-setup-reset'),
                    onPressed: connected ? _reset : null,
                    child: const Text('분석 결과 지우고 처음부터'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _overview(
    BuildContext context,
    CanSetupStatus? status,
    bool connected,
  ) {
    final text = Theme.of(context).textTheme;
    final String line;
    if (!connected || status == null) {
      line =
          '콤마를 찾는 중이에요. 차 시동(전원)을 켜고, 휴대폰과 콤마가 같은 Wi-Fi 나 '
          '핫스팟에 있는지 확인해 주세요. CAN 분석이 들어간 kovapilot 이 콤마에 있어야 해요.';
    } else if (status.engaged) {
      line = '오픈파일럿이 작동 중이에요. 차를 세우고 해제한 뒤 시작해 주세요.';
    } else if (!status.parked) {
      line = '차를 안전한 곳에 세우고 기어를 P 에 두면 시작할 수 있어요.';
    } else if (status.done) {
      line = '분석을 마쳤어요. 아래에서 스위치를 켜고 꺼 보며 맞는지 확인하세요.';
    } else {
      line = '화면 안내에 따라 깜빡이, 브레이크, 문, 전조등을 켜고 끄면 돼요. 약 3분 걸려요.';
    }
    final ready =
        connected && status != null && status.parked && !status.engaged;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  connected ? Icons.sensors_rounded : Icons.wifi_find_rounded,
                  color: connected ? KovaTheme.success : KovaTheme.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    connected && status != null
                        ? (status.car.isEmpty ? '차량 연결됨' : status.car)
                        : '콤마 찾는 중',
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (connected && status != null && status.messages > 0)
                  Text(
                    'CAN 메시지 ${status.messages}종',
                    style: text.bodySmall?.copyWith(color: KovaTheme.muted),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(line, key: const ValueKey('can-setup-line')),
            if (connected && status != null && status.builtin) ...[
              const SizedBox(height: 8),
              const Text(
                '이 차는 주변 차·차선·사각지대 신호가 kovapilot 에 이미 들어 있어요. '
                '분석하면 전조등처럼 빠진 신호를 더 찾아요.',
                style: TextStyle(color: KovaTheme.muted),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('can-setup-start'),
              onPressed: ready ? () => _start([_quiet, ..._guides]) : null,
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(status?.done ?? false ? '다시 분석하기' : '분석 시작'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _wizard(BuildContext context, CanSetupStatus? status, bool connected) {
    final text = Theme.of(context).textTheme;
    final step = _phase == _Phase.running && status?.step?.name == _guide.name
        ? status!.step
        : null;
    final on = step?.on ?? false;
    final String big;
    final String small;
    switch (_phase) {
      case _Phase.failed:
        big = switch (_refused ?? _why) {
          'park' || 'moved' => '기어를 P 에 두고 다시 해 주세요',
          'engaged' => '오픈파일럿을 해제하고 다시 해 주세요',
          'no_can' => '차의 CAN 신호가 아직 안 와요',
          'none' => '${_guide.title} 신호를 못 찾았어요',
          _ => '콤마가 이 단계를 할 수 없다고 해요',
        };
        small = (_refused ?? _why) == 'none'
            ? '안내가 바뀔 때 바로 켜고 끄면 잘 찾아요. 이 차의 CAN 에 신호가 없을 수도 있으니, 안 되면 건너뛰세요.'
            : '차가 움직이거나 기어가 바뀌면 분석을 멈춰요.';
      case _Phase.found:
        final signal = status?.signal(_guide.name) ?? const CanSignal();
        big = _guide.name == _quiet.name || !signal.known
            ? '다음으로 넘어가요'
            : '${_guide.title} 찾았어요';
        small = '';
      case _Phase.running || _Phase.overview:
        big = step == null
            ? (connected ? '준비 중' : '콤마 연결을 기다리는 중')
            : (on ? _guide.on : _guide.off);
        small = step == null
            ? ''
            : '${step.left.ceil()}초 · ${step.part}/${step.parts}';
    }
    final color = switch (_phase) {
      _Phase.failed => KovaTheme.danger,
      _Phase.found => KovaTheme.success,
      _ => on ? KovaTheme.accent : KovaTheme.muted,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LinearProgressIndicator(
              value: (_at + 1) / _queue.length,
              minHeight: 6,
              borderRadius: BorderRadius.circular(3),
            ),
            const SizedBox(height: 12),
            Text(
              '${_at + 1}/${_queue.length} · ${_guide.title}',
              style: text.bodyMedium?.copyWith(color: KovaTheme.muted),
            ),
            const SizedBox(height: 18),
            Icon(
              switch (_phase) {
                _Phase.failed => Icons.error_outline_rounded,
                _Phase.found => Icons.check_circle_rounded,
                _ => _guide.icon,
              },
              size: 72,
              color: color,
            ),
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Text(
                big,
                key: const ValueKey('can-setup-instruction'),
                textAlign: TextAlign.center,
                style: text.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: _phase == _Phase.running && on
                      ? KovaTheme.accent
                      : null,
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: _phase == _Phase.failed ? null : 24,
              child: Text(small, textAlign: TextAlign.center),
            ),
            const SizedBox(height: 18),
            if (_phase == _Phase.failed)
              FilledButton(
                key: const ValueKey('can-setup-retry'),
                onPressed: _run,
                child: const Text('다시 하기'),
              ),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    key: const ValueKey('can-setup-stop'),
                    onPressed: _stop,
                    child: const Text('그만하기'),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    key: const ValueKey('can-setup-skip'),
                    onPressed: _phase == _Phase.found ? null : _skip,
                    child: const Text('건너뛰기'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SignalList extends StatelessWidget {
  const _SignalList({required this.status});

  final CanSetupStatus status;

  String _label(CanSignal signal) {
    if (signal.count > 0) return '찾음 · CAN ${signal.count}곳';
    if (signal.byOpenpilot) return '오픈파일럿이 읽음';
    if (signal.skipped) return '건너뜀';
    if (signal.fail == 'none') return '못 찾음';
    return '아직 안 함';
  }

  String _blindSpot(CanSignal signal, int? events) {
    if (signal.byOpenpilot) return '오픈파일럿이 읽음';
    if (signal.count > 0) return '주행 통계로 추정 · CAN ${signal.count}곳';
    if (events != null) {
      return '주행하며 찾는 중 · 옆 차로 차 $events/${status.driveNeed}대';
    }
    return status.done ? '이 차에서는 못 찾아요' : '분석을 마치면 주행하며 찾아요';
  }

  @override
  Widget build(BuildContext context) {
    Widget row(String name, String title, IconData icon, String label) {
      final signal = status.signal(name);
      return ListTile(
        key: ValueKey('can-signal-$name'),
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(label),
        trailing: signal.now == null
            ? null
            : Text(
                signal.now! ? '켜짐' : '꺼짐',
                style: TextStyle(
                  color: signal.now! ? KovaTheme.success : KovaTheme.muted,
                  fontWeight: FontWeight.w800,
                ),
              ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Column(
          children: [
            for (final guide in _guides)
              row(
                guide.name,
                guide.title,
                guide.icon,
                _label(status.signal(guide.name)),
              ),
            row(
              'bsdL',
              '왼쪽 사각지대',
              Icons.chevron_left_rounded,
              _blindSpot(status.signal('bsdL'), status.driveLeft),
            ),
            row(
              'bsdR',
              '오른쪽 사각지대',
              Icons.chevron_right_rounded,
              _blindSpot(status.signal('bsdR'), status.driveRight),
            ),
          ],
        ),
      ),
    );
  }
}

class _Safety extends StatelessWidget {
  const _Safety();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.fromLTRB(4, 14, 4, 8),
    child: Text(
      '찾은 신호는 버드아이뷰 표시에만 써요. 콤마는 CAN 을 듣기만 하고 보내지 않으며, '
      '조향과 가감속에는 쓰지 않아요. 신호가 틀리거나 빠질 수 있으니 운전할 때는 직접 확인하세요.',
      style: TextStyle(color: KovaTheme.muted, fontSize: 13, height: 1.45),
    ),
  );
}
