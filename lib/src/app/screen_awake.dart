import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kovalink/src/app/kova_routes.dart';

/// Keep the display awake only for the foreground page that owns the policy.
class ScreenAwake extends NavigatorObserver {
  static const channel = MethodChannel('io.kova.kovalink/screen_awake');
  String? _page;
  bool _enabled = false;
  bool _foreground = false;
  bool _keepSettingsOn = false;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    if (topRoute is! PageRoute<dynamic>) return;
    _page = topRoute.settings.name;
    _sync();
  }

  void setForeground(bool foreground) {
    _foreground = foreground;
    _sync();
  }

  void setKeepSettingsOn(bool enabled) {
    _keepSettingsOn = enabled;
    _sync();
  }

  void _sync() {
    final enabled =
        _foreground &&
        (_page == KovaRoutes.drive ||
            // Followed by eye for minutes with both hands on the car.
            _page == KovaRoutes.canSetup ||
            (_keepSettingsOn && (_page?.startsWith('/settings/') ?? false)));
    if (_enabled == enabled) return;
    _enabled = enabled;
    _apply(enabled);
  }

  Future<void> _apply(bool enabled) async {
    try {
      await channel.invokeMethod<void>('set', enabled);
    } on MissingPluginException {
      // Desktop hosts do not provide a phone display policy.
    } on PlatformException catch (error) {
      debugPrint('Unable to set screen awake: ${error.code}');
    }
  }
}
