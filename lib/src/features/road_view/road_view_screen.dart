import 'fresh_road/fresh_live_adapter.dart';
import 'fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/rendered_vehicle_bounds.dart';
import 'package:kovalink/src/features/road_view/scene3d/viewport_fit.dart';
import 'package:kovalink/src/services/vehicle_support_controller.dart';
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'package:kovalink/src/models/vehicle_model_manifest.dart';
import 'package:kovalink/src/features/road_view/hud/vehicle_lane_guidance.dart';
import 'package:kovalink/src/features/road_view/park_vehicle_features.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/hud/nav_cards.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/renderer_diagnostics.dart';
import 'package:kovalink/src/features/road_view/road_scene_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_markers.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/gpu_scene/scene_look.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/services/web_rtc_road_stream.dart';
import 'package:kovalink/src/widgets/liquid_glass.dart';
import 'package:kovalink/src/widgets/while_shown_builder.dart';
import 'package:thermion_flutter/thermion_flutter.dart' hide Material;
import 'package:vector_math/vector_math_64.dart' as vector;

import 'package:kovalink/src/features/road_view/road_display_controller.dart';

enum RoadViewMode { scene, camera, overlay }

class RoadViewScreen extends StatefulWidget {
  const RoadViewScreen({
    required this.controller,
    this.vehicleModel,
    this.kovaParams,
    this.vehicleSupport,
    this.viewpoint = SceneViewpoint.chase,
    this.theme = SceneTheme.clear,
    this.layers = const SceneLayers(),
    this.nativeVehicleOverlay = false,
    this.speedUnit = SpeedUnit.kph,
    this.showHud = true,
    this.bottomControlsReserved = false,
    this.modeController,
    this.displayController,
    this.lowHeightRail = false,
    this.renderQuality = RenderQuality.auto,
    this.gpuSurfaceBuilder,
    this.gpuViewHost,
    this.gpuRetry,
    this.director,
    this.enableFreshRoadDevelopment = true,
    super.key,
  });

  /// Default road renderer. False is an explicit legacy comparison/test override.
  /// Camera/overlay, showroom, custom packs and non-chase views retain their paths.
  final bool enableFreshRoadDevelopment;
  final GatewayController controller;
  final KovaParamsController? kovaParams;
  final ValueListenable<VehicleSupportSnapshot?>? vehicleSupport;

  /// Loaded model pack. Null keeps the bundled default pack.
  final ValueListenable<VehicleModelLoadResult>? vehicleModel;
  final SceneViewpoint viewpoint;
  final SceneTheme theme;
  final SceneLayers layers;

  /// Layer the model pack's GLB (thermion) over the chase view on
  /// Android/iOS. Off by default: the built-in renderer already draws the
  /// ego in the same camera as the road.
  final bool nativeVehicleOverlay;
  final SpeedUnit speedUnit;

  /// 설정 → 표시 항목 → HUD 수치.
  final bool showHud;

  /// True when the shell reserves its actions outside the scene.
  final bool bottomControlsReserved;

  /// Optional shell-owned mode. Supplying it moves the control out of the scene;
  /// standalone screens retain their own control and local mode.
  final ValueNotifier<RoadViewMode>? modeController;

  /// Shared presentation selection; vehicle telemetry remains untouched.
  final RoadDisplayController? displayController;

  /// Dedicated HUD/action banks in the short home shell.
  final bool lowHeightRail;

  /// 설정 → 화질: 자동(기본) / 고품질(GPU) / 절약(소프트웨어).
  final RenderQuality renderQuality;

  /// Replaces the live GPU view (tests and worker captures draw frames
  /// from the same renderer headlessly). Its presence also marks the GPU
  /// path as available.
  final GpuSurfaceBuilder? gpuSurfaceBuilder;

  /// Replaces the native view inside [GpuRoadSurface] (tests: fake viewers
  /// that stay blank, throw, or behave). Its presence also marks the GPU path
  /// as available. Unlike [gpuSurfaceBuilder] the watchdog stays active.
  final GpuViewHost? gpuViewHost;

  /// Decides whether a failed GPU view gets another attempt (attempt is the
  /// number of earlier attempts) and prepares it. Null = the app policy:
  /// one retry on Android with SurfaceTexture instead of SurfaceProducer.
  final bool Function(GpuFailure failure, int attempt)? gpuRetry;

  /// Camera operator shared with a capture tool; null = own instance.
  final SceneDirector? director;

  @override
  State<RoadViewScreen> createState() => _RoadViewScreenState();
}

class _RoadViewScreenState extends State<RoadViewScreen>
    with SingleTickerProviderStateMixin {
  RoadViewMode mode = RoadViewMode.scene;
  final _viewportFit = ViewportFit();
  late final AnimationController _showroom;
  late RoadDisplayController _display;
  bool _ownsDisplay = false;
  bool _parkTarget = false;
  double _parkOrbit = 0;
  bool _reduceMotion = false;
  final _summaryScroll = ScrollController();

  bool get _offlineShowroom => switch (widget.controller.mode) {
    GatewayMode.disconnected ||
    GatewayMode.connecting ||
    GatewayMode.error => true,
    GatewayMode.live => widget.controller.telemetryStale,
    GatewayMode.demo => false,
  };

  bool get _eligiblePark => _display.showroom;

  void _syncPark() {
    if (!mounted) return;
    final target = _eligiblePark;
    if (target != _parkTarget) {
      // Fresh transitions retain the visible studio on reversal. Only a new
      // mount needs verification; do not reintroduce its CPU ego underneath.
      if (!_freshRoute || _studioOpacity == 0) _gpuVerified = false;
      if (target && _showroom.value == 0) _parkOrbit = 0;
      _parkTarget = target;
      _viewportFit.reset();
      // Continue from the current camera, even during a quick P-D-P change.
      _showroom.animateTo(
        target ? 1 : 0,
        duration: _reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 1200),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _display.removeListener(_syncPark);
    if (_ownsDisplay) _display.dispose();
    widget.modeController?.removeListener(_syncMode);
    _showroom.dispose();
    _summaryScroll.dispose();
    super.dispose();
  }

  late final SceneDirector _director = widget.director ?? SceneDirector();
  bool _gpuFailed = false;

  /// Number of GPU view attempts replaced so far (remounts the surface).
  int _gpuAttempt = 0;

  /// A GPU frame was confirmed on screen; the software underlay can go.
  bool _gpuVerified = false;
  GpuSurfaceRequest? _boundsRequest;
  VehicleDimensions? _gpuEgoDimensions;

  void _onEgoBounds(GpuSurfaceRequest request, VehicleDimensions? dimensions) {
    if (!mounted) return;
    final old = _gpuEgoDimensions;
    if (_boundsRequest?.egoGlbPath == request.egoGlbPath &&
        identical(
          _boundsRequest?.vehicle.dimensions,
          request.vehicle.dimensions,
        ) &&
        old?.length == dimensions?.length &&
        old?.width == dimensions?.width &&
        old?.height == dimensions?.height) {
      return;
    }
    setState(() {
      _boundsRequest = request;
      _gpuEgoDimensions = dimensions;
    });
  }

  // Presentation family is stable across target, animation and freshness changes.
  bool get _freshRoute =>
      widget.enableFreshRoadDevelopment &&
      mode == RoadViewMode.scene &&
      widget.viewpoint == SceneViewpoint.chase &&
      _vehicleModel.manifest.id == 'kovalink-basic' &&
      !widget.nativeVehicleOverlay;

  bool _freshEligible(RoadScene scene) =>
      _freshRoute && FreshLiveAdapter.sceneExclusion(scene) == null;

  // Fade through shared ground; never show two ego vehicles/warning layers.
  double get _roadOpacity => (1 - _showroom.value * 2).clamp(0.0, 1.0);
  double get _studioOpacity => ((_showroom.value - .5) * 2).clamp(0.0, 1.0);

  // Paint, raw warnings and navigation bounds share one responsive camera.
  // Layout never silently selects the legacy renderer on phones/enlarged text.
  Rect? _freshViewport(RoadScene scene, Size size) {
    // HUD floats over the full-width reference composition, never creates a
    // right-hand miniature road panel. Shell controls already own their space.
    final bottom =
        MediaQuery.paddingOf(context).bottom +
        (widget.bottomControlsReserved ? 0 : HudLayout.buttonsClear);
    if (bottom == 0) return null;
    return Rect.fromLTRB(0, 0, size.width, math.max(1, size.height - bottom));
  }

  Rect? _projectGuidance(DirectorFrame frame, Size size) {
    if (_freshRoute) {
      if (_offlineShowroom || !_freshEligible(widget.controller.scene)) {
        return null;
      }
      return FreshLiveAdapter.egoBounds(
        size,
        viewport: _freshViewport(widget.controller.scene, size),
      );
    }
    final model = _vehicleModel;
    final cpu = VehicleLaneGuidance.projectEgo(frame, size, model.profile);
    if (!_useGpu || model.manifest.id == 'kovalink-basic') return cpu;
    if (_boundsRequest?.egoGlbPath != model.glbAssetPath ||
        !identical(
          _boundsRequest?.vehicle.dimensions,
          model.profile.dimensions,
        ) ||
        _gpuEgoDimensions == null) {
      return null;
    }
    final gpu = VehicleLaneGuidance.projectEgo(
      frame,
      size,
      model.profile,
      fittedDimensions: _gpuEgoDimensions,
    );
    return !_gpuVerified && cpu != null && gpu != null
        ? gpu.expandToInclude(cpu)
        : gpu;
  }

  GpuFailure? _gpuFailure;

  final _diag = RendererDiagnostics.instance;

  @override
  void initState() {
    super.initState();
    mode = widget.modeController?.value ?? RoadViewMode.scene;
    widget.modeController?.addListener(_syncMode);
    _showroom = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _ownsDisplay = widget.displayController == null;
    _display =
        widget.displayController ?? RoadDisplayController(widget.controller);
    _parkTarget = _eligiblePark;
    _showroom.value = _parkTarget ? 1 : 0;
    _display.addListener(_syncPark);
    _syncPark();
    _diag.loadDevice();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion && _showroom.isAnimating) {
      _showroom.value = _parkTarget ? 1 : 0;
    }
  }

  @override
  void didUpdateWidget(covariant RoadViewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.modeController != widget.modeController) {
      oldWidget.modeController?.removeListener(_syncMode);
      widget.modeController?.addListener(_syncMode);
      _syncMode();
    }
    if (oldWidget.displayController != widget.displayController ||
        (_ownsDisplay && oldWidget.controller != widget.controller)) {
      _display.removeListener(_syncPark);
      if (_ownsDisplay) _display.dispose();
      _ownsDisplay = widget.displayController == null;
      _display =
          widget.displayController ?? RoadDisplayController(widget.controller);
      _display.addListener(_syncPark);
    }
    _display.refresh();
    _syncPark();
    if (oldWidget.renderQuality != widget.renderQuality) {
      // Choosing a quality again is the user's retry: after a failure the
      // whole chain (first texture path, then the retry) runs again.
      if (_gpuFailed || _gpuFailure != null) {
        _gpuAttempt++;
        _gpuRetries = 0;
        if (widget.gpuRetry == null) ThermionGpuViewHost.restoreTextureSource();
      }
      _gpuFailed = false;
      _gpuFailure = null;
      _gpuVerified = false;
    }
  }

  void _syncMode() {
    final next = widget.modeController?.value;
    if (next != null) _setMode(next);
  }

  void _setMode(RoadViewMode next) {
    if (mode == next) return;
    setState(() {
      // The GPU view remounts on return; confirm it again.
      _gpuVerified = false;
      _viewportFit.reset();
      mode = next;
      _syncPark();
    });
  }

  bool get _lightRoad => !_parkTarget;

  bool get _useGpu => !_lightRoad && _gpuAvailable;

  bool get _gpuAvailable => RenderQualityPolicy.useGpu(
    widget.renderQuality,
    gpuAvailable:
        !_gpuFailed &&
        (widget.gpuSurfaceBuilder != null ||
            widget.gpuViewHost != null ||
            GpuRoadSurface.supported),
  );

  static bool _defaultRetry(GpuFailure failure, int attempt) {
    if (!failure.retryable || attempt > 0) return false;
    if (!ThermionGpuViewHost.canRetryWithSurfaceTexture) return false;
    ThermionGpuViewHost.useSurfaceTexture();
    return true;
  }

  /// Retries used in the current chain (the retry policy's `attempt`).
  int _gpuRetries = 0;

  void _onGpuFailure(GpuFailure failure) {
    if (!mounted) return;
    final retry = (widget.gpuRetry ?? _defaultRetry)(failure, _gpuRetries);
    if (retry) {
      final label = (widget.gpuViewHost ?? const ThermionGpuViewHost()).label;
      _diag.event('다른 연결 방식($label)으로 3D를 다시 시도해요 (${_gpuRetries + 2}번째)');
      setState(() {
        _gpuAttempt++;
        _gpuRetries++;
        _gpuVerified = false;
      });
      return;
    }
    // Last attempt failed: the next GPU view (vehicle overlay, a later
    // retry) starts from the original texture path again.
    if (widget.gpuRetry == null) ThermionGpuViewHost.restoreTextureSource();
    setState(() {
      _gpuFailure = failure;
      if (widget.renderQuality == RenderQuality.auto) _gpuFailed = true;
    });
  }

  void _onGpuVerified() {
    if (!mounted) return;
    setState(() => _gpuVerified = true);
  }

  /// The app came back to the foreground; show the software road until the
  /// GPU view is confirmed again.
  void _onGpuUnverified() {
    if (!mounted) return;
    setState(() => _gpuVerified = false);
  }

  /// Mirrors the current renderer into 설정 → 진단 (after this frame).
  void _report({required bool gpu, required bool injected}) {
    final quality = RenderQualityPolicy.label(widget.renderQuality);
    final RendererState state;
    String? reason = _gpuFailure?.reason;
    String? note = _gpuFailure?.note;
    if (!gpu) {
      state = _gpuFailed ? RendererState.fallback : RendererState.software;
      if (!_gpuFailed) reason = note = null;
    } else if (injected || _gpuVerified) {
      state = RendererState.gpu;
      reason = note = null;
    } else {
      state = RendererState.checking;
      if (reason != null) reason = '$reason — 화질이 고품질이라 3D를 계속 켜 둬요';
    }
    final source = gpu && !injected
        ? (widget.gpuViewHost ?? const ThermionGpuViewHost()).label
        : null;
    _diag.setQuality(quality);
    if (source != null) _diag.setTexture(source, _gpuRetries);
    _diag.setState(state, reason: reason, note: note);
  }

  static bool get _supportsNativeVehicle =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Widget build(BuildContext context) {
    // A full-screen page on top turns the ticker mode off: telemetry then
    // stops rebuilding this screen (and feeding the 3D view) until it shows
    // again, so the page scrolls without the hidden drive screen's work.
    return WhileShownBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.roadStream,
        _showroom,
        ?widget.kovaParams,
        ?widget.vehicleSupport,
        ?widget.vehicleModel,
      ]),
      builder: (context, _) {
        final scene = _offlineShowroom
            ? RoadScene.idle
            : widget.controller.scene;
        return LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 680;
            var roadFrame = _director.update(
              scene,
              constraints.biggest,
              viewpoint: widget.viewpoint,
              vehicle: _vehicleModel.profile,
            );
            // The navigation dock owns real space, not an overlay over the ego.
            final portrait = constraints.maxHeight > constraints.maxWidth;
            final dockSize = NavCards.measure(
              context,
              scene,
              maxWidth: HudLayout.navigationMaxWidth(
                constraints.biggest,
                lowHeightRail: widget.lowHeightRail,
              ),
              landscape: !portrait,
              roadRibbon: HudLayout.isShort(constraints.biggest),
              showLanes:
                  mode == RoadViewMode.scene &&
                  !_parkTarget &&
                  widget.viewpoint == SceneViewpoint.chase,
            );
            final dockLayout = HudLayout(
              constraints.biggest,
              compact: compact,
              showNumbers: widget.showHud,
              bottomInset: MediaQuery.paddingOf(context).bottom,
              bottomControlsReserved: widget.bottomControlsReserved,
              navigationSize: dockSize,
              lowHeightRail: widget.lowHeightRail,
              textScale: MediaQuery.textScalerOf(context).scale(14) / 14,
              speedRowRight: widget.showHud
                  ? HudLayout.margin +
                        SpeedCluster.rowWidth(
                          context,
                          compact:
                              compact || HudLayout.isShort(constraints.biggest),
                          unit: widget.speedUnit,
                        )
                  : 0,
            );
            final notice = dockLayout.noticeArea;
            // Standalone actions belong to the instrument column on roomy
            // viewports, not the ego/rear occupancy paint area. Shell-owned
            // controls remain outside this screen via their controllers.
            final sideModeAction =
                !widget.lowHeightRail &&
                constraints.maxWidth >= 680 &&
                constraints.maxHeight >= 520;
            final summaryActionClearance = widget.displayController == null
                ? 78.0 + 32 * (dockLayout.textScale - 1).clamp(0, 1)
                : 20.0;

            if ((dockSize.height > 0 || dockLayout.topRibbon) &&
                !_parkTarget &&
                widget.viewpoint == SceneViewpoint.chase &&
                mode == RoadViewMode.scene) {
              if (dockLayout.topRibbon &&
                  roadFrame.camera is PerspectiveCamera) {
                // Solve a shallow chase view beneath the ribbon, rather than
                // squeezing focal length into the old right-dock corridor.
                // Preserve actual yaw/roll and all scene data from the director.
                final original = roadFrame.camera as PerspectiveCamera;
                final farTop = math.max(
                  60.0,
                  dockLayout.navigationArea.bottom + 4,
                );
                // Fit the actual 170m road mesh endpoint, not the mathematical
                // horizon beyond all rendered geometry. Otherwise a blank band
                // steals the very forward-road area this layout reserves.
                PerspectiveCamera candidate(double horizon) =>
                    PerspectiveCamera.framed(
                      constraints.biggest,
                      egoWidthFraction: math.min(
                        constraints.maxWidth >= 1100 ? .045 : .03,
                        (constraints.maxWidth - 296) *
                            .09 /
                            constraints.maxWidth,
                      ),
                      distance: constraints.maxWidth >= 1100 ? 32 : 45,
                      horizonFraction: horizon / constraints.maxHeight,
                      contactFraction:
                          (constraints.maxHeight - 4) / constraints.maxHeight,
                    );
                var low = -constraints.maxHeight;
                var high = farTop;
                for (var i = 0; i < 24; i++) {
                  final mid = (low + high) / 2;
                  final far = candidate(mid).project(const V3(170, 0, 0));
                  if (far != null && far.offset.dy > farTop) {
                    high = mid;
                  } else {
                    low = mid;
                  }
                }
                final framed = candidate((low + high) / 2);
                roadFrame = DirectorFrame(
                  camera: PerspectiveCamera(
                    eye: framed.eye,
                    pitchRadians: framed.pitchRadians,
                    yawRadians: original.yawRadians,
                    focalPixels: framed.focalPixels,
                    center: Offset(
                      (280 + constraints.maxWidth - 16) / 2,
                      framed.center.dy,
                    ),
                    viewportSize: constraints.biggest,
                  ),
                  rollRadians: roadFrame.rollRadians,
                  path: roadFrame.path,
                  blindSpots: roadFrame.blindSpots,
                  leadTone: roadFrame.leadTone,
                );
              }
              final ego = VehicleLaneGuidance.projectEgo(
                roadFrame,
                constraints.biggest,
                _vehicleModel.profile,
              );
              final camera = roadFrame.camera;
              if (ego != null &&
                  camera is PerspectiveCamera &&
                  !dockLayout.topRibbon) {
                // Fit a quieter, smaller vehicle scene into the information
                // corridor instead of merely translating the large hero view.
                final left = HudLayout.isShort(constraints.biggest)
                    ? dockLayout.cockpitArea.right + 16
                    : constraints.maxWidth * .30;
                final right = dockLayout.navigationArea.left - 20;
                final corridor = math.max(96.0, right - left);
                final availableHeight = math.max(
                  32.0,
                  constraints.maxHeight -
                      dockLayout.bottomInset -
                      (widget.bottomControlsReserved
                          ? 16
                          : HudLayout.buttonsClear) -
                      dockLayout.navigationArea.bottom -
                      24,
                );
                final visibleDepth = math.max(1.0, ego.height);
                var occupiedHalfWidth = (ego.width / 2);
                if (widget.layers.objects) {
                  for (final bounds in RenderedVehicleBounds.offsets(
                    scene: scene,
                    camera: camera,
                    size: constraints.biggest,
                    viewpoint: widget.viewpoint,
                    rollRadians: roadFrame.rollRadians,
                  )) {
                    occupiedHalfWidth = math.max(
                      occupiedHalfWidth,
                      math.max(bounds.left.abs(), bounds.right.abs()),
                    );
                  }
                }
                final targetFit = portrait
                    ? (availableHeight / visibleDepth).clamp(.12, .80)
                    : math.min(
                        (corridor / (constraints.maxWidth * .45)).clamp(
                          .30,
                          .85,
                        ),
                        corridor / (2 * occupiedHalfWidth + 24),
                      );
                final fit = portrait
                    ? targetFit
                    : _viewportFit.update((
                        constraints.biggest,
                        dockLayout.navigationArea,
                        widget.showHud,
                        _vehicleModel.profile.dimensions,
                      ), targetFit);
                final centerX = portrait
                    ? camera.center.dx
                    : (left + right) / 2;
                final fittedBottom =
                    camera.center.dy + (ego.bottom - camera.center.dy) * fit;
                // Move down by half the card rise, then clamp only for the
                // actual lane stack and footer. Scaling remains uniform.
                final oldBottom = portrait
                    ? dockLayout.previousNavigationTop - 24
                    : constraints.maxHeight - 24;
                final requestedBottom =
                    oldBottom + dockLayout.navigationRise / 2;
                final floor =
                    constraints.maxHeight -
                    dockLayout.bottomInset -
                    (widget.lowHeightRail
                        ? 64 + 32 * (dockLayout.textScale - 1).clamp(0, 1)
                        : portrait && !widget.bottomControlsReserved
                        ? HudLayout.buttonsClear
                        : 16);
                final desiredBottom = math.min(
                  floor,
                  portrait
                      ? math.max(
                          requestedBottom,
                          dockLayout.navigationArea.bottom +
                              16 +
                              ego.height * fit,
                        )
                      : requestedBottom,
                );
                final shift = fittedBottom - desiredBottom;
                roadFrame = DirectorFrame(
                  camera: PerspectiveCamera(
                    eye: camera.eye,
                    pitchRadians: camera.pitchRadians,
                    yawRadians: camera.yawRadians,
                    focalPixels: camera.focalPixels * fit,
                    center: Offset(centerX, camera.center.dy - shift),
                    viewportSize: constraints.biggest,
                  ),
                  rollRadians: roadFrame.rollRadians,
                  path: roadFrame.path,
                  blindSpots: roadFrame.blindSpots,
                  leadTone: roadFrame.leadTone,
                );
              }
            }
            final frame = SceneDirector.showroomFrame(
              roadFrame,
              constraints.biggest,
              _vehicleModel.profile,
              _showroom.value,
              orbitRadians: _parkOrbit,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                _buildRoadSurface(
                  scene,
                  _freshRoute ? roadFrame : frame,
                  notice,
                  constraints.biggest,
                ),
                if (_parkTarget && _eligiblePark && _showroom.value == 1)
                  Positioned.fromRect(
                    rect: SceneDirector.showroomBounds(constraints.biggest),
                    child: GestureDetector(
                      key: const ValueKey('park-orbit-gesture'),
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (details) {
                        if (!_eligiblePark || _showroom.value != 1) return;
                        setState(() {
                          final width = SceneDirector.showroomBounds(
                            constraints.biggest,
                          ).width;
                          _parkOrbit -= details.delta.dx / width * 2 * math.pi;
                          _parkOrbit = math.atan2(
                            math.sin(_parkOrbit),
                            math.cos(_parkOrbit),
                          );
                        });
                      },
                    ),
                  ),
                if (_freshRoute ? _roadOpacity > 0 : _showroom.value < 1)
                  Opacity(
                    opacity: _roadOpacity,
                    child: DriveHud(
                      scene: scene,
                      freshStyle: _freshRoute,
                      night: widget.theme == SceneTheme.night,
                      freshViewport: _freshViewport(scene, constraints.biggest),
                      projectedEgo:
                          mode == RoadViewMode.scene &&
                              (_freshRoute ||
                                  (!_parkTarget && _showroom.value == 0)) &&
                              widget.viewpoint == SceneViewpoint.chase
                          ? _projectGuidance(frame, constraints.biggest)
                          : null,
                      compact: compact,
                      unit: widget.speedUnit,
                      showNumbers: widget.showHud,
                      bottomControlsReserved: widget.bottomControlsReserved,
                      roadHorizonY: _freshRoute
                          ? constraints.maxHeight * .46
                          : roadFrame.camera.horizonY,
                      lowHeightRail: widget.lowHeightRail,
                      onSupportPressed: () =>
                          _supportPanel().showDetails(context),
                    ),
                  ),
                if (_showroom.value > 0)
                  Positioned(
                    left: 20,
                    right: constraints.maxWidth > constraints.maxHeight
                        ? constraints.maxWidth * .70
                        : 20,
                    bottom:
                        (widget.lowHeightRail
                            ? 80 +
                                  32 *
                                      ((MediaQuery.textScalerOf(
                                                    context,
                                                  ).scale(14) /
                                                  14) -
                                              1)
                                          .clamp(0, 1)
                            : summaryActionClearance) +
                        MediaQuery.paddingOf(context).bottom,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: constraints.maxWidth > constraints.maxHeight
                            ? constraints.maxHeight * .7
                            : math.max(
                                0.0,
                                constraints.maxHeight -
                                    SceneDirector.showroomBounds(
                                      constraints.biggest,
                                    ).bottom -
                                    12 -
                                    summaryActionClearance -
                                    MediaQuery.paddingOf(context).bottom,
                              ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: Scrollbar(
                          controller: _summaryScroll,
                          thumbVisibility: true,
                          child: SingleChildScrollView(
                            controller: _summaryScroll,
                            key: const PageStorageKey(
                              'showroom-summary-scroll',
                            ),
                            child: IgnorePointer(
                              ignoring: !_parkTarget || _showroom.value < 1,
                              child: Opacity(
                                opacity: ((_showroom.value - 0.5) * 2).clamp(
                                  0.0,
                                  1.0,
                                ),
                                child: _supportPanel(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.displayController == null)
                  Positioned(
                    right: 18,
                    bottom: 22 + MediaQuery.paddingOf(context).bottom,
                    child: AnimatedBuilder(
                      animation: _display,
                      builder: (context, _) =>
                          RoadDisplayButton(controller: _display),
                    ),
                  ),
                if (widget.modeController == null &&
                    !_parkTarget &&
                    _showroom.value == 0)
                  Positioned(
                    key: const ValueKey('road-view-mode-button'),
                    left: widget.lowHeightRail ? 180 : 18,
                    top: widget.lowHeightRail
                        ? 100
                        : sideModeAction
                        ? dockLayout.supportTop + 48 + HudLayout.gap
                        : null,
                    bottom: widget.lowHeightRail || sideModeAction
                        ? null
                        : 22 + MediaQuery.paddingOf(context).bottom,
                    child: RoadViewModeButton(
                      mode: mode,
                      onPressed: () => _setMode(
                        RoadViewMode.values[(mode.index + 1) %
                            RoadViewMode.values.length],
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  ParkVehicleFeatures _supportPanel() => ParkVehicleFeatures(
    runtimeScene: widget.controller.scene,
    liveDocument:
        widget.vehicleSupport?.value == null ||
            widget.vehicleSupport?.value?.identity ==
                widget.kovaParams?.connectionIdentity
        ? widget.kovaParams?.document
        : null,
    liveFresh:
        widget.controller.mode == GatewayMode.live &&
        !widget.controller.telemetryStale &&
        widget.controller.scene.telemetryFresh &&
        widget.controller.lastTelemetryAt != null &&
        DateTime.now().difference(widget.controller.lastTelemetryAt!) <=
            const Duration(seconds: 1) &&
        widget.kovaParams?.status == KovaLinkStatus.connected &&
        widget.kovaParams?.lastReadAt != null &&
        DateTime.now().difference(widget.kovaParams!.lastReadAt!) <=
            const Duration(seconds: 6),
    liveUpdates: Listenable.merge([
      widget.controller,
      ?widget.kovaParams,
      ?widget.vehicleSupport,
    ]),
    currentPanel: _supportPanel,
    snapshot: widget.vehicleSupport?.value,
    storageError: widget.vehicleSupport is VehicleSupportController
        ? (widget.vehicleSupport! as VehicleSupportController).storageError
        : null,
    document:
        widget.vehicleSupport == null &&
            widget.controller.mode == GatewayMode.live &&
            widget.kovaParams?.status == KovaLinkStatus.connected
        ? widget.kovaParams?.document
        : null,
    telemetryUnavailable:
        widget.controller.mode == GatewayMode.live &&
        widget.controller.telemetryStale,
    connected: widget.controller.mode == GatewayMode.live,
    demo: widget.controller.mode == GatewayMode.demo,
  );

  VehicleModelLoadResult get _vehicleModel =>
      widget.vehicleModel?.value ?? VehicleModelLoadResult.bundledDefault;

  Widget _softwareWorld(
    RoadScene scene,
    DirectorFrame frame,
    VehicleModelLoadResult vehicleModel, {
    bool showroomSurface = false,
  }) => RepaintBoundary(
    child: CustomPaint(
      painter: RoadWorldPainter(
        scene: scene,
        vehicle: vehicleModel.profile,
        viewpoint: widget.viewpoint,
        theme: widget.theme,
        layers: widget.layers,
        labelFontFamily: DefaultTextStyle.of(context).style.fontFamily,
        egoMesh: vehicleModel.mesh,
        lightweight: showroomSurface ? false : _lightRoad,
        director: frame,
      ),
    ),
  );

  Widget _buildRoadSurface(
    RoadScene scene,
    DirectorFrame frame,
    NoticeArea notice,
    Size size,
  ) {
    if (!_freshRoute) return _buildLegacySurface(scene, frame, notice, size);
    final night = SceneLook.resolve(widget.theme, scene.roadType).night;
    if (_studioOpacity == 0) _report(gpu: false, injected: false);
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: night ? const Color(0xff171d22) : const Color(0xfff4f5f6),
        ),
        if (_roadOpacity > 0 &&
            (!_offlineShowroom || !_parkTarget) &&
            _freshEligible(scene))
          Opacity(
            key: const ValueKey('fresh-road-transition'),
            opacity: _roadOpacity,
            child: _buildFreshSurface(scene, frame, size),
          ),
        if (_studioOpacity > 0)
          Opacity(
            key: const ValueKey('fresh-showroom-transition'),
            opacity: _studioOpacity,
            child: _buildLegacySurface(
              scene,
              SceneDirector.showroomFrame(
                frame,
                size,
                _vehicleModel.profile,
                1,
                orbitRadians: _parkOrbit,
              ),
              notice,
              size,
              showroomSurface: true,
            ),
          ),
      ],
    );
  }

  Widget _buildFreshSurface(RoadScene scene, DirectorFrame frame, Size size) {
    return RepaintBoundary(
      key: const ValueKey('fresh-road-development-surface'),
      child: CustomPaint(
        painter: FreshRoadPainter(
          scene: scene,
          night: SceneLook.resolve(widget.theme, scene.roadType).night,
          layers: widget.layers,
          viewport: _freshViewport(scene, size),
        ),
        foregroundPainter: widget.layers.objects
            ? FreshWarningPainter(
                viewport: _freshViewport(scene, size),
                scene: scene,
                frame: frame,
                fontFamily: DefaultTextStyle.of(context).style.fontFamily,
              )
            : null,
      ),
    );
  }

  Widget _buildLegacySurface(
    RoadScene scene,
    DirectorFrame frame,
    NoticeArea notice,
    Size size, {
    bool showroomSurface = false,
  }) {
    if (_parkTarget || frame.showroom > 0 || mode == RoadViewMode.scene) {
      final vehicleModel = _vehicleModel;
      final glbAssetPath = vehicleModel.glbAssetPath;
      final look = SceneLook.resolve(widget.theme, scene.roadType);
      final rain = !_lightRoad && look.rain && frame.showroom == 0
          ? IgnorePointer(
              child: CustomPaint(
                painter: RainOverlayPainter(
                  timeSeconds: scene.monotonicTimeNanos / 1e9,
                ),
              ),
            )
          : null;
      if (showroomSurface ? _gpuAvailable : _useGpu) {
        final request = GpuSurfaceRequest(
          scene: scene,
          director: frame,
          theme: widget.theme,
          layers: widget.layers,
          vehicle: vehicleModel.profile,
          viewpoint: widget.viewpoint,
          egoGlbPath: vehicleModel.manifest.id == 'kovalink-basic'
              ? null
              : glbAssetPath,
          egoBodyNode: vehicleModel.manifest.nodes.body,
          egoExcludeNodes: vehicleModel.manifest.excludeNodes.toSet(),
        );
        final injected = widget.gpuSurfaceBuilder?.call(context, request);
        _report(gpu: true, injected: injected != null);
        // Until a GPU frame is confirmed on screen the software road is
        // drawn underneath, so a blank texture can never leave the road
        // empty (2026-11-25 phone: HUD over the scaffold colour only).
        final underlay = injected == null && !_gpuVerified;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (underlay)
              KeyedSubtree(
                key: const ValueKey('gpu-software-underlay'),
                child: _softwareWorld(
                  scene,
                  frame,
                  vehicleModel,
                  showroomSurface: showroomSurface,
                ),
              ),
            injected ??
                GpuRoadSurface(
                  key: ValueKey('gpu-road-$_gpuAttempt'),
                  request: request,
                  host: widget.gpuViewHost ?? const ThermionGpuViewHost(),
                  onFallback: _onGpuFailure,
                  onVerified: _onGpuVerified,
                  onUnverified: _onGpuUnverified,
                  onEgoBounds: _onEgoBounds,
                ),
            if (widget.layers.objects && !underlay && frame.showroom < .5)
              IgnorePointer(
                child: CustomPaint(
                  painter: SceneMarkersPainter(
                    scene: scene,
                    frame: frame,
                    viewpoint: widget.viewpoint,
                    egoLength: vehicleModel.profile.dimensions.length,
                    egoWidth: vehicleModel.profile.dimensions.width,
                    fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                  ),
                ),
              ),
            ?rain,
          ],
        );
      }
      _report(gpu: false, injected: false);
      return Stack(
        fit: StackFit.expand,
        children: [
          _softwareWorld(
            scene,
            frame,
            vehicleModel,
            showroomSurface: showroomSurface,
          ),
          ?rain,
          if (!_lightRoad &&
              frame.showroom == 0 &&
              widget.nativeVehicleOverlay &&
              widget.viewpoint == SceneViewpoint.chase &&
              _supportsNativeVehicle &&
              glbAssetPath != null)
            Positioned(
              left: 24,
              right: 24,
              bottom: 18,
              height: 340,
              child: IgnorePointer(
                child: _NativeVehicleModel(
                  key: ValueKey(glbAssetPath),
                  assetPath: glbAssetPath,
                ),
              ),
            ),
        ],
      );
    }

    final stream = widget.controller.roadStream;
    if (!stream.hasVideo) {
      return _CameraPlaceholder(
        status: stream.status,
        compactNotice: widget.lowHeightRail,
        errorMessage: stream.errorMessage,
        notice: notice,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        RTCVideoView(
          stream.renderer,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          filterQuality: FilterQuality.medium,
        ),
        if (mode == RoadViewMode.overlay && scene.cameraProjection != null)
          IgnorePointer(
            child: CustomPaint(
              painter: RoadScenePainter(
                scene,
                drawEnvironment: false,
                cameraAligned: true,
              ),
            ),
          ),
        if (mode == RoadViewMode.overlay && scene.cameraProjection == null)
          _NoticeSlot(
            notice: notice,
            maxWidth: 360,
            child: const _CalibrationWarning(),
          ),
      ],
    );
  }
}

class _NativeVehicleModel extends StatefulWidget {
  const _NativeVehicleModel({required this.assetPath, super.key});

  final String assetPath;

  @override
  State<_NativeVehicleModel> createState() => _NativeVehicleModelState();
}

class _NativeVehicleModelState extends State<_NativeVehicleModel> {
  late final ViewerWidget _viewer = ViewerWidget(
    assetPath: widget.assetPath,
    initial: const SizedBox.expand(),
    initialCameraPosition: vector.Vector3(1.65, 1.05, 2.55),
    manipulatorType: ManipulatorType.NONE,
    background: Colors.transparent,
    postProcessing: true,
    transformToUnitCube: true,
    directLight: DirectLight.sun(
      direction: vector.Vector3(-0.7, -1.4, -0.8),
      intensity: 110000,
    ),
  );

  @override
  Widget build(BuildContext context) => _viewer;
}

class RoadViewModeButton extends StatelessWidget {
  const RoadViewModeButton({
    required this.mode,
    required this.onPressed,
    super.key,
  });
  final RoadViewMode mode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: switch (mode) {
        RoadViewMode.scene => '카메라 화면으로 바꾸기',
        RoadViewMode.camera => '카메라에 도로 겹쳐 보기',
        RoadViewMode.overlay => '3D 화면으로 바꾸기',
      },
      child: Material(
        color: const Color(0xFFF4F6F8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFD5DFE6)),
        ),
        child: IconButton(
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          color: const Color(0xFF14202B),
          onPressed: onPressed,
          icon: Icon(switch (mode) {
            RoadViewMode.scene => Icons.view_in_ar_outlined,
            RoadViewMode.camera => Icons.videocam_outlined,
            RoadViewMode.overlay => Icons.layers_outlined,
          }),
        ),
      ),
    );
  }
}

class _CalibrationWarning extends StatelessWidget {
  const _CalibrationWarning();

  @override
  Widget build(BuildContext context) {
    return const LiquidGlass(
      tint: Color(0x66302716),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFFFC857)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '카메라 보정이 끝나면 도로 표시가 겹쳐 나와요.',
              style: TextStyle(fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraPlaceholder extends StatelessWidget {
  const _CameraPlaceholder({
    required this.status,
    required this.notice,
    this.compactNotice = false,
    this.errorMessage,
  });
  final RoadStreamStatus status;
  final bool compactNotice;
  final NoticeArea notice;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1B2939), Color(0xFF070B11)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _NoticeSlot(
            notice: notice,
            maxWidth: 380,
            child: compactNotice
                ? Tooltip(
                    message: errorMessage ?? '연결 화면에서 카메라를 켜 주세요.',
                    child: Semantics(
                      label: status == RoadStreamStatus.connecting
                          ? '카메라 연결 중'
                          : '카메라가 연결되지 않았어요. 연결 화면에서 카메라를 켜 주세요.',
                      child: LiquidGlass(
                        key: const ValueKey('camera-notice'),
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          status == RoadStreamStatus.connecting
                              ? '카메라 연결 중'
                              : '카메라 미연결',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  )
                : _CameraNotice(
                    title: status == RoadStreamStatus.connecting
                        ? '카메라 연결 중'
                        : '카메라가 연결되지 않았어요',
                    detail: errorMessage ?? '연결 화면에서 카메라를 켜 주세요.',
                  ),
          ),
        ],
      ),
    );
  }
}

/// Puts a notice in the room the HUD leaves free (see
/// [HudLayout.noticeArea]): never under the HUD parts, the bottom buttons
/// or a navigation app's overlay on the right. Scales down instead of
/// overflowing when the room is tight.
class _NoticeSlot extends StatelessWidget {
  const _NoticeSlot({
    required this.notice,
    required this.maxWidth,
    required this.child,
  });

  final NoticeArea notice;
  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
    rect: notice.area,
    child: LayoutBuilder(
      builder: (context, box) => Align(
        alignment: notice.alignment,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: notice.alignment,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.max(120, math.min(maxWidth, box.maxWidth)),
            ),
            child: child,
          ),
        ),
      ),
    ),
  );
}

/// Lets Korean text wrap only between words: Flutter otherwise breaks
/// lines between any two syllables ("연결되 / 지"). Word joiners (U+2060,
/// invisible) go between the letters of each word.
String _keepWords(String text) =>
    text.split(' ').map((word) => word.characters.join('\u2060')).join(' ');

/// Camera state card: icon beside the text when there is room for one
/// row, icon above it on narrow spots.
class _CameraNotice extends StatelessWidget {
  const _CameraNotice({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 300;
        final titleText = Text(
          _keepWords(title),
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700),
        );
        final detailText = Text(
          _keepWords(detail),
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: const TextStyle(color: Color(0xFFB5C0CB), fontSize: 12),
        );
        const icon = Icon(Icons.videocam_off_outlined, size: 32);
        return LiquidGlass(
          key: const ValueKey('camera-notice'),
          padding: wide
              ? const EdgeInsets.fromLTRB(16, 12, 20, 12)
              : const EdgeInsets.all(12),
          child: wide
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    icon,
                    const SizedBox(width: 14),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          titleText,
                          const SizedBox(height: 4),
                          detailText,
                        ],
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    icon,
                    const SizedBox(height: 8),
                    titleText,
                    const SizedBox(height: 4),
                    detailText,
                  ],
                ),
        );
      },
    );
  }
}

/// The icon names the destination; speech and long press explain the action.
class RoadDisplayButton extends StatelessWidget {
  const RoadDisplayButton({required this.controller, super.key});
  final RoadDisplayController controller;
  @override
  Widget build(BuildContext context) {
    final destination = controller.showroom ? '로드뷰' : '쇼룸뷰';
    return Tooltip(
      message: '$destination로 전환 · 화면만 변경',
      excludeFromSemantics: true,
      triggerMode: TooltipTriggerMode.longPress,
      child: OutlinedButton(
        key: const ValueKey('road-showroom-toggle'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          foregroundColor: const Color(0xFF14202B),
          backgroundColor: const Color(0xFFF4F6F8),
          side: const BorderSide(color: Color(0xFFD5DFE6)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: TextStyle(
            fontFamily: Theme.of(context).textTheme.labelLarge?.fontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        onPressed: controller.toggle,
        child: Semantics(
          label: '$destination로 전환',
          child: ExcludeSemantics(
            child: Icon(
              controller.showroom
                  ? Icons.add_road_rounded
                  : Icons.directions_car_rounded,
              size: 26,
            ),
          ),
        ),
      ),
    );
  }
}
