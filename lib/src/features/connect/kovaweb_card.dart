import 'package:kovalink/src/widgets/comma_connection_note.dart';
// kovaweb (kova_kovaweb_1216, janpoo 12/16 09:01): owner registration, device
// settings, the VPN, the lab key, Git and restart moved to the comma settings
// web page. KovaLink keeps its own app settings and reads the device; this card
// only opens kovaweb in the phone's browser - the comma's private Wi-Fi
// address and the kovaweb port, nothing else (no token, query or user info).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// kovaweb's port on the comma's Wi-Fi address (kovapilot
/// gateway/kovaweb/app.py WEB_PORT).
const kovawebPort = 8085;

bool _privateIPv4(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final b = address.rawAddress;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168);
}

/// The kovaweb page for a gateway origin or address
/// (`https://192.168.0.5:8082`, `192.168.0.5:8082`, `192.168.0.5`), or null
/// when it is not the comma's private Wi-Fi IPv4 address (kovaweb listens
/// there only, not on the VPN).
Uri? kovawebUri(String? gateway) {
  if (gateway == null || gateway.trim().isEmpty) return null;
  final text = gateway.trim();
  final parsed = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  final host = parsed?.host;
  if (host == null || host.isEmpty) return null;
  final address = InternetAddress.tryParse(host);
  if (address == null || !_privateIPv4(address)) return null;
  return Uri(scheme: 'https', host: host, port: kovawebPort, path: '/');
}

typedef KovawebLauncher = Future<bool> Function(Uri uri);

Future<bool> _openInBrowser(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

class KovawebCard extends StatelessWidget {
  const KovawebCard({required this.gateway, this.launcher, super.key});

  /// The comma's gateway origin or address (null: not found yet).
  final String? gateway;

  /// Injected by tests; otherwise the phone's default browser.
  final KovawebLauncher? launcher;

  @override
  Widget build(BuildContext context) {
    final uri = kovawebUri(gateway);
    return Card(
      key: const ValueKey('kovaweb-card'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '콤마 설정 웹(kovaweb)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (uri == null) ...[
              const SizedBox(height: 4),
              if (gateway == null || gateway!.trim().isEmpty)
                const CommaConnectionNote()
              else
                Text(
                  '같은 Wi-Fi 연결이 필요합니다.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const ValueKey('kovaweb-open'),
              onPressed: uri == null
                  ? null
                  : () => (launcher ?? _openInBrowser)(uri),
              icon: const Icon(Icons.open_in_browser),
              label: const Text('kovaweb 열기'),
            ),
          ],
        ),
      ),
    );
  }
}
