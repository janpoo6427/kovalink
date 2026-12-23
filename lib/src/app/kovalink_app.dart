import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kovalink_home.dart';
import 'package:kovalink/src/app/kova_theme.dart';
import 'package:kovalink/src/app/kovalink_pages.dart';
import 'package:kovalink/src/app/screen_awake.dart';
import 'package:kovalink/src/features/settings/kovaweb_tab.dart';
import 'package:kovalink/src/features/settings/vehicle_model_import.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/network/comma_advert_source.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/services/app_auto_connect_target.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/bev_feed.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/services/vehicle_support_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh_loader.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';
import 'package:path_provider/path_provider.dart';

class KovaLinkApp extends StatefulWidget {
  const KovaLinkApp({
    super.key,
    this.vehicleBundle,
    this.settingsStore,
    this.storageRoot,
    this.modelPicker = pickModelFileWithSystemPicker,
    this.autoConnectBuilder,
    this.navigatorObservers = const [],
    this.tokenStore,
    this.vehicleSupportStore,
  });

  /// Asset bundle for the vehicle model pack; null uses rootBundle.
  final AssetBundle? vehicleBundle;

  /// Settings persistence; null = JSON file in the app support directory.
  final SettingsStore? settingsStore;

  /// App-private storage root for settings and imported model packs.
  final Future<Directory> Function()? storageRoot;
  final ModelFilePicker modelPicker;

  /// Builds the 자동 연결 controller. Null uses the real network search,
  /// except under `flutter test` (FLUTTER_TEST), where no real interface is
  /// listed or scanned unless a test passes its own builder.
  final AutoConnectController Function(
    AutoConnectTarget target,
    SettingsController settings,
  )?
  autoConnectBuilder;

  /// Extra observers on the app navigator (tests).
  final List<NavigatorObserver> navigatorObservers;

  /// Where comma tokens are kept; null = the phone's secure storage, or an
  /// in-memory store under `flutter test`.
  final CommaTokenStore? tokenStore;

  /// Sanitized support cache; tests default to memory (no path plugin).
  final VehicleSupportStore? vehicleSupportStore;

  static bool get _underFlutterTest =>
      Platform.environment.containsKey('FLUTTER_TEST');

  static const accentColor = KovaTheme.accent;

  /// Unified paper theme. The argument remains for older capture/test callers;
  /// saved dark/system preferences no longer change the application palette.
  static ThemeData theme(Brightness brightness) => KovaTheme.light();

  @override
  State<KovaLinkApp> createState() => _KovaLinkAppState();
}

class _KovaLinkAppState extends State<KovaLinkApp> with WidgetsBindingObserver {
  late final GatewayController controller;
  late final SettingsController settings;
  late final VehicleModelLibrary library;
  AutoConnectController? autoConnect;
  TelemetryWatch? _telemetryWatch;
  // kovapilot settings over HTTP. Opened by 자동 연결 once the comma answers,
  // or when the user taps 연결 in the kovapilot tab; a comma on Wi-Fi goes
  // through the registered comma's session.
  late final KovaParamsController kovaParams;
  late final CommaLink link;
  // kovalink_webtab_1217: whose kovaweb login cookies the settings >
  // kovapilot web view keeps - kovalink_webtab_fix4: each comma's in its own
  // WebView profile; removing that comma's registration clears it.
  late final KovawebCookieKeeper kovawebCookies;
  late final VehicleSupportController vehicleSupport;
  final bev = BevFeed();
  late final VehicleSupportBinding _vehicleSupportBinding;
  final vehicleModel = ValueNotifier<VehicleModelLoadResult>(
    VehicleModelLoadResult.bundledDefault,
  );
  String? _loadedModelId;
  bool _modelLoaded = false;
  late final KovaLinkPages _pages;
  final _screenAwake = ScreenAwake();
  final _navigatorKey = GlobalKey<NavigatorState>();
  bool _wasBackgrounded = false;

  @override
  void initState() {
    super.initState();
    final storageRoot = widget.storageRoot ?? getApplicationSupportDirectory;
    library = VehicleModelLibrary(
      storageRoot: storageRoot,
      bundle: widget.vehicleBundle,
    );
    settings = SettingsController(
      store: widget.settingsStore ?? FileSettingsStore(storageRoot),
    )..addListener(_applySettings);
    link = CommaLink(
      settings: settings,
      tokens:
          widget.tokenStore ??
          (KovaLinkApp._underFlutterTest
              ? MemoryCommaTokenStore()
              : SecureCommaTokenStore()),
    );
    // kovalink_review_fixes (L1): the app reads device settings only (they
    // are changed on kovaweb), even from an older gateway that says readWrite.
    kovaParams = KovaParamsController(
      sessionFor: link.sessionFor,
      readOnly: true,
      // kova_gwlight_1222: re-read only while a settings screen is open
      pollWhileWatchedOnly: true,
    );
    kovawebCookies = KovawebCookieKeeper(
      settings: settings,
      stores: defaultKovawebStores(),
    )..watch();
    controller = GatewayController();
    vehicleSupport = VehicleSupportController(
      store:
          widget.vehicleSupportStore ??
          (KovaLinkApp._underFlutterTest
              ? MemoryVehicleSupportStore()
              : FileVehicleSupportStore(storageRoot)),
    );
    _vehicleSupportBinding = VehicleSupportBinding(
      cache: vehicleSupport,
      params: kovaParams,
      gateway: controller,
      settings: settings,
      link: link,
    );
    final target = AppAutoConnectTarget(
      controller: controller,
      settings: settings,
      kovaParams: kovaParams,
      link: link,
    );
    autoConnect =
        widget.autoConnectBuilder?.call(target, settings) ??
        (KovaLinkApp._underFlutterTest
            ? null
            : AutoConnectController(
                target: target,
                // The registered comma's last address first, then the last
                // device; only kovapilot's own port is probed. No fixed name
                // is tried: the comma is found on the network or by IP.
                lastEndpoint: () =>
                    settings.value.registeredComma?.endpoints.origin ??
                    settings.value.lastDeviceEndpoint,
                // Then the comma's VPN IP, tried only while this phone is on
                // the tailnet (Wi-Fi first, so at home it stays on Wi-Fi).
                knownEndpoints: () => [
                  ?settings.value.registeredComma?.vpnEndpoint,
                  for (final c in settings.value.registeredCommas) ...[
                    c.endpoints.origin,
                    ?c.vpnEndpoint,
                  ],
                ],
                canAttach: link.canAttach,
                canSelect: link.canSelect,
                cancelPending: target.cancelPending,
                adverts: BonsoirCommaAdvertSource(),
              ));
    link.addListener(_handleClearedSession);
    if (autoConnect case final auto?) {
      _telemetryWatch = TelemetryWatch(
        controller: controller,
        autoConnect: auto,
      );
    }
    _pages = KovaLinkPages(
      controller: controller,
      vehicleSupport: vehicleSupport,
      vehicleModel: vehicleModel,
      settings: settings,
      library: library,
      modelPicker: widget.modelPicker,
      kovaParams: kovaParams,
      autoConnect: autoConnect,
      link: link,
      kovawebCookies: kovawebCookies,
      bev: bev,
      drive: (context) => KovaLinkHome(
        controller: controller,
        vehicleSupport: vehicleSupport,
        vehicleModel: vehicleModel,
        settings: settings,
        library: library,
        modelPicker: widget.modelPicker,
        kovaParams: kovaParams,
        autoConnect: autoConnect,
        link: link,
        kovawebCookies: kovawebCookies,
        bev: bev,
      ),
    );
    unawaited(bev.load());
    controller.addListener(_guideBev);
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _screenAwake.setForeground(
      lifecycle == null || lifecycle == AppLifecycleState.resumed,
    );
    _loadVehicleModel();
    // Load registration before exposing an offline snapshot from disk.
    settings.load().then((_) {
      if (mounted) vehicleSupport.load();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _screenAwake.setForeground(state == AppLifecycleState.resumed);
    switch (state) {
      case AppLifecycleState.resumed:
        autoConnect?.setForeground(true);
        if (_wasBackgrounded) {
          _wasBackgrounded = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted ||
                WidgetsBinding.instance.lifecycleState !=
                    AppLifecycleState.resumed) {
              return;
            }
            _navigatorKey.currentState?.popUntil((route) => route.isFirst);
          });
        }
      case AppLifecycleState.paused ||
          AppLifecycleState.hidden ||
          AppLifecycleState.detached:
        _wasBackgrounded = true;
        autoConnect?.setForeground(false);
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _handleClearedSession() {
    final auto = autoConnect;
    if (link.session != null ||
        auto == null ||
        auto.device?.secure != true ||
        auto.attaching) {
      return;
    }
    auto.sessionCleared();
    kovaParams.disconnect();
    if (controller.mode == GatewayMode.live) controller.disconnect();
    unawaited(controller.roadStream.disconnect());
  }

  /// The comma's navigation guidance for the bird's-eye view.
  void _guideBev() => bev.setGuide(
    controller.mode == GatewayMode.live &&
            settings.value.birdsEyeView &&
            settings.value.showNavigation
        ? bevGuide(controller.scene)
        : null,
  );

  /// Keeps the demo, model and theme in sync with saved settings. A live
  /// or connecting gateway session is never interrupted by the demo switch.
  void _applySettings() {
    final value = settings.value;
    _screenAwake.setKeepSettingsOn(value.keepSettingsScreenOn);
    bev.configure(enabled: value.birdsEyeView, recognize: value.birdsEyeVision);
    _guideBev();
    final idle =
        controller.mode != GatewayMode.live &&
        controller.mode != GatewayMode.connecting;
    if (idle) {
      if (value.demoMode &&
          (controller.mode != GatewayMode.demo ||
              controller.demoRoute != value.demoRoute)) {
        controller.startDemo(route: value.demoRoute);
      } else if (!value.demoMode && controller.mode == GatewayMode.demo) {
        controller.stopDemo();
      }
    }
    if (!_modelLoaded || value.vehicleModelId != _loadedModelId) {
      _loadVehicleModel();
    }
    if (settings.loaded) autoConnect?.setEnabled(value.autoConnect);
    setState(() {});
  }

  Future<void> _loadVehicleModel() async {
    final id = settings.value.vehicleModelId;
    _loadedModelId = id;
    _modelLoaded = true;
    final result = await library.load(id);
    if (!mounted || _loadedModelId != id) return;
    vehicleModel.value = result;
    // The road renderer draws the pack's own mesh once it is read.
    final load = await VehicleMeshLoader.load(
      result.glbAssetPath,
      result.manifest,
      bundle: widget.vehicleBundle,
    );
    if (!mounted || _loadedModelId != id) return;
    vehicleModel.value = result.withMesh(load.mesh, load.warnings);
  }

  @override
  void dispose() {
    _screenAwake.setForeground(false);
    WidgetsBinding.instance.removeObserver(this);
    link.removeListener(_handleClearedSession);
    kovawebCookies.dispose();
    _telemetryWatch?.dispose();
    autoConnect?.dispose();
    settings.removeListener(_applySettings);
    controller.removeListener(_guideBev);
    _vehicleSupportBinding.dispose();
    vehicleSupport.dispose();
    bev.dispose();
    controller.dispose();
    kovaParams.dispose();
    link.dispose();
    settings.dispose();
    vehicleModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KovaLink',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light,
      theme: KovaTheme.light(),
      // Every full-screen page is a route (see KovaRoutes): system back
      // goes back to the drive screen, and only there leaves the app.
      onGenerateRoute: _pages.onGenerateRoute,
      navigatorObservers: [_screenAwake, ...widget.navigatorObservers],
    );
  }
}
