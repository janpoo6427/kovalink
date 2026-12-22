import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Offline instructions only: never starts installation or contacts a device.
class InstallGuidePanel extends StatelessWidget {
  const InstallGuidePanel({super.key});

  static const installAddress = 'https://tinyurl.com/kovapilot';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 12),
      Text('KovaPilot 설치하기', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      const Text('콤마의 설치 화면에 아래 주소를 입력하세요.'),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('설치 주소', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              const SelectableText(
                installAddress,
                key: ValueKey('install-address'),
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                key: const ValueKey('copy-install-address'),
                icon: const Icon(Icons.copy_outlined),
                label: const Text('주소 복사'),
                onPressed: () async {
                  await Clipboard.setData(
                    const ClipboardData(text: installAddress),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('설치 주소를 복사했어요')));
                },
              ),
            ],
          ),
        ),
      ),
      const _GuideCard(
        title: '설치 전 준비',
        icon: Icons.checklist_outlined,
        body:
            '• 안전한 곳에 주차하세요. 주행 중 설치는 금지입니다.\n'
            '• Wi-Fi와 전원을 연결하세요. 설치 중 전원을 끄지 마세요.\n'
            '• 여유 공간은 최소 12 GiB가 필요하며, 설치 중 더 필요할 수 있어요.\n'
            '• 내 차량과 콤마가 지원되는지 먼저 확인하세요.',
      ),
      const _GuideCard(
        title: '처음 설치할 때',
        icon: Icons.add_to_queue_outlined,
        body: '콤마에서 사용자 지정 소프트웨어 설치를 선택하고 위 주소를 입력하세요.',
      ),
      const _GuideCard(
        title: '교체·재설치',
        icon: Icons.swap_horiz,
        body:
            '1. 설정·주행 기록을 백업하세요. 지워질 수 있어요.\n'
            '2. 현재 소프트웨어의 제거·변경 안내에서 삭제 범위를 확인하고 설치 화면을 여세요.\n'
            '3. 위 주소로 설치하세요.\n'
            '공장 초기화가 꼭 필요한 것은 아닙니다. 다른 소프트웨어에서 KovaPilot으로 바꿀 때는 '
            '앱의 브랜치 변경을 쓰지 마세요.',
      ),
      const _GuideCard(
        title: '설치 후 확인',
        icon: Icons.fact_check_outlined,
        body:
            '콤마가 켜지면 버전·차량 설정·보정 안내를 확인하세요. '
            '경고나 문제가 있으면 주행에 쓰지 마세요.\n'
            'KovaLink에서 콤마를 연결하세요.',
      ),
      const _GuideCard(
        title: '설치가 멈췄을 때',
        icon: Icons.help_outline,
        body:
            'Wi-Fi·전원·여유 공간을 확인하세요. 같은 오류가 반복되면 '
            '멈춘 화면과 오류 내용을 알려 주세요. 검증을 건너뛰거나 백업을 지우지 마세요.\n'
            '설치 기록(설치가 시작된 뒤 생성):\n/data/kovapilot-bootstrap/install.log',
      ),
    ],
  );
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({
    required this.title,
    required this.icon,
    required this.body,
  });
  final String title;
  final IconData icon;
  final String body;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(body, style: const TextStyle(height: 1.6)),
        ],
      ),
    ),
  );
}
