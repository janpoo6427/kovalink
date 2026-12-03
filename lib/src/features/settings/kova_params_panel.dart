import 'dart:async';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/features/road_view/feature_activity.dart';
// "kovapilot 설정" tab: connection card + settings drawn from the gateway's
// kova_params document. Nothing here lists settings by name; titles,
// descriptions, groups and options all come from the document.
import 'package:flutter/material.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_controller.dart';
import 'package:kovalink/src/kova_params/kova_params_document.dart';

const _muted = Color(0xFFACBAC6);
const _accent = Color(0xFF58F2C2);
const _warn = Color(0xFFFFC857);
const _danger = Color(0xFFFF6B72);

/// Presentation only; owned by SettingsScreen for its gateway lifetime.
class KovaSettingsViewMemory {
  String search = '';
  bool favoritesOnly = false;
  final expandedBundles = <String>{};
}

class KovaParamsPanel extends StatefulWidget {
  const KovaParamsPanel({
    required this.controller,
    required this.address,
    this.gateway,
    this.settings,
    this.viewMemory,
    this.now,
    super.key,
  });

  final KovaParamsController controller;
  final GatewayController? gateway;
  final SettingsController? settings;
  final KovaSettingsViewMemory? viewMemory;

  /// kovapilot settings address of the comma found or entered (not
  /// editable); null before there is one.
  final String? address;

  /// Clock for "n초 전" (tests/captures).
  final DateTime Function()? now;

  @override
  State<KovaParamsPanel> createState() => _KovaParamsPanelState();
}

class _KovaParamsPanelState extends State<KovaParamsPanel> {
  late final _memory = widget.viewMemory ?? KovaSettingsViewMemory();
  late final _search = TextEditingController(text: _memory.search);
  String get _query => _memory.search.trim().toLowerCase();
  bool get _filtering => _query.isNotEmpty || _memory.favoritesOnly;
  final _searchScroll = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _searchScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  // Search only visible document entries. Keep whole bundles together so a
  // matching member never loses its context or its dependency/lock notices.
  bool _matches(KovaParamEntry entry, String? locale) {
    final text = [
      entry.bundle?.title.resolve(defaultLocale: locale),
      entry.bundle?.description?.resolve(defaultLocale: locale),
      for (final setting in entry.settings) ...[
        setting.title.resolve(defaultLocale: locale),
        setting.description?.resolve(defaultLocale: locale),
      ],
    ].whereType<String>().join(" ").toLowerCase();
    return _query.split(RegExp(r"\s+")).every(text.contains);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.controller, ?widget.settings]),
    builder: (context, _) {
      final controller = widget.controller;
      final document = controller.document;
      final matches = <String, List<KovaParamEntry>>{
        if (document != null)
          for (final group in document.groups)
            group.id: [
              for (final entry in group.entries)
                if ((!_memory.favoritesOnly ||
                        entry.settings.any(
                          (s) =>
                              widget.settings?.value.favoriteSettingKeys
                                  .contains(s.key) ??
                              false,
                        )) &&
                    (_query.isEmpty || _matches(entry, document.defaultLocale)))
                  entry,
            ],
      };
      final count = matches.values.fold<int>(
        0,
        (sum, entries) => sum + entries.length,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "차량 설정",
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  "콤마에 저장되는 kovapilot 설정",
                  style: TextStyle(color: _muted, height: 1.4),
                ),
              ],
            ),
          ),
          KovaConnectionCard(
            controller: controller,
            address: widget.address,
            now: widget.now,
          ),
          if (document == null)
            const Card(
              key: ValueKey("kova-empty"),
              child: ListTile(
                leading: Icon(Icons.tune_outlined),
                title: Text("연결하면 설정이 여기에 나와요."),
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 12),
              child: TextField(
                key: const ValueKey("kova-settings-search"),
                controller: _search,
                scrollController: _searchScroll,
                onChanged: (value) => setState(() => _memory.search = value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: "설정 검색",
                  hintText: "이름 또는 설명으로 찾기",
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: "검색 지우기",
                          onPressed: () {
                            _search.clear();
                            setState(() => _memory.search = "");
                          },
                          icon: const Icon(Icons.close),
                        ),
                  filled: true,
                  fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (widget.settings != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (only, label) in [
                      (false, "전체 설정"),
                      (true, "자주 쓰는 설정"),
                    ])
                      Semantics(
                        selected: _memory.favoritesOnly == only,
                        child: TextButton.icon(
                          key: ValueKey(
                            only ? "kova-filter-favorites" : "kova-filter-all",
                          ),
                          onPressed: () =>
                              setState(() => _memory.favoritesOnly = only),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            backgroundColor: _memory.favoritesOnly == only
                                ? Theme.of(
                                    context,
                                  ).colorScheme.primary.withValues(alpha: 0.12)
                                : null,
                          ),
                          icon: Icon(only ? Icons.star : Icons.list),
                          label: Text(label),
                        ),
                      ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 4, 8, 12),
                child: Text(
                  "별표로 직접 고른 항목만 이 휴대폰에 기억해요. 차량 설정값은 바뀌지 않아요. 묶음 항목은 함께 표시해요.",
                  style: TextStyle(color: _muted, fontSize: 13, height: 1.5),
                ),
              ),
              if (widget.settings!.storageError case final error?)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(error, style: const TextStyle(color: _warn)),
                ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                !_filtering
                    ? "카테고리 · ${document.groups.length}개"
                    : _memory.favoritesOnly
                    ? "자주 쓰는 설정 · $count개 항목"
                    : "검색 결과 · $count개 항목",
                key: const ValueKey("kova-search-count"),
                style: const TextStyle(
                  color: _muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final group in document.groups)
              if (!_filtering || matches[group.id]!.isNotEmpty)
                _GroupCard(
                  key: ValueKey(
                    "${group.id}:$_filtering:${_memory.favoritesOnly}",
                  ),
                  group: group,
                  entries: matches[group.id]!,
                  searching: _filtering,
                  settings: widget.settings,
                  viewMemory: _memory,
                  document: document,
                  controller: controller,
                ),
            if (_filtering && count == 0)
              Padding(
                key: ValueKey("kova-search-empty"),
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 32),
                child: Text(
                  _memory.favoritesOnly
                      ? "표시할 자주 쓰는 설정이 없어요. 전체 설정에서 별표를 눌러 추가해 보세요. 지금 숨겨졌거나 사용할 수 없는 항목의 별표는 유지돼요."
                      : "일치하는 설정이 없어요.\n다른 이름이나 설명으로 검색해 보세요.",
                  style: TextStyle(color: _muted, height: 1.6),
                ),
              ),
            if (document.groups.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.inbox_outlined),
                  title: Text("바꿀 수 있는 설정이 없어요."),
                ),
              ),
          ],
        ],
      );
    },
  );
}

String _ago(DateTime? at, DateTime now) {
  if (at == null) return '아직 못 불러옴';
  final seconds = now.difference(at).inSeconds;
  if (seconds < 5) return '방금 불러옴';
  if (seconds < 60) return '$seconds초 전에 불러옴';
  return '${seconds ~/ 60}분 전에 불러옴';
}

class KovaConnectionCard extends StatelessWidget {
  const KovaConnectionCard({
    required this.controller,
    required this.address,
    this.now,
    super.key,
  });

  final KovaParamsController controller;

  /// The found comma's settings address; null before one is found.
  final String? address;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final status = controller.status;
    final (label, color, icon) = switch (status) {
      KovaLinkStatus.disconnected => ('연결 안 됨', _muted, Icons.link_off),
      KovaLinkStatus.connecting => ('연결 중', _warn, Icons.sync),
      KovaLinkStatus.connected => ('연결됨', _muted, Icons.link),
      KovaLinkStatus.stale => ('다시 연결하는 중', _warn, Icons.sync_problem),
    };
    final document = controller.document;
    final lock = controller.writeLock;
    final health = controller.health;
    final clock = now ?? DateTime.now;
    final shownAddress = controller.endpoint ?? address ?? '아직 찾은 콤마가 없어요';
    return Card(
      key: const ValueKey('kova-connection-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'kovapilot',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                ),
                Container(
                  key: const ValueKey('kova-status'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              shownAddress,
              style: const TextStyle(color: _muted, fontSize: 13),
              overflow: TextOverflow.ellipsis,
            ),
            if (document != null || health != null)
              Text(
                _ago(controller.lastReadAt, clock()),
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
            if (document != null) ...[
              const SizedBox(height: 10),
              _Banner(
                key: const ValueKey('kova-write-banner'),
                color: lock == KovaWriteLock.none ? _muted : _warn,
                icon: lock == KovaWriteLock.none
                    ? Icons.lock_open
                    : Icons.lock_outline,
                text: lock == KovaWriteLock.none
                    ? (controller.isLoopback
                          ? '개발용 연결이에요. 설정을 바꿀 수 있어요.'
                          : '설정을 바꿀 수 있어요.')
                    : KovaParamsController.writeLockReason(lock),
              ),
              if (document.deviceOffroad == false &&
                  document.deviceParked != true &&
                  document.settings.values.any(
                    (s) =>
                        s.longitudinalBlock == null &&
                        !s.saveAnytime &&
                        s.access == KovaParamAccess.readWrite &&
                        (s.applyPolicy == KovaApplyPolicy.offroad ||
                            s.applyPolicy == KovaApplyPolicy.parked ||
                            s.applyPolicy == KovaApplyPolicy.restart),
                  )) ...[
                const SizedBox(height: 6),
                const _Banner(
                  key: ValueKey('kova-onroad-banner'),
                  color: _warn,
                  icon: Icons.directions_car_filled_outlined,
                  text: '일부 설정은 P에 두고 완전히 정차해야 바꿀 수 있어요.',
                ),
              ],
            ],
            if (controller.error case final error?) ...[
              const SizedBox(height: 8),
              Text(
                error,
                key: const ValueKey('kova-error'),
                style: const TextStyle(color: _danger, fontSize: 12),
              ),
            ],
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                if (status == KovaLinkStatus.disconnected)
                  FilledButton.icon(
                    key: const ValueKey('kova-connect'),
                    onPressed: address == null
                        ? null
                        : () => controller.connect(address!),
                    icon: const Icon(Icons.link, size: 18),
                    label: const Text('연결'),
                  )
                else if (status == KovaLinkStatus.connecting)
                  const FilledButton(onPressed: null, child: Text('연결 중…'))
                else ...[
                  OutlinedButton.icon(
                    key: const ValueKey('kova-refresh'),
                    onPressed: controller.refresh,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('새로고침'),
                  ),
                  TextButton(
                    key: const ValueKey('kova-disconnect'),
                    style: TextButton.styleFrom(
                      foregroundColor: _muted,
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: controller.disconnect,
                    child: const Text('연결 끊기'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.color,
    required this.icon,
    required this.text,
    super.key,
  });

  final Color color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: color, fontSize: 12.5, height: 1.35),
          ),
        ),
      ],
    ),
  );
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.entries,
    required this.searching,
    this.settings,
    this.viewMemory,
    super.key,
    required this.document,
    required this.controller,
  });

  final KovaParamGroup group;
  final List<KovaParamEntry> entries;
  final bool searching;
  final SettingsController? settings;
  final KovaSettingsViewMemory? viewMemory;
  final KovaParamsDocument document;
  final KovaParamsController controller;

  @override
  Widget build(BuildContext context) {
    final locale = document.defaultLocale;
    final title = group.title?.resolve(defaultLocale: locale) ?? '기타';
    final description = group.description?.resolve(defaultLocale: locale);
    // Items that need openpilot longitudinal control are replaced, at the
    // first one's place, by a note naming them while it does not run. A
    // bundle is one item: replaced when all of its settings need it.
    String? blockOf(KovaParamEntry entry) {
      final reasons = {
        for (final setting in entry.settings) setting.longitudinalBlock,
      };
      return reasons.length == 1 ? reasons.single : null;
    }

    String titleOf(KovaParamEntry entry) =>
        (entry.bundle?.title ?? entry.setting!.title).resolve(
          defaultLocale: locale,
        );

    final blocked = [
      for (final entry in entries)
        if (blockOf(entry) != null) entry,
    ];
    final shown = entries.length - blocked.length;
    final rows = <Widget>[
      for (final entry in entries)
        if (blockOf(entry) == null)
          if (entry.bundle case final bundle?)
            KovaSettingBundleTile(
              bundle: bundle,
              settings: settings,
              viewMemory: viewMemory,
              document: document,
              controller: controller,
            )
          else
            KovaSettingTile(
              setting: entry.setting!,
              settings: settings,
              document: document,
              controller: controller,
            )
        else if (identical(entry, blocked.first))
          KovaLongitudinalOnlyNote(
            groupId: group.id,
            reason: blockOf(entry)!,
            features: [for (final e in blocked) titleOf(e)],
          ),
    ];
    return Card(
      key: ValueKey('kova-group-${group.id}'),
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey(
          searching
              ? 'kova-search-group-${group.id}'
              : 'kova-group-panel-${group.id}',
        ),
        shape: const Border(),
        collapsedShape: const Border(),
        maintainState: true,
        initiallyExpanded: searching,
        tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        title: Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          blocked.isEmpty
              ? '$shown개 항목'
              : '$shown개 항목 · 종방향 제어 필요 ${blocked.length}개',
          style: const TextStyle(color: _muted, fontSize: 13),
        ),
        children: [
          if (description != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  description,
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            rows[i],
          ],
        ],
      ),
    );
  }
}

/// Stands in for settings that need openpilot longitudinal control while it
/// is off, saved for the next start, or unsupported on this vehicle.
class KovaLongitudinalOnlyNote extends StatelessWidget {
  KovaLongitudinalOnlyNote({
    required this.groupId,
    required this.reason,
    required this.features,
  }) : super(key: ValueKey('kova-long-only-$groupId'));

  final String groupId;

  /// [KovaParamSetting.longitudinalBlock] of the hidden settings.
  final String reason;
  final List<String> features;

  static String message(String reason, List<String> features) {
    final names = features.join(', ');
    return switch (reason) {
      'pendingRestart' => '종방향 제어가 저장됐어요 · 다음 시동부터 사용할 수 있는 기능: $names',
      'unsupported' => '이 차량은 종방향 제어를 지원하지 않아요 · 사용할 수 없는 기능: $names',
      _ => '종방향 제어를 켜면 사용할 수 있는 기능: $names',
    };
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    child: _Banner(
      color: reason == 'unsupported' ? _muted : _warn,
      icon: reason == 'unsupported' ? Icons.block : Icons.speed,
      text: message(reason, features),
    ),
  );
}

/// One list item for a catalog bundle: its title and every member's value
/// on one line; opened, each member setting has its own control.
class KovaSettingBundleTile extends StatefulWidget {
  KovaSettingBundleTile({
    required this.bundle,
    this.settings,
    this.viewMemory,
    required this.document,
    required this.controller,
  }) : super(key: ValueKey('kova-bundle-${bundle.id}'));

  final KovaParamBundle bundle;
  final SettingsController? settings;
  final KovaSettingsViewMemory? viewMemory;
  final KovaParamsDocument document;
  final KovaParamsController controller;

  @override
  State<KovaSettingBundleTile> createState() => _KovaSettingBundleTileState();
}

class _KovaSettingBundleTileState extends State<KovaSettingBundleTile> {
  late bool _open =
      widget.viewMemory?.expandedBundles.contains(widget.bundle.id) ?? false;

  @override
  Widget build(BuildContext context) {
    final bundle = widget.bundle;
    final locale = widget.document.defaultLocale;
    final pending = widget.controller.pending;
    final summary = [
      for (final s in bundle.settings)
        '${s.title.resolve(defaultLocale: locale)} '
            '${s.describe(pending.containsKey(s.key) ? pending[s.key] : s.value, defaultLocale: locale)}',
    ].join(' · ');
    final description = bundle.description?.resolve(defaultLocale: locale);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: ValueKey('kova-bundle-open-${bundle.id}'),
          onTap: () => setState(() {
            _open = !_open;
            if (_open) {
              widget.viewMemory?.expandedBundles.add(widget.bundle.id);
            } else {
              widget.viewMemory?.expandedBundles.remove(widget.bundle.id);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bundle.title.resolve(defaultLocale: locale),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        summary,
                        key: ValueKey('kova-bundle-summary-${bundle.id}'),
                        style: const TextStyle(
                          color: _muted,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(_open ? Icons.expand_less : Icons.expand_more),
              ],
            ),
          ),
        ),
        if (_open) ...[
          if (description != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
              child: Text(
                description,
                style: const TextStyle(color: _muted, fontSize: 13),
              ),
            ),
          for (var i = 0; i < bundle.settings.length; i++)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (i > 0) const Divider(height: 1),
                  KovaSettingTile(
                    setting: bundle.settings[i],
                    settings: widget.settings,
                    document: widget.document,
                    controller: widget.controller,
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class KovaSettingTile extends StatefulWidget {
  KovaSettingTile({
    required this.setting,
    required this.document,
    required this.controller,
    this.detail = false,
    this.settings,
  }) : super(
         key: ValueKey('kova-setting-${setting.key}${detail ? "-detail" : ""}'),
       );

  final bool detail;
  final SettingsController? settings;
  final KovaParamSetting setting;
  final KovaParamsDocument document;
  final KovaParamsController controller;

  @override
  State<KovaSettingTile> createState() => _KovaSettingTileState();
}

class _KovaSettingTileState extends State<KovaSettingTile> {
  Timer? _statusClock;
  final _inputScroll = ScrollController(keepScrollOffset: false);
  @override
  void initState() {
    super.initState();
    _statusClock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  double? _drag;
  late final TextEditingController _input = TextEditingController();
  String? _inputError;
  Object? _inputShownFor;

  KovaParamSetting get s => widget.detail
      ? widget.controller.document?.setting(widget.setting.key) ??
            widget.setting
      : widget.setting;
  String? get _locale => widget.document.defaultLocale;

  @override
  void dispose() {
    _statusClock?.cancel();
    _inputScroll.dispose();
    _input.dispose();
    super.dispose();
  }

  // A long description moves intact to the detail page. Never manufacture
  // a shortened safety summary or clip half a Korean sentence.
  String _shortCopy(String text) {
    if (text.length <= 64) return text;
    return '설명과 적용 조건은 상세에서 확인해 주세요.';
  }

  Future<void> _openDetail() async {
    final key = s.key;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => AnimatedBuilder(
          animation: Listenable.merge([widget.controller, ?widget.settings]),
          builder: (context, _) {
            final document = widget.controller.document;
            final setting = document?.setting(key);
            return Scaffold(
              appBar: AppBar(
                title: Text(s.title.resolve(defaultLocale: _locale)),
              ),
              body: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    if (setting != null && !setting.hidden && document != null)
                      KovaSettingTile(
                        setting: setting,
                        document: document,
                        controller: widget.controller,
                        detail: true,
                        settings: widget.settings,
                      )
                    else
                      const Text('현재 문서에서 이 항목을 확인할 수 없어요. 돌아가서 새로고침해 주세요.'),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _change(Object? value) async {
    final reviewed = s;
    setState(() => _inputError = null);
    if (s.risk == KovaRisk.control) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) =>
            _ConfirmDialog(setting: s, value: value, locale: _locale),
      );
      if (confirmed != true || !mounted) return;
    }
    if (widget.controller.lockReasonFor(reviewed) != null) return;
    await widget.controller.setValue(
      reviewed.key,
      value,
      reviewedSetting: reviewed,
    );
    if (mounted) setState(() => _drag = null);
  }

  num _snap(double raw) {
    final min = s.minimum!;
    final step = s.step;
    var v = step == null ? raw : min + ((raw - min) / step).round() * step;
    v = v.clamp(min, s.maximum!).toDouble();
    if (s.type == KovaParamType.integer) return v.round();
    return double.parse(s.formatNumber(v));
  }

  void _submitInput() {
    final text = _input.text.trim();
    final parsed = s.type == KovaParamType.integer
        ? int.tryParse(text)
        : double.tryParse(text);
    if (parsed == null) {
      setState(() => _inputError = '숫자를 입력해 주세요.');
      return;
    }
    final error = s.check(parsed);
    if (error != null) {
      setState(() => _inputError = error);
      return;
    }
    _change(parsed);
  }

  Future<void> _openChoices(Object? current) async {
    final picked = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                s.title.resolve(defaultLocale: _locale),
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                ),
              ),
            ),
            // Long lists (e.g. 49 power-off times) scroll inside the sheet.
            Flexible(
              child: ListView(
                key: ValueKey('kova-options-${s.key}'),
                shrinkWrap: true,
                children: [
                  for (final option in s.options)
                    ListTile(
                      key: ValueKey('kova-option-${s.key}-${option.value}'),
                      title: Text(option.label(defaultLocale: _locale)),
                      trailing: option.matches(current)
                          ? const Icon(Icons.check_circle, color: _accent)
                          : null,
                      onTap: () => Navigator.of(context).pop(option.value),
                    ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null && !KovaParamOption(picked, null).matches(current)) {
      await _change(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final hasPending = controller.pending.containsKey(s.key);
    final shown = hasPending ? controller.pending[s.key] : s.value;
    final lock = controller.lockReasonFor(s);
    final editable = lock == null;
    final control = s.control;
    final description = s.description?.resolve(defaultLocale: _locale);

    final notice = controller.notices[s.key];

    if ((control == KovaParamControl.slider ||
            control == KovaParamControl.numberField) &&
        _inputShownFor != s.value) {
      _inputShownFor = s.value;
      _input.text = s.value is num ? s.formatNumber(s.value as num) : '';
    }

    Widget? trailing;
    if (widget.detail && control == KovaParamControl.toggle) {
      trailing = Switch(
        key: ValueKey('kova-toggle-${s.key}'),
        value: s.isToggleOn(shown),
        onChanged: editable ? (v) => _change(s.toggleValue(v)) : null,
      );
    } else if (!widget.detail || control != KovaParamControl.slider) {
      trailing = Text(
        '${hasPending ? "요청값" : "저장값"} ${s.describe(shown, defaultLocale: _locale)}',
        key: ValueKey('kova-value-${s.key}'),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: hasPending ? _muted : null,
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.detail ? 4 : 16,
        14,
        widget.detail ? 4 : 12,
        12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    s.title.resolve(defaultLocale: _locale),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15.5,
                    ),
                  ),
                ),
              ),
              // Reserve action width instead of overlaying the title. At large
              // text scales the title wraps without shrinking the hit targets.
              if (widget.settings case final local?)
                MergeSemantics(
                  child: Semantics(
                    toggled: local.value.favoriteSettingKeys.contains(s.key),
                    child: IconButton(
                      key: ValueKey('kova-favorite-${s.key}'),
                      tooltip: local.value.favoriteSettingKeys.contains(s.key)
                          ? '즐겨찾기 해제'
                          : '즐겨찾기 추가',
                      color: _accent,
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                      onPressed: () => local.setSettingFavorite(
                        s.key,
                        !local.value.favoriteSettingKeys.contains(s.key),
                      ),
                      icon: Icon(
                        local.value.favoriteSettingKeys.contains(s.key)
                            ? Icons.star
                            : Icons.star_border,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              if (!widget.detail)
                IconButton(
                  key: ValueKey('kova-more-${s.key}'),
                  tooltip: control == KovaParamControl.readOnly
                      ? '설명 · 적용 조건'
                      : '상세 · 편집',
                  color: _accent,
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  onPressed: _openDetail,
                  icon: const Icon(Icons.tune, size: 22),
                ),
            ],
          ),
          // Toggles are editable only inside the detail route. Cards show text.
          if (widget.detail &&
              control == KovaParamControl.toggle &&
              trailing != null)
            Align(alignment: Alignment.centerRight, child: trailing),
          if ((!widget.detail || control != KovaParamControl.toggle) &&
              trailing != null)
            Padding(padding: const EdgeInsets.only(top: 6), child: trailing),
          FeatureActivity(
            id: s.key,
            setting: s,
            fresh:
                controller.status == KovaLinkStatus.connected &&
                !hasPending &&
                controller.lastReadAt != null &&
                DateTime.now().difference(controller.lastReadAt!) <=
                    const Duration(seconds: 6),
            locale: _locale,
          ),
          if (description != null) ...[
            const SizedBox(height: 4),
            Text(
              widget.detail ? description : _shortCopy(description),
              style: const TextStyle(color: _muted, fontSize: 13, height: 1.4),
            ),
          ],
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: _badges()),
          if (controller.status == KovaLinkStatus.connected &&
              const {
                'pendingParked',
                'pendingRestart',
                'applying',
              }.contains(s.applyState) &&
              s.appliedValue != null)
            _Line(
              color: _muted,
              text:
                  '저장값 ${s.describe(s.value, defaultLocale: _locale)} · '
                  '현재 적용값 ${s.describe(s.appliedValue, defaultLocale: _locale)}',
            ),
          if (controller.status == KovaLinkStatus.connected)
            for (final status in s.runtimeStates)
              _Line(
                icon: Icons.info_outline,
                color: status.state == 'active' ? _accent : _muted,
                text:
                    '${status.title.resolve(defaultLocale: _locale)} · '
                    '${switch (status.state) {
                      'off' => '끔',
                      'preparing' => '준비 중',
                      'waiting' => '대기',
                      'awaitingAuthority' => '차량 제어 권한 대기',
                      'active' => '활성',
                      'paused' => '일시중지',
                      'manualRequired' => '수동 재개 필요',
                      'unsupported' => '이 차량에서 미지원',
                      _ => '확인 대기',
                    }}',
              ),
          if (controller.status == KovaLinkStatus.connected)
            for (final dependency in s.dependencies)
              if (dependency.state != 'met')
                _Line(
                  icon: Icons.info_outline,
                  color: _warn,
                  text:
                      '${dependency.title.resolve(defaultLocale: _locale)} · '
                      '${switch (dependency.state) {
                        'unmet' => '조건 필요',
                        'pendingRestart' => '다음 시동부터 적용',
                        'pendingConsumer' => '아직 차에서 동작 안 함',
                        'unsupported' => '이 차량에서 미지원',
                        _ => '확인 대기',
                      }}',
                ),
          if (widget.detail && control == KovaParamControl.slider)
            _slider(shown, editable),
          if (widget.detail && control == KovaParamControl.numberField)
            _numberField(editable),
          if (widget.detail && control == KovaParamControl.choice)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton.icon(
                key: ValueKey('kova-choice-${s.key}'),
                onPressed: editable ? () => _openChoices(shown) : null,
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('선택'),
              ),
            ),
          if (widget.detail) ...[
            const SizedBox(height: 16),
            _Details(setting: s, locale: _locale),
          ],
          // Connection-wide locks are explained once on the connection card.
          if (lock != null &&
              !hasPending &&
              controller.writeLock == KovaWriteLock.none)
            _Line(
              key: ValueKey('kova-lock-${s.key}'),
              icon: Icons.lock_outline,
              color: _muted,
              text: lock,
            ),
          if (hasPending)
            _Line(
              key: ValueKey('kova-pending-${s.key}'),
              color: _warn,
              text: '보내는 중… · 저장 확인 전',
              spinner: true,
            )
          else if (notice != null && notice.kind != KovaNoticeKind.sending)
            _Line(
              key: ValueKey('kova-notice-${s.key}'),
              icon: switch (notice.kind) {
                KovaNoticeKind.applied => Icons.check_circle_outline,
                KovaNoticeKind.rejected => Icons.block,
                KovaNoticeKind.conflict => Icons.sync_problem,
                _ => Icons.help_outline,
              },
              color: switch (notice.kind) {
                KovaNoticeKind.applied => _accent,
                KovaNoticeKind.rejected => _danger,
                _ => _warn,
              },
              text: notice.kind == KovaNoticeKind.rejected
                  ? '저장 안 됨 · ${notice.message}'
                  : notice.message,
            ),
        ],
      ),
    );
  }

  /// Only what changes how the user can act: when a change takes effect and
  /// whether the feature is still being prepared. Read-only, unsupported
  /// and control-risk items already say so in the lock line / confirm
  /// dialog.
  List<Widget> _badges() {
    if (s.status == KovaAvailability.unsupported) return [];
    // One badge: is the saved value what the car runs now, or when will it be?
    if (s.status == KovaAvailability.pendingConsumer) {
      return [
        _Badge(
          '아직 차에서 동작 안 함',
          _muted,
          key: ValueKey('kova-badge-pending-${s.key}'),
        ),
      ];
    }
    final connected = widget.controller.status == KovaLinkStatus.connected;
    final currentState = connected ? s.applyState : null;
    final needsCondition =
        connected &&
        s.value != s.defaultValue &&
        s.dependencies.any((dependency) => dependency.state != 'met');
    // Policy alone does not mean a saved change is awaiting application.
    final changedFromApplied =
        s.appliedValue != null && s.value != s.appliedValue;
    final restartPending =
        connected &&
        (currentState == 'pendingRestart' || currentState == 'awaitingStart') &&
        (changedFromApplied ||
            (currentState == 'pendingRestart' && s.appliedValue == null));
    const later = Color(0xFF72A7FF);
    final policy = needsCondition
        ? ('저장됨 · 아래 조건이 맞아야 동작', _warn)
        : switch ((s.applyPolicy, currentState)) {
            (KovaApplyPolicy.immediate, 'applied') => ('바로 적용됨', _accent),
            (_, 'applied') => ('적용됨', _accent),
            (_, 'applying') => ('저장됨 · 적용 중', _muted),
            (_, 'pendingRestart') when restartPending => (
              '저장됨 · 다음 시동부터 적용',
              _warn,
            ),
            (_, 'pendingRestart') => null,
            (_, 'pendingParked') => ('저장됨 · P 정차 시 적용', _warn),
            (_, 'awaitingLongitudinal') => ('종방향 제어 적용 대기', _warn),
            (_, 'awaitingStart') when restartPending => (
              '저장됨 · 다음 시동부터 적용',
              later,
            ),
            (_, 'awaitingStart') => null,
            (KovaApplyPolicy.immediate, _) when connected => (
              '저장값 · 적용 상태 확인 안 됨',
              _muted,
            ),
            (KovaApplyPolicy.offroad, _) when !s.saveAnytime => (
              'P 정차 중 변경',
              _warn,
            ),
            (KovaApplyPolicy.parked, _) => (
              s.saveAnytime ? 'P 정차 시 적용' : 'P 정차 중 변경',
              _warn,
            ),
            (KovaApplyPolicy.offroad || KovaApplyPolicy.restart, _) => null,
            _ => null,
          };
    return [
      if (policy case (final text, final color))
        _Badge(text, color, key: ValueKey('kova-badge-policy-${s.key}')),
    ];
  }

  Widget _slider(Object? shown, bool editable) {
    final min = s.minimum!.toDouble();
    final max = s.maximum!.toDouble();
    final current = (_drag ?? (shown is num ? shown.toDouble() : min))
        .clamp(min, max)
        .toDouble();
    final step = s.step;
    final divisions = step != null && step > 0
        ? ((max - min) / step).round()
        : null;
    final unit = s.unit?.resolve(defaultLocale: _locale);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              s.formatNumber(min),
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
            Expanded(
              child: Slider(
                key: ValueKey('kova-slider-${s.key}'),
                semanticFormatterCallback: (v) =>
                    s.describe(_snap(v), defaultLocale: _locale),
                value: current,
                min: min,
                max: max,
                divisions:
                    divisions != null && divisions > 0 && divisions <= 1000
                    ? divisions
                    : null,
                label: s.describe(_snap(current), defaultLocale: _locale),
                onChanged: editable ? (v) => setState(() => _drag = v) : null,
                onChangeEnd: editable ? (v) => _change(_snap(v)) : null,
              ),
            ),
            Text(
              s.formatNumber(max),
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
          ],
        ),
        if (step != null && step > 0)
          Wrap(
            spacing: 12,
            children: [
              for (final direction in [-1, 1])
                IconButton.outlined(
                  key: ValueKey('kova-step-${s.key}-$direction'),
                  tooltip:
                      '${s.title.resolve(defaultLocale: _locale)} ${s.formatNumber(step)} ${direction < 0 ? "줄이기" : "늘리기"}',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed:
                      editable &&
                          (direction < 0 ? current > min : current < max)
                      ? () => _change(_snap(current + direction * step))
                      : null,
                  icon: Icon(direction < 0 ? Icons.remove : Icons.add),
                ),
            ],
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            final value = Text(
              '${_drag != null
                  ? "조정값"
                  : widget.controller.pending.containsKey(s.key)
                  ? "요청값"
                  : "저장값"} ${s.describe(_drag != null ? _snap(_drag!) : shown, defaultLocale: _locale)}',
              key: ValueKey('kova-value-${s.key}'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            );
            if (constraints.maxWidth < 340 ||
                MediaQuery.textScalerOf(context).scale(14) > 18) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  value,
                  const SizedBox(height: 8),
                  _inputField(editable, unit),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: value),
                const SizedBox(width: 12),
                SizedBox(width: 280, child: _inputField(editable, unit)),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _numberField(bool editable) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: _inputField(editable, s.unit?.resolve(defaultLocale: _locale)),
  );

  Widget _inputField(bool editable, String? unit) => TextField(
    key: ValueKey('kova-input-${s.key}'),
    controller: _input,
    scrollController: _inputScroll,
    enabled: editable,
    keyboardType: TextInputType.numberWithOptions(
      decimal: s.type == KovaParamType.number,
      signed: (s.minimum ?? -1) < 0,
    ),
    textInputAction: TextInputAction.done,
    onSubmitted: (_) => _submitInput(),
    decoration: InputDecoration(
      labelText: '값 직접 입력',
      helperText: '체크 버튼을 누르면 저장을 요청해요.',
      helperMaxLines: 3,
      isDense: true,
      suffixText: unit,
      errorText: _inputError,
      errorMaxLines: 4,
      suffixIcon: IconButton(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        key: ValueKey('kova-apply-${s.key}'),
        tooltip: '입력값 저장 요청',
        icon: const Icon(Icons.check, size: 24),
        onPressed: editable ? _submitInput : null,
      ),
    ),
  );
}

class _Details extends StatelessWidget {
  const _Details({required this.setting, required this.locale});

  final KovaParamSetting setting;
  final String? locale;

  @override
  Widget build(BuildContext context) {
    final s = setting;
    final lines = <String>[
      '기본값: ${s.describe(s.defaultValue, defaultLocale: locale)}',
      if (s.hasRange)
        '범위: ${s.describe(s.minimum, defaultLocale: locale)} – ${s.describe(s.maximum, defaultLocale: locale)}',
      '적용: ${switch (s.applyPolicy) {
        KovaApplyPolicy.immediate => '즉시 적용 방식이에요. 현재 적용 여부는 위 상태를 확인해 주세요.',
        KovaApplyPolicy.offroad => s.saveAnytime ? '언제든 값을 저장할 수 있어요.' : 'P에 두고 완전히 정차했을 때 바꿀 수 있고, 다음 시동부터 적용돼요.',
        KovaApplyPolicy.parked => s.saveAnytime ? '값은 언제든 저장할 수 있고, P에 두고 완전히 정차하면 반영돼요.' : 'P에 두고 완전히 정차했을 때 바꿀 수 있어요.',
        KovaApplyPolicy.restart => s.saveAnytime ? '언제든 저장할 수 있고, 다음 시동부터 적용돼요.' : 'P에 두고 완전히 정차했을 때 바꿀 수 있고, 다음 시동부터 적용돼요.',
        KovaApplyPolicy.unknown => '언제 적용되는지 알 수 없어 앱에서는 바꿀 수 없어요.',
      }}',
      if (s.applyState == 'pendingRestart' && s.appliedValue != null)
        '현재 적용값: ${s.describe(s.appliedValue, defaultLocale: locale)}',
      if (s.status == KovaAvailability.pendingConsumer)
        '상태: 아직 차에서 동작하지 않는 기능이에요. 값은 저장되지만 차 동작은 바뀌지 않아요.',
      if (s.requiredCapabilities.isNotEmpty)
        '필요 기능: ${s.requiredCapabilities.join(', ')}',
      '항목 키: ${s.key}',
    ];
    return Container(
      key: ValueKey('kova-details-${s.key}'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 4, bottom: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        lines.join('\n'),
        style: const TextStyle(color: _muted, fontSize: 12, height: 1.5),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.color, {super.key});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      border: Border.all(color: color.withValues(alpha: 0.6)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line({
    required this.color,
    required this.text,
    this.icon,
    this.spinner = false,
    super.key,
  });

  final Color color;
  final String text;
  final IconData? icon;
  final bool spinner;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (spinner)
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: color),
          )
        else if (icon != null)
          Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: color, fontSize: 12.5, height: 1.35),
          ),
        ),
      ],
    ),
  );
}

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({
    required this.setting,
    required this.value,
    required this.locale,
  });

  final KovaParamSetting setting;
  final Object? value;
  final String? locale;

  @override
  Widget build(BuildContext context) {
    final title = setting.title.resolve(defaultLocale: locale);
    return AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded, color: _warn),
      title: const Text('주행에 영향을 주는 설정'),
      content: Text(
        '$title: ${setting.describe(value, defaultLocale: locale)}\n\n'
        '조향이나 속도 조절이 달라질 수 있어요.'
        '${setting.status == KovaAvailability.pendingConsumer ? '\n\n준비 중인 기능이라 값만 저장되고 실제 동작은 아직 바뀌지 않아요.' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const ValueKey('kova-confirm-change'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('바꾸기'),
        ),
      ],
    );
  }
}
