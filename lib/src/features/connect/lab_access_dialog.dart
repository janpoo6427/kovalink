import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kovalink/src/network/lab_access.dart';
import 'package:kovalink/src/services/comma_link.dart';

/// Opened only by the owner; merely opening it never changes device keys.
class LabAccessDialog extends StatefulWidget {
  const LabAccessDialog({required this.link, super.key});
  final CommaLink link;

  @override
  State<LabAccessDialog> createState() => _LabAccessDialogState();
}

class _LabAccessDialogState extends State<LabAccessDialog> {
  late final _client = LabAccessClient(widget.link);
  late final _session = widget.link.session;
  late final _pin = widget.link.registered?.pin;
  bool _busy = false;
  bool _changed = false;
  LabAccessStatus? _status;
  String? _hostname;
  String? _error;
  String? _notice;

  bool get _current =>
      !_changed &&
      _client.canManage &&
      identical(widget.link.session, _session) &&
      widget.link.registered?.pin == _pin;

  @override
  void initState() {
    super.initState();
    widget.link.addListener(_connectionChanged);
    widget.link.settings.addListener(_connectionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run(LabAccessAction.status);
    });
  }

  void _connectionChanged() {
    if (mounted && !_current) {
      setState(() {
        _changed = true;
        _status = null;
        _hostname = null;
        _notice = null;
        _error = '연결된 콤마가 바뀌었어요. 창을 닫고 다시 열어 주세요.';
      });
    }
  }

  @override
  void dispose() {
    widget.link.removeListener(_connectionChanged);
    widget.link.settings.removeListener(_connectionChanged);
    super.dispose();
  }

  Future<void> _run(LabAccessAction action) async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      // Never retain an old hostname after any new request or uncertain write.
      _hostname = null;
      _status = null;
    });
    try {
      final result = await _client.run(action);
      if (!mounted || !_current) return;
      setState(() {
        _status = result;
        if (action == LabAccessAction.add) {
          _hostname = result.hostname;
          _notice = result.hostname == null
              ? '키 저장과 SSH 켜짐을 확인했어요. 콤마 hostname은 지금 확인할 수 없어요.'
              : '키 저장과 SSH 켜짐을 확인했어요.';
        }
      });
    } on LabAccessException catch (error) {
      if (mounted && _current) setState(() => _error = error.message);
    } on Exception {
      if (mounted && _current) {
        setState(
          () => _error = '응답을 확인하지 못했어요. 자동으로 다시 요청하지 않아요. 상태 확인 후 다시 시도해 주세요.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm(LabAccessAction action) async {
    if (_busy || !_current) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('접속 키 추가'),
        content: const Text(
          'kovapilot이 보관한 공개키를 추가하고 SSH도 켭니다. 짝이 되는 비밀키를 가진 쪽은 이 콤마에 comma 계정으로 접속하고 sudo를 사용할 수 있어요. 신뢰하는 실험실에 접속을 허용할 때만 추가해 주세요. 기존 GitHub 키는 보존돼요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('추가하고 SSH 켜기'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && _current) await _run(action);
  }

  Future<void> _copy() async {
    final hostname = _hostname;
    if (hostname == null || !_current || _busy) return;
    try {
      await Clipboard.setData(ClipboardData(text: hostname));
      if (mounted && _current && _hostname == hostname) {
        setState(() => _notice = 'hostname을 복사했어요.');
      }
    } on Exception {
      if (mounted && _current) {
        setState(() => _error = '복사하지 못했어요. hostname을 길게 눌러 복사해 주세요.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return AlertDialog(
      key: const ValueKey('lab-access-dialog'),
      scrollable: true,
      title: const Text('실험실 접속 키'),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('P·시동 꺼짐 상태에서만 변경해 주세요. 키 추가 시 SSH도 켜집니다.'),
            const SizedBox(height: 12),
            if (_busy) const LinearProgressIndicator(),
            if (status != null) ...[
              Text(switch (status.state) {
                'installed' => '실험실 키 있음',
                'outdated' => '실험실 키 업데이트 필요',
                _ => '실험실 키 없음',
              }),
              if (status.willEnable) const Text('키 추가 시 SSH도 켭니다.'),
              if (!status.canChange)
                const Text('지금은 키를 추가할 수 없어요. P·시동 꺼짐 상태에서만 가능해요.'),
              Text(status.sshEnabled ? 'SSH 켜짐' : 'SSH 꺼짐'),
            ],
            if (_notice case final notice?) ...[
              const SizedBox(height: 8),
              Text(notice),
            ],
            if (_hostname case final hostname?) ...[
              const SizedBox(height: 12),
              const Text('콤마 hostname'),
              SelectableText(
                hostname,
                key: const ValueKey('lab-access-hostname'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('lab-access-copy'),
                onPressed: _busy || !_current ? null : _copy,
                icon: const Icon(Icons.copy_outlined),
                label: const Text('hostname 복사'),
              ),
              const SizedBox(height: 8),
              const Text('실제 접속에는 VPN 공유 등 네트워크 연결도 필요해요.'),
            ],
            if (_error case final error?) ...[
              const SizedBox(height: 8),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              '키 값은 앱이 아니라 kovapilot에서 관리해요. 콤마 설정에서 키를 지워도 저절로 다시 넣지 않아요.',
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          key: const ValueKey('lab-access-refresh'),
          onPressed: _busy || !_current
              ? null
              : () => _run(LabAccessAction.status),
          child: const Text('상태 확인'),
        ),
        FilledButton(
          key: const ValueKey('lab-access-add'),
          onPressed: _busy || !_current || status == null || !status.canChange
              ? null
              : () => _confirm(LabAccessAction.add),
          child: const Text('키 추가'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
      ],
    );
  }
}
