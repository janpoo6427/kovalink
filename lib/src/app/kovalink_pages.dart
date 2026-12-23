import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/features/can_setup/can_setup_screen.dart';
import 'package:kovalink/src/features/connect/connect_screen.dart';
import 'package:kovalink/src/features/kovapilot_git/kovapilot_version_screen.dart';
import 'package:kovalink/src/features/settings/renderer_diagnostics_card.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/features/settings/kovaweb_tab.dart';
import 'package:kovalink/src/features/settings/vehicle_model_import.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/bev_feed.dart';
import 'package:kovalink/src/services/can_setup_client.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';

/// Builds every [KovaRoutes] route from the app's shared objects. The app
/// uses it as `onGenerateRoute` (so the initial route and deep links work)
/// and the drive screen pushes the same routes from its buttons, so the
/// drive screen also works inside a plain MaterialApp (tests, captures).
@immutable
class KovaLinkPages {
  const KovaLinkPages({
    required this.controller,
    this.vehicleModel,
    this.vehicleSupport,
    this.settings,
    this.library,
    this.modelPicker = pickModelFileWithSystemPicker,
    this.kovaParams,
    this.autoConnect,
    this.link,
    this.kovawebCookies,
    this.bev,
    this.drive,
  });

  final GatewayController controller;
  final ValueListenable<VehicleSupportSnapshot?>? vehicleSupport;
  final ValueListenable<VehicleModelLoadResult>? vehicleModel;
  final SettingsController? settings;
  final VehicleModelLibrary? library;
  final ModelFilePicker modelPicker;
  final KovaParamsController? kovaParams;
  final AutoConnectController? autoConnect;

  /// Registered comma and its session (connect screen, registration).
  final CommaLink? link;

  /// Whose kovaweb cookies the settings > kovapilot web view keeps.
  final KovawebCookieKeeper? kovawebCookies;

  /// Native bird's-eye view; null or unavailable in builds without it.
  final BevFeed? bev;

  /// The drive screen for [KovaRoutes.drive]; only the app sets it.
  final WidgetBuilder? drive;

  static String settingsRoute(SettingsTab tab) => switch (tab) {
    SettingsTab.install => KovaRoutes.settingsInstall,
    SettingsTab.app => KovaRoutes.settingsApp,
    SettingsTab.session => KovaRoutes.settingsKovapilot,
    SettingsTab.kovapilot => KovaRoutes.settingsKovapilot,
  };

  static SettingsTab? _tabOf(String? name) => switch (name) {
    KovaRoutes.settingsInstall => SettingsTab.install,
    KovaRoutes.settingsApp => SettingsTab.app,
    KovaRoutes.settingsSession => SettingsTab.kovapilot,
    KovaRoutes.settingsKovapilot => SettingsTab.kovapilot,
    _ => null,
  };

  Route<void>? onGenerateRoute(RouteSettings route) => this.route(route.name);

  /// The route called [name], or null for an unknown name. [instant] shows
  /// it without the slide-in (settings tabs).
  Route<void>? route(String? name, {bool instant = false}) {
    if (_tabOf(name) case final tab?) {
      return settingsPage(tab, instant: instant);
    }
    return switch (name) {
      KovaRoutes.drive => switch (drive) {
        final drive? => KovaPageRoute(name: KovaRoutes.drive, builder: drive),
        null => null,
      },
      KovaRoutes.connect => connectPage(),
      KovaRoutes.canSetup => canSetupPage(),
      KovaRoutes.diagnostics => RendererDiagnosticsPage.route(),
      KovaRoutes.kovapilotVersion => KovapilotVersionScreen.route(
        endpoint: kovaParams?.endpoint ?? settings?.value.settingsEndpoint,
        sessionFor: link?.sessionFor ?? kovaParams?.sessionFor,
      ),
      _ => null,
    };
  }

  /// 장치 연결. Opened from the vehicle settings header ([fromSettings], back
  /// returns to settings) or from the 자동 연결 chip on the drive screen.
  Route<void> connectPage({bool fromSettings = false}) => KovaPageRoute(
    name: KovaRoutes.connect,
    builder: (context) => KovaPage(
      title: "장치 연결",
      backTooltip: fromSettings
          ? KovaRoutes.backToSettings
          : KovaRoutes.backToDrive,
      child: ConnectScreen(
        controller: controller,
        settings: settings,
        autoConnect: autoConnect,
        link: link,
      ),
    ),
  );

  /// Where the comma may be: the bird's-eye feed, the live connection, then
  /// the addresses the app remembers.
  Iterable<String> _commaHosts() => {
    ?bev?.value.peer,
    for (final url in [
      controller.connectedEndpoint,
      settings?.value.lastDeviceEndpoint,
      ...?settings?.value.registeredCommas.map((c) => c.endpoints.origin),
    ])
      if (url != null) ?Uri.tryParse(url)?.host,
  }.where((host) => host.isNotEmpty);

  /// 차량 CAN 신호 설정: once per car, for the bird's-eye view.
  Route<void> canSetupPage({bool fromSettings = false}) => KovaPageRoute(
    name: KovaRoutes.canSetup,
    builder: (context) => KovaPage(
      title: '차량 CAN 신호 설정',
      backTooltip: fromSettings
          ? KovaRoutes.backToSettings
          : KovaRoutes.backToDrive,
      child: _CanSetupHost(hosts: _commaHosts),
    ),
  );

  Route<void> settingsPage(SettingsTab tab, {bool instant = false}) =>
      KovaPageRoute(
        name: settingsRoute(tab),
        instant: instant,
        // kovalink_mockup_1217 (승인 시안 01): the settings screen draws its
        // own way back (a detail screen's header, the bottom bar's 로드뷰),
        // so no page header on top.
        builder: (context) => Scaffold(
          body: SafeArea(
            bottom: false,
            child: SettingsScreen(
              controller: controller,
              vehicleModel: vehicleModel,
              vehicleSupport: vehicleSupport,
              settings: settings,
              library: library,
              modelPicker: modelPicker,
              kovaParams: kovaParams,
              initialTab: tab,
              link: link,
              autoConnect: autoConnect,
              kovawebCookies: kovawebCookies,
              bev: bev,
              onOpenCanSetup: () =>
                  KovaRoutes.open(context, canSetupPage(fromSettings: true)),
              onOpenConnect: () =>
                  KovaRoutes.open(context, connectPage(fromSettings: true)),
              onOpenRoadView: () =>
                  Navigator.of(context).popUntil((route) => route.isFirst),
              // Tabs replace each other; back from 콤마 설정 웹 or 설치 안내
              // replaces it with the 앱 tab (the summary), then the drive.
              onTabSelected: (next) => KovaRoutes.replace(
                context,
                settingsPage(next, instant: true),
              ),
            ),
          ),
        ),
      );
}

/// Makes the page's one UDP client; the screen starts and disposes it.
class _CanSetupHost extends StatefulWidget {
  const _CanSetupHost({required this.hosts});

  final Iterable<String> Function() hosts;

  @override
  State<_CanSetupHost> createState() => _CanSetupHostState();
}

class _CanSetupHostState extends State<_CanSetupHost> {
  late final _client = CanSetupClient(hosts: widget.hosts);

  @override
  Widget build(BuildContext context) => CanSetupScreen(client: _client);
}
