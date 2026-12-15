import "package:kovalink/src/features/settings/app_version_footer.dart";
import 'package:kovalink/src/models/vehicle_support_snapshot.dart';
import 'dart:io';
import 'package:kovalink/src/app/kova_theme.dart';
import 'dart:math' as math;
import 'package:kovalink/src/features/settings/install_guide_panel.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kovalink/src/app/kova_routes.dart';
import 'package:kovalink/src/features/settings/kova_info_screen.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/features/settings/kova_params_panel.dart';
import 'package:kovalink/src/features/settings/renderer_diagnostics_card.dart';
import 'package:kovalink/src/features/settings/vehicle_model_import.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';
import 'package:kovalink/src/widgets/readable_width.dart';

// Preserve the existing import API while keeping persistence UI-independent.
export 'package:kovalink/src/settings/app_settings.dart' show SettingsTab;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    required this.controller,
    this.vehicleModel,
    this.vehicleSupport,
    this.settings,
    this.library,
    this.modelPicker = pickModelFileWithSystemPicker,
    this.kovaParams,
    this.initialTab,
    this.onTabSelected,
    this.onOpenConnect,
    this.now,
    super.key,
  });

  final GatewayController controller;
  final ValueListenable<VehicleSupportSnapshot?>? vehicleSupport;
  final ValueListenable<VehicleModelLoadResult>? vehicleModel;

  /// App settings. Null shows only the read-only vehicle sections (used by
  /// older callers and tests).
  final SettingsController? settings;
  final VehicleModelLibrary? library;
  final ModelFilePicker modelPicker;

  /// kovapilot settings connection. Null = the screen owns one (no network
  /// until the user taps 연결).
  final KovaParamsController? kovaParams;

  /// Explicit routes win; otherwise restore the last locally saved tab.
  final SettingsTab? initialTab;

  /// Another tab was picked. The app replaces this page with that tab's
  /// route, so back from any tab goes to the drive screen. Null switches
  /// the tab in place (the screen used on its own, e.g. in tests).
  final ValueChanged<SettingsTab>? onTabSelected;

  /// Opens 장치 연결 from the vehicle settings header.
  final VoidCallback? onOpenConnect;

  /// Clock for "n초 전" labels (captures).
  final DateTime Function()? now;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

// Route replacement disposes the page. Retain presentation state only for
// this controller lifetime; no persistent settings or device state is stored.
class _SettingsViewMemory {
  final positions = <SettingsTab, double>{};
  final bucket = PageStorageBucket();
  final kova = KovaSettingsViewMemory();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static final _memories = Expando<_SettingsViewMemory>();
  late final _memory = _memories[widget.controller] ??= _SettingsViewMemory();
  late SettingsTab _tab = visibleSettingsTab(
    widget.initialTab ??
        widget.settings?.value.lastSettingsTab ??
        SettingsTab.app,
  );
  final _tabAnchors = {
    for (final tab in [
      SettingsTab.app,
      SettingsTab.kovapilot,
      SettingsTab.install,
    ])
      tab: GlobalKey(),
  };
  (SettingsTab, double, double)? _tabLayout;
  KovaParamsController? _ownedKova;
  late ScrollController _scroll = _newScroll(_tab);
  Map<SettingsTab, double> get _positions => _memory.positions;
  PageStorageBucket get _pageStorage => _memory.bucket;

  ScrollController _newScroll(SettingsTab tab) {
    final result = ScrollController(initialScrollOffset: _positions[tab] ?? 0);
    result.addListener(() {
      if (result.hasClients) _positions[tab] = result.offset;
    });
    return result;
  }

  KovaParamsController get _kova =>
      widget.kovaParams ?? (_ownedKova ??= KovaParamsController());

  @override
  void initState() {
    super.initState();
    // Named routes also become the last tab. Defer notifications until the
    // route has mounted, rather than updating app listeners during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _rememberTab(_tab);
    });
  }

  void _rememberTab(SettingsTab tab) {
    widget.settings?.update((s) => s.copyWith(lastSettingsTab: tab));
  }

  @override
  void dispose() {
    _scroll.dispose();
    _ownedKova?.dispose();
    super.dispose();
  }

  void _select(SettingsTab tab) {
    if (tab == _tab) return;
    _rememberTab(tab);
    final open = widget.onTabSelected;
    if (open != null) {
      open(tab);
    } else {
      _positions[_tab] = _scroll.hasClients ? _scroll.offset : 0;
      final previous = _scroll;
      setState(() {
        _tab = tab;
        _scroll = _newScroll(tab);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  /// The found comma's settings address; null before one is found.
  String? get _settingsAddress => widget.settings?.value.settingsEndpoint;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final vehicleModel = widget.vehicleModel;
    final settings = widget.settings;
    final modelPicker = widget.modelPicker;
    return AnimatedBuilder(
      animation: Listenable.merge([
        controller.status,
        ?vehicleModel,
        ?settings,
        _kova,
      ]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) => PageStorage(
          bucket: _pageStorage,
          child: Column(
            children: [
              _buildTabs(context, constraints.maxWidth),
              Expanded(
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: ListView(
                    key: PageStorageKey('settings-scroll-${_tab.name}'),
                    controller: _scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(
                      math.max(
                        16,
                        (constraints.maxWidth - readablePageWidth) / 2,
                      ),
                      8,
                      math.max(
                        16,
                        (constraints.maxWidth - readablePageWidth) / 2,
                      ),
                      32 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      if (_tab == SettingsTab.install)
                        const InstallGuidePanel()
                      else if (_tab == SettingsTab.kovapilot) ...[
                        const SizedBox(height: 10),
                        KovaParamsPanel(
                          onOpenConnect: widget.onOpenConnect,
                          onOpenInfo: () => KovaRoutes.open(
                            context,
                            KovaInfoScreen.route(
                              gateway: controller,
                              kova: _kova,
                              address: _settingsAddress,
                              vehicleSupport: widget.vehicleSupport,
                            ),
                          ),
                          settings: settings,
                          viewMemory: _memory.kova,
                          gateway: controller,
                          controller: _kova,
                          address: _settingsAddress,
                          now: widget.now,
                        ),
                      ] else if (settings != null) ...[
                        _DisplaySection(settings: settings),
                        _LayerSection(settings: settings),
                        _ShowroomSection(settings: settings),
                        _DemoSection(
                          settings: settings,
                          controller: controller,
                        ),
                        _AutoConnectSection(settings: settings),
                        if (widget.library != null)
                          _VehicleModelSection(
                            settings: settings,
                            library: widget.library!,
                            current:
                                vehicleModel?.value ??
                                VehicleModelLoadResult.bundledDefault,
                            picker: modelPicker,
                            vehicleName: widget
                                .vehicleSupport
                                ?.value
                                ?.vehicleInfo
                                ?.selectedVehicleName,
                          ),
                        const DiagnosticsEntry(),
                        if (settings.storageError case final error?)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              error,
                              style: const TextStyle(
                                color: Color(0xFF976000),
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ] else
                        VehicleModelCard(
                          result:
                              vehicleModel?.value ??
                              VehicleModelLoadResult.bundledDefault,
                        ),
                      if (_tab == SettingsTab.app) const AppVersionFooter(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabs(BuildContext context, double availableWidth) {
    final colors = Theme.of(context).colorScheme;
    final inset = math.max(12.0, (availableWidth - readablePageWidth) / 2);
    final width = math.max(0.0, availableWidth - inset * 2);
    final style = Theme.of(
      context,
    ).textTheme.labelLarge!.copyWith(fontSize: 14, fontWeight: FontWeight.w700);
    const items = [
      (SettingsTab.app, '앱'),
      (SettingsTab.kovapilot, 'kovapilot'),
      (SettingsTab.install, '설치 안내'),
    ];
    var minimumWidth = 88.0;
    for (final (_, label) in items) {
      final measure = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      minimumWidth = math.max(minimumWidth, measure.width + 16);
      measure.dispose();
    }
    final itemWidth = math.max(minimumWidth, (width - 8) / 3);
    final layout = (_tab, width, itemWidth);
    if (_tabLayout != layout) {
      _tabLayout = layout;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _tabLayout != layout) return;
        final anchor = _tabAnchors[layout.$1]?.currentContext;
        if (anchor != null) Scrollable.ensureVisible(anchor, alignment: .5);
      });
    }
    return Material(
      color: colors.surface,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: inset, vertical: 4),
        child: SingleChildScrollView(
          key: const ValueKey('settings-tabs'),
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (tab, label) in items) ...[
                if (tab != SettingsTab.app) const SizedBox(width: 4),
                SizedBox(
                  key: _tabAnchors[tab],
                  width: itemWidth,
                  child: Semantics(
                    selected: _tab == tab,
                    child: TextButton(
                      key: ValueKey('settings-tab-${tab.name}'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        backgroundColor: _tab == tab
                            ? colors.primary.withValues(alpha: .12)
                            : Colors.transparent,
                        foregroundColor: _tab == tab
                            ? KovaTheme.accentText
                            : colors.onSurfaceVariant,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        textStyle: style.copyWith(
                          fontWeight: _tab == tab
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      onPressed: () => _select(tab),
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8, top: 18),
    child: Text(
      title,
      style: const TextStyle(
        color: Color(0xFF62717F),
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    super.key,
  });

  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  Future<void> _choose(BuildContext context) async {
    final selected = await showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.75,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                for (final (option, text) in options)
                  ListTile(
                    title: Text(text),
                    selected: option == value,
                    trailing: option == value
                        ? const Icon(Icons.check_rounded)
                        : null,
                    onTap: () => Navigator.of(context).pop(option),
                  ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected != null && selected != value) onChanged(selected);
  }

  @override
  Widget build(BuildContext context) {
    final current = options.firstWhere((option) => option.$1 == value).$2;
    return ListTile(
      title: Text(label),
      subtitle: Text(
        current,
        style: const TextStyle(color: KovaTheme.accentText),
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => _choose(context),
    );
  }
}

class _DisplaySection extends StatelessWidget {
  const _DisplaySection({required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final value = settings.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 12, 4, 0),
          child: Text('이 휴대폰의 표시 설정입니다. 차량 제어 설정은 바뀌지 않습니다.'),
        ),
        const _SectionTitle('화면 및 표시'),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text('로드뷰는 새 후방 시점을 사용합니다. 밝기는 기기 밝기가 아닌 앱의 주행 화면만 조절합니다.'),
        ),
        Card(
          child: Column(
            children: [
              const ListTile(
                title: Text('로드뷰 시점'),
                subtitle: Text('새 로드뷰 · 후방 시점'),
              ),
              _Choice<SceneTheme>(
                key: const ValueKey('setting-scene-theme'),
                label: '로드뷰 밝기 테마',
                value: value.sceneTheme == SceneTheme.night
                    ? SceneTheme.night
                    : SceneTheme.clear,
                options: const [
                  (SceneTheme.clear, '밝게'),
                  (SceneTheme.night, '어둡게'),
                ],
                onChanged: (v) =>
                    settings.update((s) => s.copyWith(sceneTheme: v)),
              ),
              _Choice<SpeedUnit>(
                key: const ValueKey('setting-unit'),
                label: '속도 단위',
                value: value.speedUnit,
                options: const [
                  (SpeedUnit.kph, 'km/h'),
                  (SpeedUnit.mph, 'mph'),
                ],
                onChanged: (v) =>
                    settings.update((s) => s.copyWith(speedUnit: v)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.brightness_6_outlined, size: 20),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            '로드뷰 밝기',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text('${(value.brightness * 100).round()}%'),
                      ],
                    ),
                    Slider(
                      key: const ValueKey('setting-brightness'),
                      value: value.brightness,
                      min: AppSettings.minBrightness,
                      divisions: 6,
                      label: '${(value.brightness * 100).round()}%',
                      onChanged: (v) =>
                          settings.update((s) => s.copyWith(brightness: v)),
                    ),
                  ],
                ),
              ),
              SwitchListTile(
                key: const ValueKey('setting-keep-settings-screen-on'),
                title: const Text('설정 화면 자동 꺼짐 방지'),
                value: value.keepSettingsScreenOn,
                onChanged: (on) => settings.update(
                  (s) => s.copyWith(keepSettingsScreenOn: on),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ShowroomSection extends StatelessWidget {
  const _ShowroomSection({required this.settings});
  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final value = settings.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('정차 쇼룸'),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text('쇼룸 화질만 바뀝니다. 주행 로드뷰는 경량 렌더러를 사용합니다.'),
        ),
        Card(
          child: Column(
            children: [
              _Choice<RenderQuality>(
                key: const ValueKey('setting-render-quality'),
                label: '쇼룸 화질',
                value: value.renderQuality,
                options: const [
                  (RenderQuality.auto, '자동'),
                  (RenderQuality.high, '고품질'),
                  (RenderQuality.saver, '절약'),
                ],
                onChanged: (v) =>
                    settings.update((s) => s.copyWith(renderQuality: v)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LayerSection extends StatelessWidget {
  const _LayerSection({required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final value = settings.value;
    Widget toggle(
      String key,
      String title,
      bool current,
      AppSettings Function(AppSettings, bool) apply,
    ) => SwitchListTile(
      key: ValueKey('setting-$key'),
      title: Text(title),
      value: current,
      onChanged: (on) => settings.update((s) => apply(s, on)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('로드뷰 표시 항목'),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            '차선·주변 객체·모델 예측 경로는 주행 로드뷰에만 적용됩니다. 차선 변경 조건은 좌우 차선의 색으로 표시하며 안전을 보장하지 않습니다. 경로는 모델의 예측이며 제어 명령이나 안전 통로를 뜻하지 않습니다. 카메라 합성 화면과 쇼룸에는 적용되지 않습니다.',
          ),
        ),
        Card(
          child: Column(
            children: [
              toggle(
                'lanes',
                '차선',
                value.showLanes,
                (s, on) => s.copyWith(showLanes: on),
              ),
              toggle(
                'objects',
                '주변 객체·거리 표시',
                value.showObjects,
                (s, on) => s.copyWith(showObjects: on),
              ),
              toggle(
                'path',
                '모델 예측 경로',
                value.showPath,
                (s, on) => s.copyWith(showPath: on),
              ),
              toggle(
                'navigation',
                '로드뷰 네비 카드 표시',
                value.showNavigation,
                (s, on) => s.copyWith(showNavigation: on),
              ),
              toggle(
                'hud',
                '속도·설정속도·제한속도',
                value.showHud,
                (s, on) => s.copyWith(showHud: on),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DemoSection extends StatelessWidget {
  const _DemoSection({required this.settings, required this.controller});

  final SettingsController settings;
  final GatewayController controller;

  @override
  Widget build(BuildContext context) {
    final value = settings.value;
    final live =
        controller.mode == GatewayMode.live ||
        controller.mode == GatewayMode.connecting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('데모'),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                key: const ValueKey('setting-demo'),
                title: const Text('데모 모드'),
                subtitle: live
                    ? const Text('차에 연결된 동안에는 데모가 나오지 않아요.')
                    : const Text('차 없이 예시 주행을 보여 줘요.'),
                value: value.demoMode,
                onChanged: (on) =>
                    settings.update((s) => s.copyWith(demoMode: on)),
              ),
              _Choice<DemoRoute>(
                key: const ValueKey('setting-demo-route'),
                label: '데모 경로',
                value: value.demoRoute,
                options: const [
                  (DemoRoute.city, '도심'),
                  (DemoRoute.highway, '고속도로'),
                ],
                onChanged: (v) =>
                    settings.update((s) => s.copyWith(demoRoute: v)),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ],
    );
  }
}

class _AutoConnectSection extends StatelessWidget {
  const _AutoConnectSection({required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('자동 연결'),
        Card(
          child: SwitchListTile(
            key: const ValueKey('setting-auto-connect'),
            title: const Text('콤마 자동으로 찾기'),
            subtitle: const Text('같은 와이파이나 핫스팟에 있는 콤마를 찾아서 연결해요.'),
            value: settings.value.autoConnect,
            onChanged: (on) =>
                settings.update((s) => s.copyWith(autoConnect: on)),
          ),
        ),
      ],
    );
  }
}

class _VehicleModelSection extends StatefulWidget {
  const _VehicleModelSection({
    required this.settings,
    required this.library,
    required this.current,
    required this.picker,
    this.vehicleName,
  });

  final SettingsController settings;
  final VehicleModelLibrary library;
  final VehicleModelLoadResult current;
  final ModelFilePicker picker;

  /// Car recognized by openpilot (carFingerprint); drives automatic choice.
  final String? vehicleName;

  @override
  State<_VehicleModelSection> createState() => _VehicleModelSectionState();
}

class _VehicleModelSectionState extends State<_VehicleModelSection> {
  List<VehicleModelEntry> _entries = const [];

  @override
  void initState() {
    super.initState();
    widget.library.revision.addListener(_refresh);
    widget.library.list().then((entries) {
      if (mounted) setState(() => _entries = entries);
    });
  }

  @override
  void dispose() {
    widget.library.revision.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() => _entries = widget.library.cachedEntries);
  }

  Future<void> _import() async {
    await VehicleModelImportFlow.run(
      context,
      library: widget.library,
      settings: widget.settings,
      picker: widget.picker,
    );
  }

  Future<void> _delete(VehicleModelEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('이 모델을 지울까요?'),
        content: Text(entry.manifest.displayName),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const ValueKey('model-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.library.delete(entry.id);
    if (widget.settings.value.vehicleModelId == entry.id) {
      await widget.settings.update((s) => s.copyWith(clearVehicleModel: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final automatic = widget.settings.value.vehicleModelId == null;
    final selected = VehicleModelLibrary.effectiveModelId(
      selectedModelId: widget.settings.value.vehicleModelId,
      vehicleName: widget.vehicleName,
    );
    String? automaticName;
    for (final entry in _entries) {
      if (entry.id == selected) automaticName = entry.manifest.displayName;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('화면에 표시할 차량'),
        VehicleModelCard(result: widget.current),
        Card(
          child: Builder(
            builder: (context) {
              final list = _entries;
              return Column(
                children: [
                  ListTile(
                    key: const ValueKey('model-auto'),
                    leading: const SizedBox(
                      width: 72,
                      height: 48,
                      child: Icon(Icons.directions_car_outlined),
                    ),
                    title: const Text('인식된 차량에 맞추기'),
                    subtitle: Text(
                      automatic && automaticName != null
                          ? '지금: $automaticName'
                          : 'ID.4 등 MEB 차량은 ID.4 모델로 보여 줘요',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    selected: automatic,
                    onTap: () => widget.settings.update(
                      (s) => s.copyWith(clearVehicleModel: true),
                    ),
                    trailing: automatic
                        ? const Icon(
                            Icons.check_circle,
                            color: Color(0xFF087E8B),
                          )
                        : null,
                  ),
                  const Divider(height: 1),
                  for (final entry in list)
                    ListTile(
                      key: ValueKey('model-${entry.id}'),
                      leading: SizedBox(
                        width: 72,
                        height: 48,
                        child: VehicleModelPreview(entry: entry),
                      ),
                      title: Text(entry.manifest.displayName),
                      subtitle: Text(
                        '${entry.builtIn ? '기본 모델' : '가져온 모델'} · ${entry.manifest.license ?? '라이선스 없음'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      selected: !automatic && entry.id == selected,
                      onTap: () => widget.settings.update(
                        (s) => s.copyWith(vehicleModelId: entry.id),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!automatic && entry.id == selected)
                            const Icon(
                              Icons.check_circle,
                              color: Color(0xFF087E8B),
                            ),
                          if (!entry.builtIn)
                            IconButton(
                              key: ValueKey('model-delete-${entry.id}'),
                              tooltip: '삭제',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _delete(entry),
                            ),
                        ],
                      ),
                    ),
                  const Divider(height: 1),
                  ListTile(
                    key: const ValueKey('model-import'),
                    leading: const Icon(Icons.file_download_outlined),
                    title: const Text('모델 파일 가져오기'),
                    subtitle: const Text('.kovamodel 파일'),
                    onTap: _import,
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Small preview: the pack's preview.png if present, otherwise the built-in
/// renderer drawing the pack's size and paint.
class VehicleModelPreview extends StatelessWidget {
  const VehicleModelPreview({required this.entry, super.key});

  final VehicleModelEntry entry;

  @override
  Widget build(BuildContext context) {
    final preview = entry.previewPath;
    if (preview != null && !kIsWeb) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(File(preview), fit: BoxFit.cover),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final profile = EgoVehicleProfile.fromManifest(entry.manifest);
          final base = SceneDirector().update(
            RoadScene.idle,
            constraints.biggest,
            vehicle: profile,
          );
          return CustomPaint(
            painter: RoadWorldPainter(
              scene: RoadScene.idle,
              vehicle: profile,
              theme: SceneTheme.overcast,
              layers: const SceneLayers(scenery: false),
              viewpoint: SceneViewpoint.chase,
              director: SceneDirector.showroomFrame(
                base,
                constraints.biggest,
                profile,
                1,
              ),
            ),
          );
        },
      ),
    );
  }
}

class VehicleModelCard extends StatelessWidget {
  const VehicleModelCard({required this.result, super.key});

  final VehicleModelLoadResult result;

  @override
  Widget build(BuildContext context) {
    final manifest = result.manifest;
    final dimensions = result.profile.dimensions;
    String meters(double value) => value.toStringAsFixed(2);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: Color(manifest.appearance.paintArgb),
                    shape: BoxShape.circle,
                    border: Border.all(color: Color(0xFF62717F)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    manifest.displayName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '길이 ${meters(dimensions.length)} m   폭 ${meters(dimensions.width)} m'
              '   높이 ${meters(dimensions.height)} m'
              '   축간거리 ${meters(dimensions.wheelbase)} m',
              style: const TextStyle(color: Color(0xFF62717F), fontSize: 12),
            ),
            for (final warning in result.warnings) ...[
              const SizedBox(height: 6),
              Text(
                warning,
                style: const TextStyle(color: Color(0xFF976000), fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
