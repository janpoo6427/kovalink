import 'package:flutter/material.dart';
import 'package:kovalink/src/network/lab_registered_keys.dart';
import 'package:kovalink/src/services/comma_link.dart';

class RegisteredLabKeysDialog extends StatefulWidget {
  const RegisteredLabKeysDialog({
    required this.link,
    required this.supported,
    super.key,
  });
  final CommaLink link;
  final bool supported;
  @override
  State<RegisteredLabKeysDialog> createState() =>
      _RegisteredLabKeysDialogState();
}

class _RegisteredLabKeysDialogState extends State<RegisteredLabKeysDialog> {
  late final LabKeyClient _client;
  LabKeySnapshot? _snapshot;
  String? _message;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _client = LabKeyClient(widget.link, supported: widget.supported);
    widget.link.addListener(_connectionChanged);
    widget.link.settings.addListener(_connectionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  void _connectionChanged() {
    if (mounted && !_client.current) {
      setState(() {
        _snapshot = null;
        _message = '연결된 콤마가 바뀌었어요. 창을 닫고 다시 열어 주세요.';
      });
    }
  }

  @override
  void dispose() {
    widget.link.removeListener(_connectionChanged);
    widget.link.settings.removeListener(_connectionChanged);
    super.dispose();
  }

  Future<void> _request(
    Future<LabKeySnapshot> Function() action, {
    bool removal = false,
  }) async {
    if (_busy || !_client.current) return;
    setState(() {
      _busy = true;
      _snapshot = null;
      _message = null;
    });
    try {
      final snapshot = await action();
      if (!mounted || !_client.current) return;
      setState(() {
        _snapshot = snapshot;
        if (removal) {
          _message = snapshot.alreadyAbsent == true
              ? '선택한 항목은 이미 없어요. 다른 키는 삭제하지 않았어요.'
              : '선택한 항목의 ${snapshot.removed}줄을 삭제했어요. 다른 키는 유지돼요.';
        }
      });
    } on LabKeyException catch (e) {
      if (mounted && _client.current) setState(() => _message = e.message);
    } on Exception {
      if (mounted && _client.current) {
        setState(
          () => _message =
              '응답을 확인하지 못했지만 삭제됐을 수 있어요. 자동으로 재시도하지 않으니 목록을 새로 확인해 주세요.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _connectionChanged();
      }
    }
  }

  Future<void> _refresh() => _request(_client.refresh);
  Future<void> _confirm(LabKeySnapshot snapshot, RegisteredLabKey key) async {
    if (_busy ||
        !_client.current ||
        !identical(_snapshot, snapshot) ||
        !snapshot.canChange) {
      return;
    }
    final last = snapshot.keys.length == 1;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(last ? '마지막 읽을 수 있는 키 삭제' : '선택한 등록 키 삭제'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              key.fingerprint,
              key: const ValueKey('lab-key-confirm-fingerprint'),
            ),
            const SizedBox(height: 12),
            Text(
              '삭제할 줄 수: ${key.occurrences}\n내용이 완전히 같은 줄만 지워요. 같은 지문이어도 옵션·주석이 다르면 남겨 둬요.',
            ),
            const SizedBox(height: 12),
            if (last) const Text('마지막 읽을 수 있는 키를 삭제하면 새 SSH 접속이 막힐 수 있어요.'),
            const Text('기존 연결이 유지돼도 새 접속은 안 될 수 있어요. 키를 지워도 SSH는 꺼지지 않아요.'),
            if (snapshot.unreadableLines > 0)
              Text(
                '읽지 못한 줄 ${snapshot.unreadableLines}개는 남겨 둬요. 모든 접속 권한이 사라진다고 보장할 수 없어요.',
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const ValueKey('lab-key-confirm-remove'),
            onPressed: () {
              Navigator.pop(
                context,
                _client.current && identical(_snapshot, snapshot),
              );
            },
            child: Text(last ? '위험을 이해하고 마지막 키 삭제' : '선택한 항목 삭제'),
          ),
        ],
      ),
    );
    if (confirmed == true &&
        mounted &&
        _client.current &&
        identical(_snapshot, snapshot)) {
      await _request(
        () => _client.remove(snapshot, key, confirmLast: last),
        removal: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return AlertDialog(
      key: const ValueKey('lab-keys-dialog'),
      scrollable: true,
      title: const Text('등록된 SSH 키 관리'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('기어를 P에 놓고 시동을 꺼야 키를 지울 수 있어요. SSH는 꺼지지 않아요.'),
            if (_busy) const LinearProgressIndicator(),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_message!, key: const ValueKey('lab-keys-message')),
              ),
            if (snapshot != null) ...[
              Text(snapshot.sshEnabled ? 'SSH 켜짐' : 'SSH 꺼짐'),
              if (!snapshot.canChange)
                const Text('지금은 삭제할 수 없어요. 기어를 P에 놓고 시동을 끈 뒤 목록을 새로 확인해 주세요.'),
              Text('읽지 못한 줄: ${snapshot.unreadableLines}'),
              if (snapshot.unreadableLines > 0)
                const Text('이 줄들은 삭제하지 않아요. 모든 접속 권한이 사라진다고 보장할 수 없어요.'),
              if (snapshot.keys.isEmpty) const Text('읽을 수 있는 등록 키가 없어요.'),
              for (final key in snapshot.keys) ...[
                const Divider(),
                Text(key.fingerprint),
                Text('종류: ${key.type}'),
                Text(
                  '주석: ${key.comment?.isNotEmpty == true ? key.comment : '없음'}',
                ),
                Text(key.restricted ? '접속 제한 옵션 있음' : '접속 제한 옵션 없음'),
                Text('동일한 줄 수: ${key.occurrences}'),
                OutlinedButton(
                  key: ValueKey('lab-key-remove-${key.id}'),
                  onPressed: _busy || !_client.current || !snapshot.canChange
                      ? null
                      : () => _confirm(snapshot, key),
                  child: const Text('이 항목 삭제'),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('lab-keys-refresh'),
          onPressed: _busy || !_client.current ? null : _refresh,
          child: const Text('목록 새로 확인'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
      ],
    );
  }
}
