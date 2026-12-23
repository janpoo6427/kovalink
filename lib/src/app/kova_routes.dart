// Every screen that replaces the whole screen is a route on the app's one
// Navigator, so the system back (Android back button and Android 13+
// predictive back gesture, iOS edge swipe) walks back through what the user
// opened. Only the drive screen at the bottom of the stack leaves the app.
//
//   /                          drive screen (always at the bottom)
//   /connect                   장치 연결 (from settings, its bottom bar 연결, or the 자동 연결 chip)  pushed
//   /connect/register          콤마 등록 (from 장치 연결)     pushed
//   /settings/app              설정, 앱 탭 = 요약 (시안 01)      pushed
//                              (더 많은 앱 설정 is a screen inside this route)
//   /settings/session          legacy alias for /settings/kovapilot
//   /settings/kovapilot        콤마 설정 웹 (요약's 콤마 설정 웹 열기)  replaces the tab shown
//   /settings/install          설치 안내 (요약's link)           replaces the tab shown
//   /settings/app/diagnostics  진단 (요약's link, 더 많은 앱 설정)  pushed
//   /settings/app/can-setup    차량 CAN 신호 설정 (더 많은 앱 설정, drive screen banner)  pushed
//   /settings/kovapilot/version  kovapilot 버전 (from the kovapilot tab)  pushed
//
// kovalink_mockup_1217 (janpoo 12/17 21:50, 승인 시안): settings tabs still
// replace each other, but back from 콤마 설정 웹, 설치 안내 or 더 많은 앱 설정
// comes to the summary first; back from the summary (or its bottom bar
// 로드뷰) is the drive screen. Dialogs and bottom sheets stay what they
// are (their own popup routes, closed by back first).
import 'package:flutter/material.dart';

abstract final class KovaRoutes {
  static const drive = Navigator.defaultRouteName;
  static const connect = '/connect';
  static const settingsApp = '/settings/app';
  static const settingsInstall = '/settings/install';
  static const settingsSession = '/settings/session';
  static const settingsKovapilot = '/settings/kovapilot';
  static const diagnostics = '/settings/app/diagnostics';
  static const canSetup = '/settings/app/can-setup';
  static const kovapilotInfo = '/settings/kovapilot/info';
  static const kovapilotVersion = '/settings/kovapilot/version';

  /// Back button tooltip on pages opened from the drive screen.
  static const backToDrive = '주행 화면으로 돌아가기';

  /// Back button tooltip on pages opened from settings.
  static const backToSettings = '설정으로 돌아가기';

  /// Pushes [route] unless the screen asking is no longer on top (a
  /// second tap while the first page is already sliding in).
  static Future<T?>? open<T>(BuildContext context, Route<T> route) {
    if (ModalRoute.of(context)?.isCurrent == false) return null;
    return Navigator.of(context).push(route);
  }

  /// Replaces the current page with [route] (settings tabs), with the same
  /// guard as [open].
  static Future<T?>? replace<T>(BuildContext context, Route<T> route) {
    if (ModalRoute.of(context)?.isCurrent == false) return null;
    return Navigator.of(context).pushReplacement(route);
  }
}

/// Platform page route (predictive back on Android, edge swipe on iOS)
/// carrying its [KovaRoutes] name.
class KovaPageRoute<T> extends MaterialPageRoute<T> {
  KovaPageRoute({
    required String name,
    required super.builder,
    this.instant = false,
  }) : super(settings: RouteSettings(name: name));

  /// Shows up at once instead of sliding in: one settings tab replacing
  /// another. Going back still animates, and the back gestures still work.
  final bool instant;

  @override
  Duration get transitionDuration =>
      instant ? Duration.zero : super.transitionDuration;
}

/// A full-screen page above the drive screen: [child] (usually a
/// ReadableListView, which leaves room on top) under the floating back
/// button in the top left corner.
class KovaPage extends StatelessWidget {
  const KovaPage({
    required this.child,
    required this.title,
    this.subtitle,
    this.backTooltip = KovaRoutes.backToDrive,
    super.key,
  });

  final Widget child;
  final String title;
  final String? subtitle;
  final String backTooltip;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Material(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: subtitle == null ? 56 : 72,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: backTooltip,
                        icon: const BackButtonIcon(),
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              if (subtitle != null)
                                Text(
                                  subtitle!,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}
