import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Installed app metadata, independent of the connected vehicle and releases.
class AppVersionFooter extends StatefulWidget {
  const AppVersionFooter({super.key});

  @override
  State<AppVersionFooter> createState() => _AppVersionFooterState();
}

class _AppVersionFooterState extends State<AppVersionFooter> {
  late final Future<PackageInfo> _info = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: FutureBuilder<PackageInfo>(
      future: _info,
      builder: (context, snapshot) {
        final info = snapshot.data;
        final version = info?.version.trim() ?? '';
        final build = info?.buildNumber.trim() ?? '';
        final label = snapshot.connectionState != ConnectionState.done
            ? '앱 버전 확인 중…'
            : snapshot.hasError || version.isEmpty
            ? '앱 버전을 확인할 수 없습니다'
            : 'KovaLink $version${build.isEmpty ? '' : ' · 빌드 $build'}';
        return Text(
          label,
          key: const ValueKey('app-version-footer'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        );
      },
    ),
  );
}
