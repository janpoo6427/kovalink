import 'package:kovalink/src/features/road_view/road_display_controller.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_pages.dart';
import 'package:kovalink/src/features/connect/auto_connect_panel.dart';
import 'package:kovalink/src/features/road_view/bev_drive_view.dart';
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/settings/kovaweb_tab.dart';
import 'package:kovalink/src/features/settings/vehicle_model_import.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/bev_feed.dart';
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
    this.bev,
    this.bevViewBuilder,
    super.key,
  });

  final GatewayController controller;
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

  /// Native bird's-eye view: replaces the road scene while its frames arrive.
  final BevFeed? bev;

  /// Test hook in place of [BevDriveView].
  final WidgetBuilder? bevViewBuilder;

  /// Capture/test hooks forwarded to [RoadViewScreen].
  final GpuSurfaceBuilder? gpuSurfaceBuilder;
  final GpuViewHost? gpuViewHost;
  final SceneDirector? director;

  @override
  State<KovaLinkHome> createState() => _KovaLinkHomeState();
}

class _KovaLinkHomeState extends State<KovaLinkHome> {
  final _roadMode = ValueNotifier(RoadViewMode.scene);
  late RoadDisplayController _display;
  @override
  void initState() {
    super.initState();
    _display = RoadDisplayController(widget.controller);
    widget.bev?.addListener(_bevChanged);
    _bevChanged();
  }

  bool _canPromptClosed = false;

  void _bevChanged() => _display.setOwnFeed(widget.bev?.showing ?? false);

  @override
  void didUpdateWidget(covariant KovaLinkHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      final selection = _display.manualShowroom;
      _display.dispose();
      _display = RoadDisplayController(widget.controller)
        ..selectShowroom(selection);
      _bevChanged();
    }
    if (oldWidget.bev != widget.bev) {
      oldWidget.bev?.removeListener(_bevChanged);
      widget.bev?.addListener(_bevChanged);
      _bevChanged();
    }
  }

  @override
  void dispose() {
    widget.bev?.removeListener(_bevChanged);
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
    bev: widget.bev,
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
    void openConnect() => KovaRoutes.open(context, _pages.connectPage());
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
              ValueListenableBuilder<RoadViewMode>(
                valueListenable: _roadMode,
                builder: (context, mode, _) => RoadViewModeButton(
                  key: const ValueKey("road-view-mode-button"),
                  mode: mode,
                  onPressed: () => _roadMode.value = RoadViewMode
                      .values[(mode.index + 1) % RoadViewMode.values.length],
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
                  onPressed: () => KovaRoutes.open(
                    context,
                    _pages.settingsPage(
                      widget.settings?.value.lastSettingsTab ?? SettingsTab.app,
                    ),
                  ),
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
    final bev = widget.bev;
    if (bev == null) return _ownRoadView(lowHeightRail: lowHeightRail);
    return AnimatedBuilder(
      animation: Listenable.merge([bev, _display, _roadMode]),
      builder: (context, _) {
        final shown =
            bev.showing &&
            _roadMode.value == RoadViewMode.scene &&
            !_display.showroom &&
            widget.controller.mode != GatewayMode.demo;
        // Asked while parked only: it takes minutes and both hands.
        final ask =
            bev.value.live &&
            bev.value.parked &&
            bev.value.canSet == false &&
            !_canPromptClosed;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (shown)
              KeyedSubtree(
                key: const ValueKey('bev-drive-view'),
                child:
                    widget.bevViewBuilder?.call(context) ??
                    const BevDriveView(),
              )
            else
              KeyedSubtree(
                key: const ValueKey('own-road-view'),
                child: _ownRoadView(lowHeightRail: lowHeightRail),
              ),
            if (widget.settings case final settings?
                when shown && settings.value.brightness < 1)
              _dimmer(settings.value.brightness),
            if (ask)
              Align(
                alignment: Alignment.bottomCenter,
                child: _CanSetupPrompt(
                  onStart: () =>
                      KovaRoutes.open(context, _pages.canSetupPage()),
                  onClose: () => setState(() => _canPromptClosed = true),
                ),
              ),
          ],
        );
      },
    );
  }

  static Widget _dimmer(double brightness) => IgnorePointer(
    child: ColoredBox(
      key: const ValueKey('road-dimmer'),
      color: Colors.black.withValues(alpha: (1 - brightness).clamp(0.0, 0.6)),
    ),
  );

  Widget _ownRoadView({bool lowHeightRail = false}) {
    final settings = widget.settings;
    if (settings == null) {
      return RoadViewScreen(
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
            if (value.brightness < 1) _dimmer(value.brightness),
          ],
        );
      },
    );
  }
}

/// First drive with a car whose CAN signals were not analysed yet.
class _CanSetupPrompt extends StatelessWidget {
  const _CanSetupPrompt({required this.onStart, required this.onClose});

  final VoidCallback onStart;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Material(
        key: const ValueKey('can-setup-prompt'),
        color: const Color(0xE6FFFFFF),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  '이 차의 CAN 신호를 아직 분석하지 않았어요. 3분이면 돼요.',
                  style: TextStyle(fontSize: 14, color: Color(0xFF1B2839)),
                ),
              ),
              TextButton(onPressed: onStart, child: const Text('분석')),
              IconButton(
                tooltip: '닫기',
                icon: const Icon(Icons.close_rounded),
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    ),
  );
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
