import 'package:flutter/material.dart';
import 'package:kovalink/src/network/ssh_public_key.dart';

/// Holds pasted public text only for this dialog; never persists or logs it.
class CustomPublicKeyDialog extends StatefulWidget {
  const CustomPublicKeyDialog({required this.isCurrent, super.key});
  final bool Function() isCurrent;

  @override
  State<CustomPublicKeyDialog> createState() => _CustomPublicKeyDialogState();
}

class _CustomPublicKeyDialogState extends State<CustomPublicKeyDialog> {
  final _text = TextEditingController();
  String? _error;
  SshPublicKey? _preview;

  @override
  void dispose() {
    _text.clear();
    _text.dispose();
    super.dispose();
  }

  void _review() {
    if (!widget.isCurrent()) {
      setState(() => _error = '연결된 콤마가 바뀌었어요. 창을 닫고 다시 열어 주세요.');
      return;
    }
    try {
      final parsed = SshPublicKey.parse(_text.text);
      setState(() {
        _preview = parsed;
        _error = null;
      });
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return AlertDialog(
      key: const ValueKey('lab-custom-dialog'),
      scrollable: true,
      title: Text(preview == null ? '공개키 직접 입력' : '입력한 키 확인'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (preview == null) ...[
              const Text('SSH 공개키(.pub) 한 개를 붙여 넣어 주세요. 비밀키는 넣지 마세요.'),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('lab-custom-input'),
                controller: _text,
                minLines: 3,
                maxLines: 5,
                maxLength: 8192,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.multiline,
                decoration: const InputDecoration(
                  labelText: 'SSH 공개키',
                  hintText: 'ssh-ed25519 AAAA…',
                  border: OutlineInputBorder(),
                ),
              ),
            ] else ...[
              Text('키 종류: ${preview.type}'),
              const SizedBox(height: 8),
              const Text('SHA256 지문'),
              SelectableText(
                preview.fingerprint,
                key: const ValueKey('lab-custom-fingerprint'),
              ),
              const SizedBox(height: 12),
              const Text(
                '키를 추가하면 SSH가 켜져요. 짝이 되는 비밀키를 가진 사람은 comma 계정으로 접속해 관리자 권한(sudo)을 쓸 수 있어요. 믿을 수 있는 키인지 지문을 확인해 주세요. 기존 GitHub 키와 실험실 키는 그대로 둬요.',
              ),
            ],
            if (_error case final error?) ...[
              const SizedBox(height: 8),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        if (preview != null)
          TextButton(
            onPressed: () => setState(() {
              _preview = null;
              _error = null;
            }),
            child: const Text('수정'),
          ),
        FilledButton(
          key: const ValueKey('lab-custom-next'),
          onPressed: preview == null
              ? _review
              : () {
                  if (!widget.isCurrent()) {
                    setState(() => _error = '연결된 콤마가 바뀌었어요. 창을 닫고 다시 열어 주세요.');
                    return;
                  }
                  Navigator.pop(context, preview);
                },
          child: Text(preview == null ? '지문 확인' : '추가하고 SSH 켜기'),
        ),
      ],
    );
  }
}
