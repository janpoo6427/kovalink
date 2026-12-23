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
import 'package:kovalink/src/features/settings/kovaweb_tab.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/features/settings/renderer_diagnostics_card.dart';
import 'package:kovalink/src/features/settings/vehicle_model_import.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/auto_connect_controller.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';
import 'package:kovalink/src/services/bev_feed.dart';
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
    this.onOpenCanSetup,
    this.onOpenRoadView,
    this.bev,
    this.link,
    this.autoConnect,
    this.kovawebCookies,
    this.kovawebSurfaceFactory,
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
  /// route. kovalink_mockup_1217 (janpoo 12/17 21:50, 승인 시안 01): the
  /// 앱 tab is the summary and the other tabs are its detail screens, so back
  /// from 콤마 설정 웹 or 설치 안내 comes to the summary first, then the drive
  /// screen. Null switches the tab in place (the screen used on its own,
  /// e.g. in tests).
  final ValueChanged<SettingsTab>? onTabSelected;

  /// Opens 장치 연결 (내 콤마 card, bottom bar 연결).
  final VoidCallback? onOpenConnect;

  /// Opens 차량 CAN 신호 설정. Null hides the entry.
  final VoidCallback? onOpenCanSetup;

  /// Native bird's-eye view, for its switches; null or unavailable hides them.
  final BevFeed? bev;

  /// Bottom bar 로드뷰: back to the drive screen. Null pops this page when
  /// there is one under it.
  final VoidCallback? onOpenRoadView;

  /// kovalink_webtab_1217: the kovapilot tab is the picked comma's kovaweb
  /// (registered comma and its session). Null: registrations only.
  final CommaLink? link;

  /// '접속 시도' without an address runs its search once (지금 찾기).
  final AutoConnectController? autoConnect;

  /// Whose kovaweb cookies the web view keeps; null = one of this screen's.
  final KovawebCookieKeeper? kovawebCookies;

  /// The web view (tests pass a fake); null = the platform's, if any.
  final KovawebSurfaceFactory? kovawebSurfaceFactory;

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
}

/// kovalink_mockup_1217: the 앱 tab's two screens, the summary (시안 01) and
/// 더 많은 앱 설정 (the settings that left the summary).
enum _AppView { home, more }

class _SettingsScreenState extends State<SettingsScreen> {
  static final _memories = Expando<_SettingsViewMemory>();
  late final _memory = _memories[widget.controller] ??= _SettingsViewMemory();
  late SettingsTab _tab = visibleSettingsTab(
    widget.initialTab ??
        widget.settings?.value.lastSettingsTab ??
        SettingsTab.app,
  );
  _AppView _view = _AppView.home;
  KovaParamsController? _ownedKova;
  late ScrollController _scroll = _newScroll(_tab);
  final _moreScroll = ScrollController();
  Map<SettingsTab, double> get _positions => _memory.positions;
  PageStorageBucket get _pageStorage => _memory.bucket;

  ScrollController _newScroll(SettingsTab tab) {
    final result = ScrollController(initialScrollOffset: _positions[tab] ?? 0);
    result.addListener(() {
      if (result.hasClients) _positions[tab] = result.offset;
    });
    return result;
  }

  // kovalink_review_fixes (L1): a screen on its own reads only, like the app's.
  KovaParamsController get _kova =>
      widget.kovaParams ??
      (_ownedKova ??= KovaParamsController(readOnly: true));

  // kovalink_webtab_1217: the kovapilot tab's kovaweb.
  late final _kovawebTarget = KovawebTargetWatch(
    link: widget.link,
    settings: widget.settings,
  );
  KovawebCookieKeeper? _ownedCookies;
  KovawebCookieKeeper get _kovawebCookies =>
      widget.kovawebCookies ??
      (_ownedCookies ??= (KovawebCookieKeeper(
        settings: widget.settings,
        stores: defaultKovawebStores(),
      )..watch()));
  late final KovawebSurfaceFactory? _kovawebSurface =
      widget.kovawebSurfaceFactory ?? defaultKovawebSurfaceFactory();

  @override
  void initState() {
    super.initState();
    // kova_gwlight_1222: the comma's settings are read while this is open.
    _kova.watch();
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
  void didUpdateWidget(SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // kova_gwlight_1222: the watch follows the controller this screen shows.
    if (!identical(oldWidget.kovaParams, widget.kovaParams)) {
      (oldWidget.kovaParams ?? _ownedKova)?.unwatch();
      _kova.watch();
    }
  }

  @override
  void dispose() {
    _kova.unwatch(); // kova_gwlight_1222
    _scroll.dispose();
    _moreScroll.dispose();
    _ownedKova?.dispose();
    _kovawebTarget.dispose();
    _ownedCookies?.dispose();
    super.dispose();
  }

  void _select(SettingsTab tab) {
    if (tab == _tab) {
      if (_view != _AppView.home) setState(() => _view = _AppView.home);
      return;
    }
    _rememberTab(tab);
    final open = widget.onTabSelected;
    if (open != null) {
      open(tab);
    } else {
      _positions[_tab] = _scroll.hasClients ? _scroll.offset : 0;
      final previous = _scroll;
      setState(() {
        _tab = tab;
        _view = _AppView.home;
        _scroll = _newScroll(tab);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  /// kovalink_mockup_1217: the summary (시안 01) is the only screen the
  /// system back leaves; from a detail screen it comes back here first.
  bool get _atHome => _tab == SettingsTab.app && _view == _AppView.home;

  void _back() {
    if (_tab != SettingsTab.app) {
      _select(SettingsTab.app);
    } else if (_view != _AppView.home) {
      setState(() => _view = _AppView.home);
    }
  }

  void _showMore() {
    if (_tab == SettingsTab.app && _view != _AppView.more) {
      setState(() => _view = _AppView.more);
    }
  }

  /// Bottom bar 설정: the summary; on it, back to its top.
  void _goHome() {
    if (!_atHome) return _back();
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  /// Bottom bar 로드뷰: the drive screen under settings.
  void _openRoadView() {
    final open = widget.onOpenRoadView;
    if (open != null) return open();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.popUntil((route) => route.isFirst);
  }

  void _openDiagnostics(BuildContext context) =>
      KovaRoutes.open(context, RendererDiagnosticsPage.route());

  /// 앱 정보: the version and build that ended the 앱 tab before.
  void _openAppInfo(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          key: const ValueKey('settings-app-info'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                '앱 정보',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const AppVersionFooter(),
          ],
        ),
      ),
    ),
  );

  String get _detailTitle => switch (_tab) {
    SettingsTab.app => '더 많은 앱 설정',
    SettingsTab.session || SettingsTab.kovapilot => '콤마 설정 웹',
    SettingsTab.install => '설치 안내',
  };

  String get _detailSubtitle => switch (_tab) {
    SettingsTab.app => '자동 연결 · 표시 항목 · 쇼룸 화질 · 차량 모델 · 데모 · 진단',
    SettingsTab.session || SettingsTab.kovapilot => '콤마가 내주는 설정 웹을 앱 안에서 열어요.',
    SettingsTab.install => 'kovapilot을 콤마에 설치하는 방법이에요.',
  };

  /// The found comma's settings address; null before one is found.
  String? get _settingsAddress => widget.settings?.value.settingsEndpoint;

  void _openInfo(BuildContext context) => KovaRoutes.open(
    context,
    KovaInfoScreen.route(
      gateway: widget.controller,
      kova: _kova,
      address: _settingsAddress,
      vehicleSupport: widget.vehicleSupport,
    ),
  );

  /// kovalink_webtab_1217 (janpoo 12/17 10:03): the kovapilot tab is the
  /// comma's settings web (kovaweb) inside the app, or why not and '접속
  /// 시도'. The settings list that only looked changeable is gone from
  /// here. kovaweb_fullview_1218 (janpoo 12/18 07:47): the tab draws the
  /// screen's one bar (back to the summary, the title, 다시 열기 · 장치
  /// 연결 · Git·차량 정보) and the page fills everything under it.
  Widget _kovawebBody(BuildContext context, EdgeInsets padding) {
    final auto = widget.autoConnect;
    Widget tab(BuildContext context) => KovawebTab(
      title: _detailTitle,
      onBack: _back,
      target: _kovawebTarget,
      cookies: _kovawebCookies,
      surfaceFactory: _kovawebSurface,
      onConnectAttempt: auto?.retryNow,
      autoConnectOff: auto != null && !auto.enabled,
      onOpenConnect: widget.onOpenConnect,
      onOpenInfo: () => _openInfo(context),
      scrollController: _scroll,
      scrollKey: PageStorageKey(
        'settings-scroll-${SettingsTab.kovapilot.name}',
      ),
      padding: padding,
    );
    return auto == null
        ? tab(context)
        : AnimatedBuilder(
            animation: auto,
            builder: (context, _) => tab(context),
          );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final vehicleModel = widget.vehicleModel;
    final settings = widget.settings;
    return AnimatedBuilder(
      animation: Listenable.merge([
        controller.status,
        ?vehicleModel,
        ?settings,
        _kova,
      ]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final side = math.max(
            16.0,
            (constraints.maxWidth - readablePageWidth) / 2,
          );
          // The bottom bar keeps the home indicator inset itself.
          final padding = EdgeInsets.fromLTRB(side, 8, side, 32);
          // Keep the app navigation available below the comma's own web
          // navigation. The app bar alone owns the system bottom inset.
          final web = _tab == SettingsTab.kovapilot;
          return PopScope(
            canPop: _atHome,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _back();
            },
            child: PageStorage(
              bucket: _pageStorage,
              child: Column(
                children: [
                  if (!_atHome && !web)
                    _DetailHeader(
                      title: _detailTitle,
                      subtitle: _detailSubtitle,
                      inset: side,
                      onBack: _back,
                    ),
                  Expanded(
                    child: web
                        ? MediaQuery.removePadding(
                            context: context,
                            removeBottom: true,
                            child: _kovawebBody(context, padding),
                          )
                        : _list(context, padding),
                  ),
                  _SettingsNavBar(
                    inset: side,
                    onConnect: widget.onOpenConnect,
                    onRoadView: _openRoadView,
                    onSettings: _goHome,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _list(BuildContext context, EdgeInsets padding) {
    final more = _tab == SettingsTab.app && _view == _AppView.more;
    final scroll = more ? _moreScroll : _scroll;
    final List<Widget> children;
    if (_tab == SettingsTab.install) {
      children = const [InstallGuidePanel()];
    } else if (more) {
      children = _moreChildren(context);
    } else {
      children = _homeChildren(context);
    }
    return Scrollbar(
      controller: scroll,
      thumbVisibility: true,
      child: ListView(
        key: PageStorageKey(
          more ? 'settings-scroll-app-more' : 'settings-scroll-${_tab.name}',
        ),
        controller: scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: padding,
        children: children,
      ),
    );
  }

  /// kovalink_mockup_1217 (janpoo 12/17 21:46·21:50, 승인 시안 01): the
  /// summary — 내 콤마, 콤마 설정 웹 열기, the three 화면과 로드뷰 settings
  /// people change most, then 더 많은 앱 설정 with 설치 안내 · 진단 · 앱 정보.
  /// Every other setting is on 더 많은 앱 설정 with the same key and value.
  List<Widget> _homeChildren(BuildContext context) {
    final settings = widget.settings;
    if (settings == null) {
      // Without app settings (older callers, tests): still the way to 콤마
      // 설정 웹 and the links, as the tab bar was before.
      return [
        _OpenKovawebButton(onPressed: () => _select(SettingsTab.kovapilot)),
        _MoreCard(
          onOpenInstall: () => _select(SettingsTab.install),
          onOpenDiagnostics: () => _openDiagnostics(context),
          onOpenAppInfo: () => _openAppInfo(context),
        ),
        const SizedBox(height: 12),
        VehicleModelCard(
          result:
              widget.vehicleModel?.value ??
              VehicleModelLoadResult.bundledDefault,
        ),
        const AppVersionFooter(),
      ];
    }
    return [
      const _PageHeading(title: '앱 설정', subtitle: '이 휴대폰의 화면과 연결을 관리해요.'),
      _ConnectionCard(
        controller: widget.controller,
        settings: settings,
        link: widget.link,
        onOpenConnect: widget.onOpenConnect,
      ),
      _OpenKovawebButton(onPressed: () => _select(SettingsTab.kovapilot)),
      _DisplaySummarySection(settings: settings),
      _MoreCard(
        onOpenMore: _showMore,
        onOpenInstall: () => _select(SettingsTab.install),
        onOpenDiagnostics: () => _openDiagnostics(context),
        onOpenAppInfo: () => _openAppInfo(context),
      ),
      if (settings.storageError case final error?) _StorageError(error),
    ];
  }

  /// 더 많은 앱 설정: what the 앱 tab had after 화면과 로드뷰, in the same
  /// order, plus 콤마 자동으로 찾기 (from the 내 콤마 card) and 로드뷰 시점·밝기
  /// (from 화면과 로드뷰). It ends with the version, as the 앱 tab did.
  List<Widget> _moreChildren(BuildContext context) {
    final settings = widget.settings;
    if (settings == null) return _homeChildren(context);
    return [
      _ConnectionOptions(settings: settings),
      if (widget.onOpenCanSetup case final open?)
        _BirdsEyeSection(
          settings: settings,
          bev: widget.bev,
          onOpenCanSetup: open,
        ),
      _RoadViewScreenSection(settings: settings),
      _LayerSection(settings: settings),
      _ShowroomSection(settings: settings),
      _DemoSection(settings: settings, controller: widget.controller),
      if (widget.library case final library?)
        _VehicleModelSection(
          settings: settings,
          library: library,
          current:
              widget.vehicleModel?.value ??
              VehicleModelLoadResult.bundledDefault,
          picker: widget.modelPicker,
        ),
      const DiagnosticsEntry(),
      if (settings.storageError case final error?) _StorageError(error),
      const AppVersionFooter(),
    ];
  }
}

/// kovalink_mockup_1217: a detail screen's title and the way back to the
/// summary (시안 03 '‹ 조향·차선'). The system back does the same.
class _DetailHeader extends StatelessWidget {
  const _DetailHeader({
    required this.title,
    required this.subtitle,
    required this.inset,
    required this.onBack,
  });

  final String title;
  final String subtitle;
  final double inset;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // The header stays a header at large text (2x at most, title in two
    // lines, the line under it in one), so the body keeps its viewport on a
    // short landscape phone; the body itself scales fully.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 2,
      child: Material(
        key: const ValueKey('settings-detail-header'),
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: EdgeInsets.fromLTRB(math.max(4.0, inset - 12), 6, inset, 6),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('settings-back'),
                tooltip: '앱 설정으로 돌아가기',
                icon: const Icon(Icons.chevron_left_rounded, size: 30),
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                onPressed: onBack,
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        key: const ValueKey('settings-detail-title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: KovaTheme.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// kovalink_mockup_1217: 시안 01's bottom bar. 연결 = the existing 장치 연결
/// page, 로드뷰 = the drive screen under settings, 설정 = this summary. One
/// node per item with its selected state; 48 px; large text shrinks the label
/// to the item's width instead of clipping it.
class _SettingsNavBar extends StatelessWidget {
  const _SettingsNavBar({
    required this.inset,
    required this.onConnect,
    required this.onRoadView,
    required this.onSettings,
  });

  final double inset;
  final VoidCallback? onConnect;
  final VoidCallback onRoadView;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final style = Theme.of(
      context,
    ).textTheme.labelLarge!.copyWith(fontSize: 14);
    Widget item(
      String key,
      String label,
      VoidCallback? onPressed, {
      bool selected = false,
      String? tooltip,
    }) {
      Widget button = TextButton(
        key: ValueKey('settings-nav-$key'),
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          backgroundColor: selected ? KovaTheme.accentTint : Colors.transparent,
          foregroundColor: selected
              ? KovaTheme.accentText
              : colors.onSurfaceVariant,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KovaTheme.panelRadius),
          ),
          textStyle: style.copyWith(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        onPressed: onPressed,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label, maxLines: 1, softWrap: false),
        ),
      );
      if (tooltip != null) button = Tooltip(message: tooltip, child: button);
      return Expanded(
        child: MergeSemantics(
          child: Semantics(selected: selected, child: button),
        ),
      );
    }

    // The items line up with the cards above them (the readable width).
    final side = inset;
    // A bar stays a bar at large text: labels at 2x at most (the body scales
    // fully), shrinking further to the item's width rather than clipping.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 2,
      child: Material(
        key: const ValueKey('settings-nav'),
        color: colors.surface,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: KovaTheme.divider)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: side),
              child: Row(
                children: [
                  item('connect', '연결', onConnect),
                  const SizedBox(width: 6),
                  item(
                    'road-view',
                    '로드뷰',
                    onRoadView,
                    tooltip: KovaRoutes.backToDrive,
                  ),
                  const SizedBox(width: 6),
                  item('settings', '설정', onSettings, selected: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// kovalink_mockup_1217: 시안 01 '더 많은 앱 설정' — the settings that left the
/// summary behind one row — and 설치 안내 · 진단 · 앱 정보 as links under it.
class _MoreCard extends StatelessWidget {
  const _MoreCard({
    this.onOpenMore,
    required this.onOpenInstall,
    required this.onOpenDiagnostics,
    required this.onOpenAppInfo,
  });

  /// Null (no app settings): the links only.
  final VoidCallback? onOpenMore;
  final VoidCallback onOpenInstall;
  final VoidCallback onOpenDiagnostics;
  final VoidCallback onOpenAppInfo;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final onOpenMore = this.onOpenMore;
    Widget link(String key, String label, VoidCallback onPressed) => TextButton(
      key: ValueKey('settings-open-$key'),
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
      onPressed: onPressed,
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Card(
        key: const ValueKey('settings-more-card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (onOpenMore != null) ...[
              ListTile(
                key: const ValueKey('settings-open-more'),
                title: Text(
                  '더 많은 앱 설정',
                  style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                subtitle: const Text('자동 연결 · 표시 항목 · 쇼룸 화질 · 차량 모델 · 데모'),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: KovaTheme.accentText,
                ),
                onTap: onOpenMore,
              ),
              const Divider(indent: 20, endIndent: 20),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  link('install', '설치 안내', onOpenInstall),
                  const _Dot(),
                  link('diagnostics', '진단', onOpenDiagnostics),
                  const _Dot(),
                  link('app-info', '앱 정보', onOpenAppInfo),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: Text('·', style: TextStyle(color: KovaTheme.muted)),
  );
}

class _StorageError extends StatelessWidget {
  const _StorageError(this.error);

  final String error;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Text(
      error,
      style: const TextStyle(color: KovaTheme.warning, fontSize: 13),
    ),
  );
}

/// kovalink_unified_ui_1217: the page title and line under it, as kovaweb's
/// .kw-page-heading (token headline).
class _PageHeading extends StatelessWidget {
  const _PageHeading({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              key: const ValueKey('settings-app-heading'),
              style: text.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -.8,
                height: 1.2,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: text.bodyMedium?.copyWith(
              color: KovaTheme.muted,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8, top: 22),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: const TextStyle(
          color: KovaTheme.muted,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          letterSpacing: .2,
        ),
      ),
    ),
  );
}

/// The sentence under a section title. [strong] keeps safety wording in ink.
class _SectionNote extends StatelessWidget {
  const _SectionNote(this.text, {this.strong = false});

  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
    child: Text(
      text,
      style: TextStyle(
        color: strong ? KovaTheme.ink : KovaTheme.muted,
        fontSize: 13,
        height: 1.45,
      ),
    ),
  );
}

/// kovalink_unified_ui_1217 review (checker 17:13): the 내 콤마 card's line.
/// [saved] is what this phone stores, preferred first. CommaLink.registered
/// is null both with nothing saved and while a live session is with another
/// comma, so the card tells those apart from the saved list and the pin of
/// the comma live now ([live], [livePin]; see [liveSession]). Without a
/// CommaLink, or while nothing is live, the saved list alone is shown.
@visibleForTesting
String connectionCommaLine(
  List<RegisteredComma> saved, {
  bool live = false,
  GatewayPin? livePin,
}) {
  if (saved.isEmpty) {
    return live ? '등록한 콤마가 아직 없어요. 지금 연결은 등록 안 된 콤마예요.' : '등록한 콤마가 아직 없어요.';
  }
  final more = saved.length > 1 ? ' 외 ${saved.length - 1}대' : '';
  final head = '등록한 콤마 · ${saved.first.endpoints.displayName}$more';
  if (!live || saved.first.pin == livePin) return head;
  return saved.any((comma) => comma.pin == livePin)
      ? '$head · 지금 연결은 등록한 다른 콤마'
      : '$head · 지금 연결은 등록 안 된 콤마';
}

/// kovalink_unified_ui_1217 review 2 (checker 18:10): the session of the
/// comma the telemetry is live to now, else null. A CommaLink keeps its
/// session after the connection ends (GatewayController.disconnect and a
/// dropped socket change only the telemetry, a failed open keeps the last
/// one), so the session alone does not say what is connected: it counts
/// only while the badge reads 연결됨 and the live address is the session's
/// comma (GatewaySession.covers, the check the telemetry opens through).
@visibleForTesting
GatewaySession? liveSession(
  GatewayController controller,
  GatewaySession? session,
) {
  final endpoint = controller.connectedEndpoint;
  if (session == null ||
      session.isClosed ||
      controller.mode != GatewayMode.live ||
      endpoint == null) {
    return null;
  }
  final uri = Uri.tryParse(endpoint);
  return uri != null && session.covers(uri) ? session : null;
}

/// kovalink_unified_ui_1217: 연결 상태 first. It reads what the app
/// already holds (the telemetry connection and the registered comma) and
/// sends nothing. 장치 연결 관리 is the existing 장치 연결 page.
/// kovalink_mockup_1217: as 시안 01, the card is 연결 상태 · 내 콤마 · 장치 연결
/// 관리 only; 콤마 자동으로 찾기 (the same setting) is on 더 많은 앱 설정.
class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({
    required this.controller,
    required this.settings,
    this.link,
    this.onOpenConnect,
  });

  final GatewayController controller;
  final SettingsController settings;
  final CommaLink? link;
  final VoidCallback? onOpenConnect;

  @override
  Widget build(BuildContext context) {
    final link = this.link;
    return ListenableBuilder(
      listenable: Listenable.merge([controller.status, settings, ?link]),
      builder: (context, _) {
        final text = Theme.of(context).textTheme;
        final live = liveSession(controller, link?.session);
        final line = connectionCommaLine(
          settings.value.registeredCommas,
          live: live != null,
          livePin: live?.credentials?.pin ?? live?.localNetworkPin,
        );
        final open = onOpenConnect;
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Card(
            key: const ValueKey('settings-connection-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _StateBadge(mode: controller.mode),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '내 콤마',
                                style: text.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                line,
                                key: const ValueKey(
                                  'settings-connection-comma',
                                ),
                                style: text.bodySmall?.copyWith(
                                  color: KovaTheme.muted,
                                ),
                              ),
                            ],
                          ),
                          if (open != null)
                            TextButton(
                              key: const ValueKey('settings-open-connect'),
                              onPressed: open,
                              // Flexible: large text wraps instead of
                              // overflowing a narrow card.
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      '장치 연결 관리',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Icon(Icons.chevron_right_rounded, size: 20),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// kovalink_mockup_1217: 콤마 자동으로 찾기, moved from the 내 콤마 card to 더
/// 많은 앱 설정 (시안 01 keeps 연결 상태 · 장치 연결 관리 in the card). The same
/// key and value.
class _ConnectionOptions extends StatelessWidget {
  const _ConnectionOptions({required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const _SectionTitle('연결'),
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

/// The telemetry connection in words (as the road view's StatusPill).
class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.mode});

  final GatewayMode mode;

  @override
  Widget build(BuildContext context) {
    final waiting = KovaTheme.pending.withValues(alpha: .1);
    final (label, foreground, background) = switch (mode) {
      GatewayMode.live => ('연결됨', KovaTheme.accentText, KovaTheme.accentTint),
      GatewayMode.connecting => ('연결 중', KovaTheme.pending, waiting),
      GatewayMode.demo => ('데모 주행 중', KovaTheme.pending, waiting),
      GatewayMode.disconnected => (
        '연결 안 됨',
        KovaTheme.muted,
        KovaTheme.surfaceLow,
      ),
      GatewayMode.error => ('연결 오류', KovaTheme.danger, KovaTheme.dangerTint),
    };
    return Container(
      key: const ValueKey('settings-connection-state'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: foreground,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// 콤마 설정 웹 열기: the kovapilot tab (the comma's kovaweb), the same as
/// tapping that tab. kovalink_mockup_1217: as 시안 01, the name alone (the
/// line under it wrapped inside the button on small phones).
class _OpenKovawebButton extends StatelessWidget {
  const _OpenKovawebButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
      child: FilledButton(
        key: const ValueKey('settings-open-kovaweb'),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(64),
          padding: const EdgeInsets.fromLTRB(20, 12, 14, 12),
          alignment: Alignment.centerLeft,
        ),
        onPressed: onPressed,
        child: Row(
          children: [
            Expanded(
              child: Text(
                '콤마 설정 웹 열기',
                style: text.titleMedium?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white),
          ],
        ),
      ),
    );
  }
}

class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.description,
    super.key,
  });

  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  /// A short line under [label]; the chosen value is on the right.
  final String? description;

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
    final description = this.description;
    // Token body size: ListTile would draw a trailing value at labelSmall.
    const valueStyle = TextStyle(
      color: KovaTheme.accentText,
      fontSize: 15,
      fontWeight: FontWeight.w700,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // kovalink_unified_ui_1217 review: the value sits on the right only
        // when the label and the value fit on one line at the user's text
        // size (measured); otherwise it goes under the label, as before
        // 12/17, so the label keeps the row's width (320 px, large text).
        if (!_fitsOneLine(
          context,
          constraints.maxWidth,
          label,
          current,
          valueStyle,
        )) {
          return ListTile(
            title: Text(label),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(current, style: valueStyle),
                if (description != null) Text(description),
              ],
            ),
            trailing: const Icon(
              Icons.chevron_right_rounded,
              color: KovaTheme.accentText,
            ),
            onTap: () => _choose(context),
          );
        }
        return ListTile(
          title: Text(label),
          subtitle: description == null ? null : Text(description),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                current,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: valueStyle,
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: KovaTheme.accentText,
              ),
            ],
          ),
          onTap: () => _choose(context),
        );
      },
    );
  }
}

/// [label] and [value] on one ListTile line of [width] at the current text
/// size: tile padding 20 + 20, title gap 16, chevron 24.
bool _fitsOneLine(
  BuildContext context,
  double width,
  String label,
  String value,
  TextStyle valueStyle,
) {
  final scaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.of(context);
  double measure(String text, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final result = painter.width;
    painter.dispose();
    return result;
  }

  final labelStyle = Theme.of(context).textTheme.bodyLarge;
  return measure(label, labelStyle) + measure(value, valueStyle) + 80 <= width;
}

/// kovalink_mockup_1217 (시안 01): the three 화면과 로드뷰 settings on the
/// summary. 로드뷰 시점 and 로드뷰 밝기 moved to 더 많은 앱 설정
/// ([_RoadViewScreenSection]); keys and values are the same as before.
class _DisplaySummarySection extends StatelessWidget {
  const _DisplaySummarySection({required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final value = settings.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('화면과 로드뷰'),
        Card(
          child: Column(
            children: [
              _Choice<SceneTheme>(
                key: const ValueKey('setting-scene-theme'),
                label: '밝기 테마',
                description: '휴대폰 로드뷰에만 적용돼요.',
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
              SwitchListTile(
                key: const ValueKey('setting-keep-settings-screen-on'),
                title: const Text('화면 꺼짐 방지'),
                subtitle: const Text('설정 화면을 보고 있을 때'),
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

/// kovalink_mockup_1217: 로드뷰 시점 and 로드뷰 밝기 (from 화면과 로드뷰) on 더
/// 많은 앱 설정, with the note that was under that group.
class _RoadViewScreenSection extends StatelessWidget {
  const _RoadViewScreenSection({required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final value = settings.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('로드뷰 화면'),
        const _SectionNote(
          '로드뷰는 새 후방 시점을 사용합니다. 밝기는 기기 밝기가 아닌 앱의 주행 화면만 조절합니다.',
        ),
        Card(
          child: Column(
            children: [
              const ListTile(
                title: Text('로드뷰 시점'),
                subtitle: Text('새 로드뷰 · 후방 시점'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.brightness_6_outlined,
                          size: 20,
                          color: KovaTheme.muted,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            '로드뷰 밝기',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${(value.brightness * 100).round()}%',
                          style: const TextStyle(
                            color: KovaTheme.accentText,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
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
            ],
          ),
        ),
      ],
    );
  }
}

/// 버드아이뷰: the switches need the native module, the CAN setup does not.
class _BirdsEyeSection extends StatelessWidget {
  const _BirdsEyeSection({
    required this.settings,
    required this.bev,
    required this.onOpenCanSetup,
  });

  final SettingsController settings;
  final BevFeed? bev;
  final VoidCallback onOpenCanSetup;

  @override
  Widget build(BuildContext context) {
    final value = settings.value;
    final available = bev?.available ?? false;
    final canRecognize = bev?.canRecognize ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('버드아이뷰'),
        _SectionNote(
          available
              ? '콤마의 인식과 차의 CAN 신호${canRecognize ? ', 카메라 영상 인식을' : '를'} 합쳐 '
                    '주행 화면에 실시간으로 그려요. 두 번 두드리면 리얼리티뷰로 바뀌어요.'
              : '이 휴대폰에서는 버드아이뷰 화면을 쓸 수 없어요. CAN 신호 설정은 할 수 있어요.',
        ),
        Card(
          child: Column(
            children: [
              if (available) ...[
                SwitchListTile(
                  key: const ValueKey('setting-birds-eye'),
                  title: const Text('주행 화면을 버드아이뷰로'),
                  subtitle: const Text('콤마 데이터가 올 때'),
                  value: value.birdsEyeView,
                  onChanged: (on) =>
                      settings.update((s) => s.copyWith(birdsEyeView: on)),
                ),
                if (canRecognize)
                  SwitchListTile(
                    key: const ValueKey('setting-birds-eye-vision'),
                    title: const Text('카메라 영상 인식'),
                    subtitle: const Text(
                      '레이더에 없는 차·사람·신호등을 이 휴대폰이 찾아요. 지원하는 칩에서만 돌고 배터리를 더 써요.',
                    ),
                    value: value.birdsEyeVision,
                    onChanged: value.birdsEyeView
                        ? (on) => settings.update(
                            (s) => s.copyWith(birdsEyeVision: on),
                          )
                        : null,
                  ),
              ],
              ListTile(
                key: const ValueKey('settings-open-can-setup'),
                title: const Text('차량 CAN 신호 설정'),
                subtitle: const Text('차마다 다른 깜빡이·브레이크·문·전조등·사각지대 신호 찾기'),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: KovaTheme.accentText,
                ),
                onTap: onOpenCanSetup,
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
        const _SectionNote('쇼룸 화질만 바뀝니다. 주행 로드뷰는 경량 렌더러를 사용합니다.'),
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
        const _SectionNote(
          '차선·주변 객체·모델 예측 경로는 주행 로드뷰에만 적용됩니다. 차선 변경 조건은 좌우 차선의 색으로 표시하며 안전을 보장하지 않습니다. 경로는 모델의 예측이며 제어 명령이나 안전 통로를 뜻하지 않습니다. 카메라 합성 화면과 쇼룸에는 적용되지 않습니다.',
          strong: true,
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

class _VehicleModelSection extends StatefulWidget {
  const _VehicleModelSection({
    required this.settings,
    required this.library,
    required this.current,
    required this.picker,
  });

  final SettingsController settings;
  final VehicleModelLibrary library;
  final VehicleModelLoadResult current;
  final ModelFilePicker picker;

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
    final selected =
        widget.settings.value.vehicleModelId ??
        VehicleModelLibrary.defaultModelId;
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
                      selected: entry.id == selected,
                      onTap: () => widget.settings.update(
                        (s) => s.copyWith(vehicleModelId: entry.id),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (entry.id == selected)
                            const Icon(
                              Icons.check_circle,
                              color: KovaTheme.accent,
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
                    border: Border.all(color: KovaTheme.muted),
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
              style: const TextStyle(color: KovaTheme.muted, fontSize: 13),
            ),
            for (final warning in result.warnings) ...[
              const SizedBox(height: 6),
              Text(
                warning,
                style: const TextStyle(color: KovaTheme.warning, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
