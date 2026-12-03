import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/app/kovalink_pages.dart';
import 'package:kovalink/src/features/connect/auto_connect_panel.dart';
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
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
/// Its one button pushes the settings route (장치 연결 and 차량 모델
/// 가져오기 live in settings); the 자동 연결 chip pushes the connect route.
/// System back here leaves the app.
class KovaLinkHome extends StatelessWidget {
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

  /// Capture/test hooks forwarded to [RoadViewScreen].
  final GpuSurfaceBuilder? gpuSurfaceBuilder;
  final GpuViewHost? gpuViewHost;
  final SceneDirector? director;

  KovaLinkPages get _pages => KovaLinkPages(
    controller: controller,
    vehicleSupport: vehicleSupport,
    vehicleModel: vehicleModel,
    settings: settings,
    library: library,
    modelPicker: modelPicker,
    kovaParams: kovaParams,
    autoConnect: autoConnect,
    link: link,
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
    void openConnect() => KovaRoutes.open(context, _pages.connectPage());
    // Give the actions their own measured row. It cannot paint or receive
    // taps over the vehicle summary or navigation, even with large text.
    final actions = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Row(
        key: const ValueKey('home-action-row'),
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (autoConnect case final auto?) ...[
            Flexible(
              child: AutoConnectStatusChip(
                controller: auto,
                onTap: openConnect,
              ),
            ),
            const SizedBox(width: 8),
          ],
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
                  settings?.value.lastSettingsTab ?? SettingsTab.app,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: const Color(0xFFE7EDF1),
      body: SafeArea(
        child: WhileShownBuilder(
          listenable: controller,
          builder: (context, _) => LayoutBuilder(
            builder: (context, box) {
              final low =
                  box.maxWidth <= 680 &&
                  box.maxWidth > box.maxHeight &&
                  box.maxHeight < 340 &&
                  (controller.mode == GatewayMode.demo ||
                      controller.mode == GatewayMode.live) &&
                  controller.scene.speedMps > 0;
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
                  Positioned(left: 0, bottom: 0, width: 282, child: actions),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _roadView({bool lowHeightRail = false}) {
    final settings = this.settings;
    if (settings == null) {
      return RoadViewScreen(
        bottomControlsReserved: true,
        lowHeightRail: lowHeightRail,
        vehicleSupport: vehicleSupport,
        controller: controller,
        kovaParams: kovaParams,
        vehicleModel: vehicleModel,
        gpuSurfaceBuilder: gpuSurfaceBuilder,
        gpuViewHost: gpuViewHost,
        director: director,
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
              lowHeightRail: lowHeightRail,
              vehicleSupport: vehicleSupport,
              controller: controller,
              kovaParams: kovaParams,
              vehicleModel: vehicleModel,
              viewpoint: value.viewpoint,
              theme: value.sceneTheme,
              layers: value.layers,
              speedUnit: value.speedUnit,
              showHud: value.showHud,
              nativeVehicleOverlay: value.nativeVehicleOverlay,
              renderQuality: value.renderQuality,
              gpuSurfaceBuilder: gpuSurfaceBuilder,
              gpuViewHost: gpuViewHost,
              director: director,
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
