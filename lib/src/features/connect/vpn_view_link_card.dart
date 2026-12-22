import 'package:kovalink/src/widgets/comma_connection_note.dart';
// kova_kovaweb_1216_fix2 [인증 고침 A1] (D10 A, janpoo 12/16 18:46): 'VPN으로
// 보기 연결'. kovaweb (네트워크 > 앱 연결) makes a one-time code; typed here on
// the comma's Wi-Fi, the comma gives this phone a read-only token, so the app
// also reads the comma over the VPN. It changes nothing on the comma. 지우기
// forgets the token on this phone; kovaweb ends every app connection on the
// comma (and a lost-phone recovery there ends them too).
import 'package:flutter/material.dart';
import 'package:kovalink/src/network/app_link.dart';
import 'package:kovalink/src/services/comma_link.dart';

class VpnViewLinkCard extends StatefulWidget {
  const VpnViewLinkCard({required this.link, super.key});

  final CommaLink link;

  @override
  State<VpnViewLinkCard> createState() => _VpnViewLinkCardState();
}

class _VpnViewLinkCardState extends State<VpnViewLinkCard> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _message;
  bool _failed = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  bool get _onWifi {
    final session = widget.link.session;
    return session != null &&
        !session.isClosed &&
        session.localNetworkPin != null;
  }

  bool get _linked {
    final session = widget.link.session;
    return session != null && !session.isClosed && session.sendsToken;
  }

  Future<void> _get() async {
    final code = _code.text.trim();
    if (!AppLinkClient.codePattern.hasMatch(code)) {
      setState(() {
        _message = 'kovaweb에 나온 6자리 숫자를 넣어 주세요.';
        _failed = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    AppLinkResult result = const AppLinkFailed(AppLinkText.failed);
    try {
      result = await widget.link.confirmAppLinkCode(code);
    } catch (_) {
      // kovalink_review_fixes (L3): shown as the plain failure, never the
      // error itself (it could carry the code or the token).
    } finally {
      // The button works again whatever happened.
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    setState(() {
      switch (result) {
        case AppLinkAccepted():
          _code.clear();
          _message = '보기 인증을 저장했어요. VPN을 켠 뒤 IP로 연결에서 콤마의 VPN 주소를 넣어 주세요.';
          _failed = false;
        case AppLinkWrong(:final remaining):
          _message = remaining == null
              ? '코드가 틀렸어요.'
              : '코드가 틀렸어요. 남은 횟수 $remaining';
          _failed = true;
        case AppLinkFailed(:final message):
          _message = message;
          _failed = true;
      }
    });
  }

  Future<void> _forget() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('VPN 보기 연결을 지울까요?'),
        content: const Text(
          '이 휴대폰에 저장한 보기 토큰을 지워요. 콤마 쪽 연결은 kovaweb의 앱 연결에서 모두 지울 수 있어요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const ValueKey('vpn-view-link-forget-ok'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok == true) await widget.link.forget();
  }

  @override
  Widget build(BuildContext context) {
    final linked = _linked;
    return Card(
      key: const ValueKey('vpn-view-link-card'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('VPN으로 보기 연결', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '${linked ? '' : 'kovaweb > 네트워크 > 앱 연결에서 6자리 코드를 받아 넣어 주세요. '}'
              'VPN으로 콤마를 볼 수 있지만 설정은 바꿀 수 없어요. '
              '연결할 때는 휴대폰 주소가 아닌 콤마의 VPN 주소를 넣어 주세요.',
            ),
            const SizedBox(height: 8),
            if (linked)
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '연결됨 · 보기 전용',
                      key: ValueKey('vpn-view-link-linked'),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('vpn-view-link-forget'),
                    onPressed: _busy ? null : _forget,
                    child: const Text('지우기'),
                  ),
                ],
              )
            else ...[
              if (!_onWifi)
                if (widget.link.session == null ||
                    widget.link.session!.isClosed)
                  const CommaConnectionNote()
                else
                  Text(
                    '같은 Wi-Fi 연결이 필요합니다.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('vpn-view-link-code'),
                      controller: _code,
                      enabled: _onWifi && !_busy,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: 'kovaweb 코드 6자리',
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    key: const ValueKey('vpn-view-link-get'),
                    onPressed: _busy || !_onWifi ? null : _get,
                    child: const Text('코드 확인'),
                  ),
                ],
              ),
            ],
            if (_message case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  message,
                  key: const ValueKey('vpn-view-link-message'),
                  style: _failed
                      ? TextStyle(color: Theme.of(context).colorScheme.error)
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
