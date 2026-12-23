import 'dart:async';
import 'package:kovalink/src/services/bev_feed.dart';
import 'package:kovalink/src/services/web_rtc_road_stream.dart';
import 'package:kovalink/src/features/road_view/road_display_controller.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_pages.dart';
import 'package:kovalink/src/features/connect/auto_connect_panel.dart';
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/settings/kovaweb_tab.dart';
import 'package:kovalink/src/features/settings/vehicle_model_import.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';
import 'package:kovalink/src/widgets/glass_nav_button.dart';
import 'package:kovalink/src/widgets/while_shown_builder.dart';

/// The drive screen ([KovaRoutes.drive]), at the bottom of the route stack.
/// The footer switches the road mode, opens connection status, and pushes
/// settings (장치 연결 and 차량 모델 가져오기 live in settings).
/// System back here leaves the app.
class KovaLinkHome extends StatefulWidget {
  const KovaLinkHome({
    required this.controller,
    this.vehicleModel,
    this.settings,
    this.library,
    this.modelPicker = pickModelFileWithSystemPicker,
    this.gpuSurfaceBuilder,
    this.gpuViewHost,
    this.director,
    this.kovaParams,
    this.vehicleSupport,
    this.autoConnect,
    this.link,
    this.kovawebCookies,
    this.cameraEnabled = cameraPreviewEnabled,
    this.simulateDisplayModes = false,
    this.enableLegacyRoadForTesting = false,
    this.bevFeed,
    super.key,
  });

  final GatewayController controller;
  final bool cameraEnabled;
  final BevFeed? bevFeed;
  @visibleForTesting
  final bool enableLegacyRoadForTesting;

  /// For visual layout fixtures only. Cycles placeholder surfaces without
  /// fetching a stream; never enabled by application routes.
  @visibleForTesting
  final bool simulateDisplayModes;
  final ValueListenable<VehicleModelLoadResult>? vehicleModel;
  final SettingsController? settings;
  final VehicleModelLibrary? library;
  final ModelFilePicker modelPicker;

  /// kovapilot settings connection shown in the settings tab.
  final KovaParamsController? kovaParams;
  final ValueListenable<VehicleSupportSnapshot?>? vehicleSupport;

  /// 자동 연결; shown as a small chip on the road view.
  final AutoConnectController? autoConnect;

  /// Registered comma and its session (connect screen).
  final CommaLink? link;

  /// Whose kovaweb cookies the settings > kovapilot web view keeps.
  final KovawebCookieKeeper? kovawebCookies;

  /// Capture/test hooks forwarded to [RoadViewScreen].
  final GpuSurfaceBuilder? gpuSurfaceBuilder;
  final GpuViewHost? gpuViewHost;
  final SceneDirector? director;

  @override
  State<KovaLinkHome> createState() => _KovaLinkHomeState();
}

class _KovaLinkHomeState extends State<KovaLinkHome>
    with WidgetsBindingObserver {
  ValueListenable<TickerModeData>? _visibility;
  Object? _cameraSession;
  String? _cameraEndpoint;
  bool _foreground = true;
  late final BevFeed _bev;
  late final bool _ownsBev;
  bool _syncingBev = false;
  void _syncBev() {
    if (_syncingBev) return;
    _syncingBev = true;
    _bev.sync(
      gateway: widget.controller,
      link: widget.link,
      active:
          _foreground &&
          _visibility?.value.enabled != false &&
          _roadMode.value == RoadViewMode.scene &&
          !widget.enableLegacyRoadForTesting,
    );
    _syncingBev = false;
  }

  void _bevChanged() {
    _syncBev();
    if (mounted) setState(() {});
  }

  // Native video is opt-in for this screen session. No road entry, telemetry
  // recovery, settings update or foreground transition may start it.
  void _stopCamera() {
    if (_cameraEndpoint == null) return;
    _cameraEndpoint = null;
    _cameraSession = null;
    _roadMode.value = RoadViewMode.scene;
    unawaited(widget.controller.roadStream.disconnect());
  }

  void _streamChanged() {
    if (_cameraEndpoint == null) return;
    final stream = widget.controller.roadStream;
    if (stream.hasVideo) {
      // Only an explicit camera request owns this endpoint. Show its first
      // frame even though BEV is the normal road presentation.
      _roadMode.value = RoadViewMode.camera;
    } else if (stream.status == RoadStreamStatus.error ||
        stream.status == RoadStreamStatus.idle) {
      _cameraEndpoint = null;
      _cameraSession = null;
      _roadMode.value = RoadViewMode.scene;
    }
  }

  void _connectionChanged() {
    _syncBev();
    if (_cameraEndpoint == null) return;
    if (_cameraEndpoint !=
            widget.controller.cameraEndpointFor(link: widget.link) ||
        !identical(_cameraSession, widget.link?.session) ||
        widget.link?.session?.isClosed == true) {
      _stopCamera();
    }
  }

  void _visibilityChanged() {
    if (_visibility?.value.enabled == false) _stopCamera();
    _syncBev();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = TickerMode.getValuesNotifier(context);
    if (!identical(next, _visibility)) {
      _visibility?.removeListener(_visibilityChanged);
      _visibility = next..addListener(_visibilityChanged);
      _syncBev();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _stopCamera();
    _syncBev();
  }

  void _showroomChanged() {
    if (_display.showroom) _stopCamera();
  }

  void _toggleCamera() {
    if (_cameraEndpoint != null) {
      _stopCamera();
      return;
    }
    _startCamera();
  }

  void _startCamera() {
    if (!widget.cameraEnabled ||
        !_foreground ||
        _visibility?.value.enabled == false) {
      return;
    }
    final stream = widget.controller.roadStream;
    if (stream.cleanupBlocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(WebRtcRoadStream.cleanupMessage)),
      );
      return;
    }
    final endpoint = widget.controller.cameraEndpointFor(link: widget.link);
    if (endpoint == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "먼저 콤마를 와이파이 또는 등록된 VPN으로 연결해 주세요. 주행 정보가 없어도 카메라를 켤 수 있어요.",
          ),
        ),
      );
      return;
    }
    debugPrint('KovaLink camera: road.start');
    _cameraEndpoint = endpoint;
    _cameraSession = widget.link?.session;
    _display.selectShowroom(false);
    unawaited(
      widget.controller.roadStream.connect(
        signalingEndpoint: endpoint,
        session: widget.link?.sessionFor(endpoint),
      ),
    );
  }

  final _roadMode = ValueNotifier(RoadViewMode.scene);
  late RoadDisplayController _display;
  @override
  void initState() {
    super.initState();
    _ownsBev = widget.bevFeed == null;
    _bev = widget.bevFeed ?? BevFeed();
    _bev.addListener(_bevChanged);
    _roadMode.addListener(_syncBev);
    widget.controller.addListener(_syncBev);
    if (_ownsBev) unawaited(_bev.load());
    _display = RoadDisplayController(widget.controller, bev: _bev)
      ..addListener(_showroomChanged);
    widget.controller.status.addListener(_connectionChanged);
    widget.link?.addListener(_connectionChanged);
    widget.link?.settings.addListener(_connectionChanged);
    widget.controller.roadStream.addListener(_streamChanged);
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didUpdateWidget(covariant KovaLinkHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.cameraEnabled && oldWidget.cameraEnabled) _stopCamera();
    if (oldWidget.link != widget.link) {
      oldWidget.link?.removeListener(_connectionChanged);
      oldWidget.link?.settings.removeListener(_connectionChanged);
      widget.link?.addListener(_connectionChanged);
      widget.link?.settings.addListener(_connectionChanged);
      _stopCamera();
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncBev);
      widget.controller.addListener(_syncBev);
      oldWidget.controller.roadStream.removeListener(_streamChanged);
      widget.controller.roadStream.addListener(_streamChanged);
      _cameraEndpoint = null;
      _cameraSession = null;
      oldWidget.controller.status.removeListener(_connectionChanged);
      unawaited(oldWidget.controller.roadStream.disconnect());
      widget.controller.status.addListener(_connectionChanged);
      _roadMode.value = RoadViewMode.scene;
      final selection = _display.manualShowroom;
      _display.dispose();
      _display = RoadDisplayController(widget.controller, bev: _bev)
        ..selectShowroom(selection)
        ..addListener(_showroomChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncBev);
    _roadMode.removeListener(_syncBev);
    _bev.removeListener(_bevChanged);
    if (_ownsBev) _bev.dispose();
    widget.controller.roadStream.removeListener(_streamChanged);
    WidgetsBinding.instance.removeObserver(this);
    _visibility?.removeListener(_visibilityChanged);
    widget.controller.status.removeListener(_connectionChanged);
    widget.link?.removeListener(_connectionChanged);
    widget.link?.settings.removeListener(_connectionChanged);
    unawaited(widget.controller.roadStream.disconnect());
    _roadMode.dispose();
    _display.dispose();
    super.dispose();
  }

  KovaLinkPages get _pages => KovaLinkPages(
    controller: widget.controller,
    vehicleSupport: widget.vehicleSupport,
    vehicleModel: widget.vehicleModel,
    settings: widget.settings,
    library: widget.library,
    modelPicker: widget.modelPicker,
    kovaParams: widget.kovaParams,
    autoConnect: widget.autoConnect,
    link: widget.link,
    kovawebCookies: widget.kovawebCookies,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final media = MediaQuery.of(context);
      final available = Size(
        box.maxWidth - media.padding.horizontal,
        box.maxHeight - media.padding.vertical,
      );
      final cap = homeTextScaleCap(available);
      return MediaQuery(
        data: media.copyWith(
          textScaler: media.textScaler.clamp(maxScaleFactor: cap),
        ),
        child: Builder(builder: _buildHome),
      );
    },
  );

  Widget _buildHome(BuildContext context) {
    _display.refresh();
    void openConnect() {
      _stopCamera();
      KovaRoutes.open(context, _pages.connectPage());
    }

    // Give the actions their own measured row. It cannot paint or receive
    // taps over the vehicle summary or navigation, even with large text.
    final actions = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 480;
          final toggle = AnimatedBuilder(
            animation: _display,
            builder: (context, _) => RoadDisplayButton(controller: _display),
          );
          return Row(
            key: const ValueKey('home-action-row'),
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              if (widget.cameraEnabled || widget.simulateDisplayModes)
                ValueListenableBuilder<RoadViewMode>(
                  valueListenable: _roadMode,
                  builder: (context, mode, _) => RoadViewModeButton(
                    key: const ValueKey("road-view-mode-button"),
                    tooltip: widget.simulateDisplayModes
                        ? null
                        : mode == RoadViewMode.camera
                        ? "로드뷰로 돌아가기"
                        : "카메라 보기 또는 연결 취소",
                    mode: mode,
                    onPressed: widget.simulateDisplayModes
                        ? () {
                            _roadMode.value =
                                RoadViewMode.values[(mode.index + 1) %
                                    RoadViewMode.values.length];
                          }
                        : _toggleCamera,
                  ),
                ),
              const SizedBox(width: 6),
              if (compact) Expanded(child: toggle) else toggle,
              const SizedBox(width: 6),
              if (widget.autoConnect case final auto?) ...[
                if (compact)
                  AutoConnectStatusChip(
                    controller: auto,
                    onTap: openConnect,
                    compact: true,
                  )
                else
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: AutoConnectStatusChip(
                        controller: auto,
                        onTap: openConnect,
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
              ] else if (!compact)
                const Spacer(),
              SizedBox(
                width: 48,
                height: 48,
                child: GlassNavButton(
                  flat: true,
                  tooltip: '설정',
                  icon: Icons.settings_outlined,
                  onPressed: () {
                    _stopCamera();
                    KovaRoutes.open(
                      context,
                      _pages.settingsPage(
                        widget.settings?.value.lastSettingsTab ??
                            SettingsTab.app,
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
    return Scaffold(
      backgroundColor: const Color(0xFFE7EDF1),
      body: SafeArea(
        child: WhileShownBuilder(
          listenable: widget.controller,
          builder: (context, _) => LayoutBuilder(
            builder: (context, box) {
              final low =
                  box.maxWidth > box.maxHeight &&
                  box.maxHeight < 520 &&
                  (widget.controller.mode == GatewayMode.live ||
                      widget.controller.mode == GatewayMode.demo);
              if (!low) {
                return Column(
                  children: [
                    Expanded(child: _roadView()),
                    actions,
                  ],
                );
              }
              return Stack(
                fit: StackFit.expand,
                children: [
                  _roadView(lowHeightRail: true),
                  Positioned(left: 0, bottom: 0, width: 374, child: actions),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _roadView({bool lowHeightRail = false}) {
    final road = _scene(lowHeightRail: lowHeightRail);
    final stream = widget.controller.roadStream;
    return Stack(
      fit: StackFit.expand,
      children: [
        road,
        ValueListenableBuilder<RoadViewMode>(
          valueListenable: _roadMode,
          builder: (context, mode, _) =>
              mode == RoadViewMode.scene && !widget.enableLegacyRoadForTesting
              ? Align(
                  alignment: Alignment.topCenter,
                  child: IgnorePointer(
                    child: Chip(
                      key: const ValueKey('native-bev-status'),
                      label: Text(_bev.message),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        AnimatedBuilder(
          animation: stream,
          builder: (context, _) {
            final message = switch (stream.status) {
              RoadStreamStatus.connecting => '카메라 연결 중',
              RoadStreamStatus.error => stream.errorMessage,
              _ => null,
            };
            return message == null
                ? const SizedBox.shrink()
                : Align(
                    alignment: Alignment.topCenter,
                    child: IgnorePointer(child: Chip(label: Text(message))),
                  );
          },
        ),
      ],
    );
  }

  Widget _scene({bool lowHeightRail = false}) {
    final settings = widget.settings;
    if (settings == null) {
      return RoadViewScreen(
        bevFeed: _bev,
        enableLegacyRoadForTesting: widget.enableLegacyRoadForTesting,
        bottomControlsReserved: true,
        modeController: _roadMode,
        displayController: _display,
        lowHeightRail: lowHeightRail,
        vehicleSupport: widget.vehicleSupport,
        controller: widget.controller,
        kovaParams: widget.kovaParams,
        vehicleModel: widget.vehicleModel,
        gpuSurfaceBuilder: widget.gpuSurfaceBuilder,
        gpuViewHost: widget.gpuViewHost,
        director: widget.director,
      );
    }
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        final value = settings.value;
        return Stack(
          fit: StackFit.expand,
          children: [
            RoadViewScreen(
              bevFeed: _bev,
              enableLegacyRoadForTesting: widget.enableLegacyRoadForTesting,
              bottomControlsReserved: true,
              modeController: _roadMode,
              displayController: _display,
              lowHeightRail: lowHeightRail,
              vehicleSupport: widget.vehicleSupport,
              controller: widget.controller,
              kovaParams: widget.kovaParams,
              vehicleModel: widget.vehicleModel,
              viewpoint: value.viewpoint,
              theme: value.sceneTheme,
              layers: value.layers,
              speedUnit: value.speedUnit,
              showHud: value.showHud,
              showNavigation: value.showNavigation,
              nativeVehicleOverlay: value.nativeVehicleOverlay,
              renderQuality: value.renderQuality,
              gpuSurfaceBuilder: widget.gpuSurfaceBuilder,
              gpuViewHost: widget.gpuViewHost,
              director: widget.director,
            ),
            if (value.brightness < 1)
              IgnorePointer(
                child: ColoredBox(
                  key: const ValueKey('road-dimmer'),
                  color: Colors.black.withValues(
                    alpha: (1 - value.brightness).clamp(0.0, 0.6),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Available-space enlargement limit. Never reduces a normal-size setting;
/// compact scenes reserve room for all controls and complete guidance.
double homeTextScaleCap(Size available) {
  if (available.width > available.height &&
      available.height < 340 &&
      available.width <= 680) {
    return 1.5;
  }
  if (available.width <= 360 || available.height < 400) return 1.75;
  return 2.0;
}
