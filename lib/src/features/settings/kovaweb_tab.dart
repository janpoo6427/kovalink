// kovalink_webtab_1217 (janpoo 12/17 10:03 글 1582926276996366438 '설정의
// kovapilot 탭을 누르면 그 아래는 현재 구성한 kovaweb 8085을 연결해서 보여주고
// 연결이 안되있다면 접속 시도 버튼을 보여주면 되겠어'): the settings >
// kovapilot tab is the comma's settings web (kovaweb) inside the app, or one
// line why not and '접속 시도'.
//
// The view goes to kovaweb's own origin only (https, the comma's private
// Wi-Fi IPv4, 8085 - [kovawebKeeps]); nothing goes to another app or the
// browser. JavaScript is on (kovaweb needs it) without any JavaScript
// channel; no app token, pin or other header goes to the page (kovaweb
// refuses an Authorization header anyway), no file is read. kovaweb's own
// login cookie stays in that comma's web storage, so a browser registered on
// kovaweb opens straight away the next time.
//
// TLS: [judgeKovawebTls] in the web view's TLS error callback only - the
// certificate of that very error must have the comma's pin, and the view and
// target that asked must still be the current ones (a late callback of an
// older view is cancelled and changes nothing on screen). Nothing is checked
// beforehand to answer later, and nothing is proceeded without that check.
// 한계 (숨기지 않음, '강제 핀' 아님): 플랫폼 기본 인증 검증 + 자체서명 오류 시 핀 비교,
// 모든 연결의 강제 핀 검증은 아님. 핀 비교는 플랫폼이 인증서 검증 오류를 낼 때만 돎.
// 플랫폼 검증을 통과하는 인증서(정상 PKI·사용자/기관 설치 CA)에는 비교가 안 돎 — 앱 API 의
// 엄격한 핀보다 약함. Android 는 오류 때만 불리고 승인이 기억될 수 있음 — 새 웹뷰마다 첫 요청
// 전에 clearSslPreferences 를 부름(그 표가 프로필별인지는 Chromium 구현 기준 추정, 실기기 미확인).
//
// Storage (kovalink_webtab_fix4 — 최소안 12:12 · DESIGN_FIX4 · 비서실장님
// 12:20): every comma (pin, registration) has its own Android WebView
// profile - its own cookies and web data - so a late answer of one comma's
// page can only land in that comma's profile. A profile's random name is
// written down before its first use ([KovawebProfileTable]) and is never
// handed out again; a web view is bound to it natively (MULTI_PROFILE,
// WebViewCompat.setProfile, then getProfile's name compared - proof of the
// binding only, not of separate TLS allowances or connections) before
// anything else, and nothing opens when that is not proven. A profile that
// an old view may still use (alive, or its end unknown) is never reused nor
// cleared: the comma gets a new one. Removing a registration retires its
// profile in the same settings write; a new registration of that comma
// opens only once the old one is settled (its data cleared with the
// WebView's callbacks, or its deletion accepted). Retired profiles are
// deleted before anything loads them in a later run; deletion is reported
// as 삭제 대기 / 삭제 접수 / 목록에서 사라짐, never as finished on the disk.
// No shared default store (WebViewCookieManager) for kovaweb, no fallback to
// it. Old views are stopped and destroyed where the platform lets it - best
// effort, never the reason another comma is safe (that is the profile).
// iOS (WKWebView): not opened in the app in this version ([kovawebFactoryFor]).
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kovalink/src/app/kova_theme.dart';
import 'package:kovalink/src/features/settings/kovaweb_policy.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/services/comma_link.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/settings/kovaweb_profiles.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// What the tab hands one web view: the rules, bound to that view's target,
/// its comma's own profile and its generation. A view that is not current
/// any more is told so by [isCurrent]; everything it reports then is ignored.
abstract interface class KovawebSurfaceHost {
  KovawebTarget get target;

  /// The comma's own web storage (Android WebView profile name): the view
  /// is bound to it before anything else ([KovawebCookieKeeper]).
  String get profile;

  /// [profile] was never bound to a view: the binding must find it absent
  /// on the device (it creates it).
  bool get fresh;

  /// The view is bound to [profile] (the device has it now).
  void bound();

  /// False once this view was replaced, the tab went away or the comma's
  /// profile was retired.
  bool get isCurrent;

  /// Keep a navigation to [url] in the view (kovaweb's origin only).
  bool keeps(String url);

  /// The TLS error callback: true only when the error may be passed
  /// ([judgeKovawebTls]); anything else is to be cancelled.
  bool passTls({
    required String? scheme,
    required String? host,
    required int? port,
    required List<int>? certificateDer,
  });

  /// The main frame finished loading [url].
  void finished(String url);

  /// The main frame failed.
  void failed(KovawebProblem problem);

  /// A `window.confirm` of the page (kovaweb asks before a restart and the
  /// like); false when this view is not current.
  Future<bool> confirm(String message);
}

/// One web view for one target.
abstract class KovawebSurface {
  Widget build(BuildContext context);

  /// Binds the view to [KovawebSurfaceHost.profile] first, then installs all
  /// restrictions and callbacks; nothing is requested before. Throws
  /// [KovawebBlocked] when the binding is not proven.
  Future<void> initialize();
  Future<void> load();

  /// Stops the old page and destroys the view where the platform lets it.
  /// Best effort: not a proof that it stopped (isolation is the profile).
  Future<void> close();
}

typedef KovawebSurfaceFactory =
    KovawebSurface Function(KovawebSurfaceHost host);

/// Why a view or a profile did not open; the tab shows [problem] as is.
class KovawebBlocked implements Exception {
  const KovawebBlocked(this.problem, {this.collided = false});

  final KovawebProblem problem;

  /// The device already had the profile or another live view used it: that
  /// name is retired, the next attempt gets a new one.
  final bool collided;

  @override
  String toString() => 'KovawebBlocked(${problem.name})';
}

/// What [KovawebStores.clear] found.
enum KovawebClear {
  /// Cookies and web data removed, both reported done by the WebView.
  cleared,

  /// No such profile on the device.
  absent,

  /// A view bound to it in this process is still alive: nothing touched.
  busy,

  /// This WebView has no DELETE_BROWSING_DATA, or no MULTI_PROFILE now:
  /// nothing touched and nothing known about the profile's data (one made
  /// while it was supported may still be on the disk - c955f94 검토 (1)).
  unsupported,
}

/// What [KovawebStores.delete] answered (ProfileStore.deleteProfile).
enum KovawebDelete {
  /// true: 삭제 접수 - asynchronous by its documentation, not a finished
  /// deletion on the disk.
  accepted,

  /// false: no such profile (never made, or gone).
  absent,

  /// A view of it lives, or this process has loaded it: a later run.
  inUse,

  /// This WebView has no MULTI_PROFILE now: nothing deleted and nothing
  /// known - not 'absent' (a profile made while it was supported may still be
  /// on the disk; c955f94 검토 (1)). It stays 재사용 금지·삭제 대기.
  unsupported,
}

/// The per-comma web storages (Android WebView profiles).
abstract interface class KovawebStores {
  /// No view bound to [profile] in this process is alive or of unknown end.
  Future<bool> isFree(String profile);

  /// The kovaweb profiles on the device (ProfileStore.getAllProfileNames).
  /// Throws when the device cannot tell now (no MULTI_PROFILE) - that is
  /// never an empty list (c955f94 검토 (1)).
  Future<List<String>> names();

  Future<KovawebClear> clear(String profile);
  Future<KovawebDelete> delete(String profile);
}

/// The app's own Android adapter
/// (android/app/src/main/kotlin/io/kova/kovalink/KovawebProfilePlugin.kt) on
/// top of webview_flutter_android's WebView (its documented native API
/// `WebViewFlutterAndroidExternalApi.getWebView`, no plugin patch).
class KovawebAndroid implements KovawebStores {
  const KovawebAndroid([this.channel = const MethodChannel(channelName)]);

  static const channelName = 'io.kova.kovalink/kovaweb_profile';
  final MethodChannel channel;

  /// Binds the not yet used WebView [webViewId] to [profile]: native
  /// MULTI_PROFILE, no live view of [profile] in this process, [fresh]: the
  /// device has no such profile yet; WebViewCompat.setProfile, then
  /// getProfile(...).getName() compared. Anything else throws
  /// [KovawebBlocked] and the view is not opened (an unsupported WebView
  /// never falls back to the shared default store).
  Future<void> bind(
    int webViewId,
    String profile, {
    required bool fresh,
  }) async {
    Object? answer;
    try {
      answer = await channel.invokeMethod<Object?>('bind', {
        'id': webViewId,
        'profile': profile,
        'fresh': fresh,
      });
    } on PlatformException catch (error) {
      throw KovawebBlocked(
        KovawebProblem.profileFailed,
        collided: error.code == 'exists' || error.code == 'busy',
      );
    } on Object {
      throw const KovawebBlocked(KovawebProblem.profileFailed);
    }
    if (answer == 'unsupported') {
      throw const KovawebBlocked(KovawebProblem.profileUnsupported);
    }
    if (answer != 'bound') {
      throw const KovawebBlocked(KovawebProblem.profileFailed);
    }
  }

  /// WebView.clearSslPreferences on the new view, before its first request
  /// (DESIGN_FIX4 3절: an aid, not the isolation).
  Future<void> clearSsl(int webViewId) async {
    Object? answer;
    try {
      answer = await channel.invokeMethod<Object?>('clearSsl', {
        'id': webViewId,
      });
    } on Object {
      answer = null;
    }
    if (answer != 'cleared') {
      throw const KovawebBlocked(KovawebProblem.profileFailed);
    }
  }

  /// Stops the old page, then destroys the view once it has left the view
  /// hierarchy. The answer ('destroyed', 'deferred', 'gone') is a log line,
  /// not a receipt.
  Future<String?> retire(int webViewId) =>
      channel.invokeMethod<String>('retire', {'id': webViewId});

  @override
  Future<bool> isFree(String profile) async =>
      await channel.invokeMethod<Object?>('status', {'profile': profile}) ==
      'free';

  @override
  Future<List<String>> names() async {
    final answer = await channel.invokeMethod<Object?>('names');
    if (answer is! List) {
      // 'unsupported' (no MULTI_PROFILE now): unknown, not "none"
      throw StateError('kovaweb profile names: $answer');
    }
    return [
      for (final name in answer)
        if (name is String) name,
    ];
  }

  @override
  Future<KovawebClear> clear(String profile) async {
    final answer = await channel.invokeMethod<Object?>('clear', {
      'profile': profile,
    });
    return switch (answer) {
      'cleared' => KovawebClear.cleared,
      'absent' => KovawebClear.absent,
      'busy' => KovawebClear.busy,
      'unsupported' => KovawebClear.unsupported,
      _ => throw StateError('kovaweb profile clear: $answer'),
    };
  }

  @override
  Future<KovawebDelete> delete(String profile) async {
    Object? answer;
    try {
      answer = await channel.invokeMethod<Object?>('delete', {
        'profile': profile,
      });
    } on PlatformException catch (error) {
      if (error.code == 'in_use') return KovawebDelete.inUse;
      rethrow;
    }
    return switch (answer) {
      'deleted' => KovawebDelete.accepted,
      'absent' => KovawebDelete.absent,
      'unsupported' => KovawebDelete.unsupported,
      _ => throw StateError('kovaweb profile delete: $answer'),
    };
  }
}

/// The platform's web view (webview_flutter), or null where there is none
/// (e.g. under `flutter test`).
KovawebSurfaceFactory? defaultKovawebSurfaceFactory() =>
    kovawebFactoryFor(WebViewPlatform.instance);

/// Android: the web view bound to the comma's own profile. Any other
/// platform (iOS in this version): nothing opens in the app.
@visibleForTesting
KovawebSurfaceFactory? kovawebFactoryFor(
  WebViewPlatform? platform, {
  KovawebAndroid android = const KovawebAndroid(),
}) {
  if (platform == null) return null;
  if (platform is AndroidWebViewPlatform) {
    return (host) => WebViewKovawebSurface(host, android);
  }
  return _platformBlocked;
}

// iOS: webview_flutter_wkwebview 3.26.2 builds every WKWebView from a
// configuration with the default data store (its Dart API offers no other
// store before creation), so another comma at the same IP would share
// cookies. Not opened until a per-comma store exists (RESULT_FIX4 iOS).
KovawebSurface _platformBlocked(KovawebSurfaceHost _) =>
    throw const KovawebBlocked(KovawebProblem.platformBlocked);

/// This platform's per-comma stores (Android), else null (nothing opens).
KovawebStores? defaultKovawebStores() =>
    WebViewPlatform.instance is AndroidWebViewPlatform
    ? const KovawebAndroid()
    : null;

/// What [KovawebCookieKeeper.claim] answers: the comma's own profile, or
/// why there is none.
@immutable
class KovawebClaim {
  const KovawebClaim.profile(String this.profile, {this.fresh = false})
    : problem = null;
  const KovawebClaim.refused(KovawebProblem this.problem)
    : profile = null,
      fresh = false;

  final String? profile;

  /// Never bound to a view yet (see [KovawebSurfaceHost.fresh]).
  final bool fresh;
  final KovawebProblem? problem;
}

/// Each comma's kovaweb login stays in that comma's own WebView profile (see
/// the file comment). The table lives in the app settings
/// ([AppSettings.kovawebProfiles]); an active profile is used, and a
/// retirement counts, only after the very write that put it there succeeded.
class KovawebCookieKeeper extends ChangeNotifier {
  KovawebCookieKeeper({
    SettingsController? settings,
    this.stores,
    Random? random,
    this.closeTimeout = const Duration(seconds: 5),
    this.storeTimeout = const Duration(seconds: 10),
  }) : _settings = settings ?? SettingsController(store: MemorySettingsStore()),
       _ownsSettings = settings == null,
       _random = random ?? Random.secure() {
    _sawLoaded = _settings.loaded;
    _durable = _table;
    _lastActive = _table.active;
  }

  final SettingsController _settings;
  final bool _ownsSettings;

  /// Null: no web view here, nothing opens.
  final KovawebStores? stores;
  final Random _random;

  /// An old view's close is waited for this long (best effort either way).
  final Duration closeTimeout;

  /// A native call that does not answer within this has failed.
  final Duration storeTimeout;

  // the last table known to be in the store
  late KovawebProfileTable _durable;
  late Map<String, String> _lastActive;
  bool _sawLoaded = false;
  bool _swept = false;
  bool _watching = false;
  bool _disposed = false;
  Set<String>? _registered;
  // bumped whenever a comma is registered or unregistered (see [watch]); a
  // claim pass that saw another number hands out nothing (c955f94 검토 (3))
  final _epochs = <String, int>{};
  final _open = <KovawebSurface, String>{};
  final _closing = <String, List<Future<void>>>{};
  final _closed = Expando<Future<void>>();
  final _settling = <String>{};
  Future<void> _pending = Future.value();

  KovawebProfileTable get _table => _settings.value.kovawebProfiles;

  /// [pin]'s profile: active and written down.
  String? profileOf(GatewayPin pin) {
    final name = _table.active[pin.hex];
    return name != null && _durable.active[pin.hex] == name ? name : null;
  }

  /// A view of [pin] in [profile] may still act (TLS, page, confirm).
  bool permits(GatewayPin pin, String profile) => profileOf(pin) == profile;

  /// The tab shows [surface] for [profile].
  void attach(String profile, KovawebSurface surface) =>
      _open[surface] = profile;

  /// The tab dropped [surface]: it is closed, best effort. Nobody opening
  /// another comma waits for that - that one has its own profile.
  void retire(KovawebSurface surface) {
    final profile = _open.remove(surface);
    final closed = _close(surface);
    if (profile != null) {
      final list = _closing[profile] ??= [];
      list.add(closed);
      unawaited(closed.whenComplete(() => list.remove(closed)));
    }
  }

  Future<void> _close(KovawebSurface surface) => _closed[surface] ??= () async {
    try {
      await surface.close().timeout(closeTimeout);
    } on Object {
      // not a receipt either way
    }
  }();

  /// A view was bound to [profile]: the device has it now.
  void bound(String profile) {
    if (!_table.unbound.contains(profile)) return;
    unawaited(_serial(() => _save(_table.boundNow(profile))));
  }

  /// The device already had [profile], or another live view used it: it is
  /// retired, [pin] gets a new one next time.
  void collided(GatewayPin pin, String profile) => unawaited(
    _serial(() async {
      if (_table.active[pin.hex] != profile) return;
      await _save(_table.retiring(pin.hex, gate: false));
      _notifyActive();
    }),
  );

  /// [pin]'s own profile: the one written down unless an old view of it may
  /// still be alive, else a new one written down first. A removed
  /// registration of the same comma must be settled before
  /// ([KovawebProblem.cookiesNotCleared] otherwise). A claim is for the
  /// registration of [pin] as it stands when requested (none for the
  /// pin of a session only, [kovawebTargetFor]): when that changes while it
  /// waits - removed, or removed and registered again - it ends with
  /// [KovawebProblem.registrationChanged], hands out nothing and keeps no
  /// active profile; it never carries over to the new registration (599932e
  /// 검토 (3)).
  Future<KovawebClaim> claim(GatewayPin pin) async {
    // Capture at invocation, before either the settings load or the serial queue.
    final hex = pin.hex;
    final epoch = _epochOf(hex);
    final registered = _isRegistered(hex);
    bool moved() =>
        _disposed || _epochOf(hex) != epoch || _isRegistered(hex) != registered;
    // a running load first: the table is the store's, not the defaults
    final loading = _settings.loading;
    if (loading != null) await loading;
    return _serial(() async {
      _adoptIfLoaded();
      final stores = this.stores;
      if (_disposed || stores == null) {
        return const KovawebClaim.refused(KovawebProblem.unsupported);
      }
      if (moved()) return _changed;
      if (!_swept) {
        _swept = true;
        await _sweep(stores);
        if (moved()) return _changed;
      }
      return _claim(stores, pin, moved);
    });
  }

  static const _changed = KovawebClaim.refused(
    KovawebProblem.registrationChanged,
  );

  int _epochOf(String hex) => _epochs[hex] ?? 0;
  bool _isRegistered(String hex) => _pins(_settings.value).contains(hex);

  /// The body of [claim]; [moved]: the registration it is for changed - then
  /// it ends at once with [_changed].
  Future<KovawebClaim> _claim(
    KovawebStores stores,
    GatewayPin pin,
    bool Function() moved,
  ) async {
    final hex = pin.hex;
    // 1. this comma's retirements: written down; a removed registration's
    // profiles settled
    for (final name in _table.retired.keys.toList()) {
      final record = _table.retired[name];
      if (record == null || record.pin != hex) continue;
      if (!_durable.retired.containsKey(name) && !await _save(_table)) {
        return const KovawebClaim.refused(KovawebProblem.profileNotSaved);
      }
      if (moved()) return _changed;
      // as it is now: a removal may have gated it meanwhile
      final now = _table.retired[name] ?? record;
      if (now.gate && !await _settle(stores, name)) {
        return moved()
            ? _changed
            : const KovawebClaim.refused(KovawebProblem.cookiesNotCleared);
      }
      if (moved()) return _changed;
    }
    // 2. its own profile, unless an old view of it may still be alive
    if (profileOf(pin) case final name?) {
      final free = await _free(stores, name);
      if (moved()) return _changed;
      // a retired name is never handed out
      if (profileOf(pin) != name) {
        return const KovawebClaim.refused(KovawebProblem.profileFailed);
      }
      if (free) {
        return KovawebClaim.profile(name, fresh: _table.unbound.contains(name));
      }
      // A->B->A with the old A view alive or of unknown end: that profile
      // is neither reused nor cleared now; the comma gets a new one
      if (!await _save(_table.retiring(hex, gate: false))) {
        return const KovawebClaim.refused(KovawebProblem.profileNotSaved);
      }
      _notifyActive();
      // a removal while that was written: no new active one
      if (moved()) return _changed;
    }
    // 3. a new one, written down before its first use
    final name = _newName();
    final saved = await _save(_table.withActive(hex, name));
    if (moved()) {
      // an ended claim keeps nothing: the name it wrote is retired (a
      // removal has retired it already)
      if (_table.active[hex] == name) {
        await _save(_table.retiring(hex, gate: false));
        _notifyActive();
      }
      return _changed;
    }
    if (!saved || profileOf(pin) != name) {
      return const KovawebClaim.refused(KovawebProblem.profileNotSaved);
    }
    _notifyActive();
    return KovawebClaim.profile(name, fresh: true);
  }

  /// Watches the registrations: a removed one retires its comma's profile.
  void watch() {
    if (_watching) return;
    _watching = true;
    _registered = _pins(_settings.value);
    _settings.addListener(_onSettings);
  }

  @override
  void dispose() {
    _disposed = true;
    if (_watching) _settings.removeListener(_onSettings);
    if (_ownsSettings) _settings.dispose();
    super.dispose();
  }

  void _onSettings() {
    if (_disposed) return;
    _adoptIfLoaded();
    final value = _settings.value;
    // a registration that went another way than [AppSettings.withoutComma]
    final now = _pins(value);
    final before = _registered ?? now;
    _registered = now;
    // a claim pass that began before this hands out nothing
    for (final pin in before.difference(now).union(now.difference(before))) {
      _epochs[pin] = _epochOf(pin) + 1;
    }
    for (final pin in before.difference(now)) {
      // its active profile and the ones already retired (an A->B->A
      // rotation) all wait for their cleanup now (c955f94 검토 (3))
      final table = value.kovawebProfiles;
      if (table.retiringAll(pin) == table) continue;
      unawaited(_serial(() => _save(_table.retiringAll(pin))));
    }
    // a removed registration's profile: written down, then settled now
    // where nothing may still use it (else by a claim or on a later run)
    final stores = this.stores;
    for (final MapEntry(key: name, value: record)
        in value.kovawebProfiles.retired.entries) {
      if (stores == null || !record.gate || record.settled) continue;
      if (!_settling.add(name)) continue;
      unawaited(
        _serial(() async {
          if (!_durable.retired.containsKey(name) && !await _save(_table)) {
            return;
          }
          await _settle(stores, name);
        }),
      );
    }
    _notifyActive();
    // A new registration may have the same address and pin as the old
    // target. Notify the tab even if the active profile is still empty.
    if (!_disposed && now.difference(before).isNotEmpty) notifyListeners();
  }

  /// Tells the tabs when an active profile changed (one may be retired).
  void _notifyActive() {
    final active = _table.active;
    if (mapEquals(active, _lastActive)) return;
    _lastActive = active;
    if (!_disposed) notifyListeners();
  }

  static Set<String> _pins(AppSettings value) => {
    for (final comma in value.registeredCommas) comma.pin.hex,
  };

  void _adoptIfLoaded() {
    if (_sawLoaded || !_settings.loaded) return;
    _sawLoaded = true;
    _durable = _table;
  }

  /// Writes [next] as the table; true only when that very write succeeded.
  Future<bool> _save(KovawebProfileTable next) async {
    if (_disposed) return false;
    final saved = await _settings.updateConfirmed(
      (s) => s.copyWith(kovawebProfiles: next),
    );
    if (saved && !_disposed) _durable = next;
    return saved;
  }

  /// No view of [profile] is alive or of unknown end - here (still open or
  /// closing) or natively in this process.
  Future<bool> _free(KovawebStores stores, String profile) async {
    if (_open.containsValue(profile)) return false;
    final closing = _closing[profile];
    if (closing != null && closing.isNotEmpty) {
      await Future.wait(closing.toList());
    }
    try {
      return await stores.isFree(profile).timeout(storeTimeout);
    } on Object {
      return false;
    }
  }

  Future<KovawebDelete?> _delete(KovawebStores stores, String profile) async {
    try {
      return await stores.delete(profile).timeout(storeTimeout);
    } on Object {
      return null;
    }
  }

  Future<KovawebClear?> _clear(KovawebStores stores, String profile) async {
    try {
      return await stores.clear(profile).timeout(storeTimeout);
    } on Object {
      return null;
    }
  }

  /// A removed registration's [profile] (in the serial queue): settled when
  /// its deletion is accepted (or it is not listed) or its data cleared -
  /// never while a view of it may be alive, and only for a retirement that
  /// is in the store (c955f94 검토 (2)). True once settled and written down.
  /// No MULTI_PROFILE now tells nothing about its data: it stays 재사용
  /// 금지·삭제 대기 and its gate holds (c955f94 검토 (1)).
  Future<bool> _settle(KovawebStores stores, String profile) async {
    if (_durable.retired[profile]?.settled == true) return true;
    var record = _table.retired[profile];
    if (record == null || !_durable.retired.containsKey(profile)) return false;
    if (!await _free(stores, profile)) return false;
    final deleted = await _delete(stores, profile);
    if (deleted == KovawebDelete.accepted) {
      record = record.copyWith(state: KovawebDeletion.accepted);
    } else if (deleted == KovawebDelete.absent) {
      record = record.copyWith(state: KovawebDeletion.gone);
    } else if (deleted == KovawebDelete.unsupported) {
      return false;
    } else {
      final cleared = await _clear(stores, profile);
      if (cleared == KovawebClear.cleared || cleared == KovawebClear.absent) {
        record = record.copyWith(cleared: true);
      }
    }
    if (!record.settled) return false;
    return _save(_table.withRetired(profile, record));
  }

  /// Once per keeper (its first claim): profiles on the device that the
  /// table does not know are retired, and that is written down before
  /// anything deletes them; only retirements in the store are deleted,
  /// before anything here loads them (a later run for those in use). A device
  /// that cannot list its profiles now (no MULTI_PROFILE) tells nothing: no
  /// state moves (c955f94 검토 (1)(2)).
  Future<void> _sweep(KovawebStores stores) async {
    List<String>? listed;
    try {
      listed = await stores.names().timeout(storeTimeout);
    } on Object {
      listed = null;
    }
    // 1. names the table does not know: retired, and written down first
    var table = _table;
    for (final name in listed ?? const <String>[]) {
      if (KovawebProfileTable.namePattern.hasMatch(name) &&
          !table.knows(name)) {
        table = table.retiringUnknown(name);
      }
    }
    final unwritten = table.retired.keys.any(
      (name) => !_durable.retired.containsKey(name),
    );
    // not written down: nothing is deleted now (a later run lists it again)
    if (unwritten && !await _save(table)) return;
    // 2. only names the store has as retired
    final updates = <String, KovawebRetired>{};
    for (final name in _durable.retired.keys.toList()) {
      final record = _table.retired[name];
      if (record == null) continue;
      var next = record;
      if (record.state == KovawebDeletion.waiting &&
          await _free(stores, name)) {
        final deleted = await _delete(stores, name);
        if (deleted == KovawebDelete.accepted) {
          next = next.copyWith(state: KovawebDeletion.accepted);
        } else if (deleted == KovawebDelete.absent) {
          next = next.copyWith(state: KovawebDeletion.gone);
        }
        // in use, unsupported or no answer: stays 삭제 대기
      } else if (record.state == KovawebDeletion.accepted &&
          listed != null &&
          !listed.contains(name)) {
        next = next.copyWith(state: KovawebDeletion.gone);
      }
      if (!identical(next, record)) updates[name] = next;
    }
    if (updates.isEmpty) return;
    var after = _table;
    for (final MapEntry(key: name, value: record) in updates.entries) {
      after = after.withRetired(name, record);
    }
    await _save(after);
  }

  String _newName() {
    while (true) {
      final digits = StringBuffer('kovaweb-');
      for (var i = 0; i < 16; i++) {
        digits.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
      }
      final name = digits.toString();
      if (!_table.knows(name) && !_durable.knows(name)) return name;
    }
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (_) {});
    return result;
  }
}

/// The picked comma's kovaweb target, kept up to date from the registered
/// comma and its session ([kovawebTargetFor]).
class KovawebTargetWatch extends ValueNotifier<KovawebTarget?> {
  KovawebTargetWatch({this.link, this.settings}) : super(null) {
    link?.addListener(_update);
    settings?.addListener(_update);
    _update();
  }

  final CommaLink? link;
  final SettingsController? settings;

  void _update() => value = kovawebTargetFor(
    session: link?.session,
    registered: settings?.value.registeredCommas ?? const [],
  );

  @override
  void dispose() {
    link?.removeListener(_update);
    settings?.removeListener(_update);
    super.dispose();
  }
}

/// The settings > kovapilot tab: kovaweb under the screen's one bar.
class KovawebTab extends StatefulWidget {
  const KovawebTab({
    required this.target,
    required this.cookies,
    this.surfaceFactory,
    this.onConnectAttempt,
    this.autoConnectOff = false,
    this.onOpenConnect,
    this.onOpenInfo,
    this.title = '콤마 설정 웹',
    this.onBack,
    this.backTooltip = '앱 설정으로 돌아가기',
    this.loadTimeout = const Duration(seconds: 15),
    this.scrollController,
    this.scrollKey,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  /// The picked comma's kovaweb; null: '접속 시도'.
  final ValueListenable<KovawebTarget?> target;

  /// Each comma's own web storage.
  final KovawebCookieKeeper cookies;

  /// Null: no web view on this device.
  final KovawebSurfaceFactory? surfaceFactory;

  /// '접속 시도' without an address: the connection screen's own Wi-Fi
  /// search, once (자동 연결 '지금 찾기'). Null when there is none.
  final VoidCallback? onConnectAttempt;

  /// 자동 연결 is off (the line says so).
  final bool autoConnectOff;

  /// 장치 연결 and Git·차량 정보 (kept from the tab's old header; now in
  /// its bar).
  final VoidCallback? onOpenConnect;
  final VoidCallback? onOpenInfo;

  /// kovaweb_fullview_1218 (janpoo 12/18 07:47 '뒤로가기 할 수 있는 appBar만
  /// 두고 화면에 가득차게 view'): the bar over the page - [onBack] (the
  /// settings summary; null: no back button), the short [title] and the
  /// tab's three tools. The page fills everything under it.
  final String title;
  final VoidCallback? onBack;
  final String backTooltip;

  /// No page within this: '응답 없음'.
  final Duration loadTimeout;

  /// Without a web view on screen the body is a list (the settings screen's
  /// scroll controller, key and [padding], so its scroll memory works as on
  /// the other tabs); with one, the page fills the body edge to edge and
  /// stops above the system's bottom inset.
  final ScrollController? scrollController;
  final Key? scrollKey;
  final EdgeInsets padding;

  @override
  State<KovawebTab> createState() => _KovawebTabState();
}

enum _Phase { idle, preparing, loading, shown, failed }

class _KovawebTabState extends State<KovawebTab> {
  KovawebTarget? _target;
  String? _profile;
  int _generation = 0;
  int? _requestEpoch;
  KovawebSurface? _surface;
  _Phase _phase = _Phase.idle;
  KovawebProblem? _problem;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    widget.target.addListener(_targetChanged);
    widget.cookies.addListener(_profilesChanged);
    _target = widget.target.value;
    // no setState while the tab is first built
    if (_target case final target?) _continue(_begin(target), target);
  }

  @override
  void didUpdateWidget(covariant KovawebTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cookies, widget.cookies)) {
      oldWidget.cookies.removeListener(_profilesChanged);
      widget.cookies.addListener(_profilesChanged);
    }
    if (!identical(oldWidget.target, widget.target)) {
      oldWidget.target.removeListener(_targetChanged);
      widget.target.addListener(_targetChanged);
      _targetChanged();
    }
  }

  @override
  void dispose() {
    widget.target.removeListener(_targetChanged);
    widget.cookies.removeListener(_profilesChanged);
    _invalidate();
    super.dispose();
  }

  /// A new address or pin: the old view goes, the new one opens in its
  /// comma's own profile.
  void _targetChanged() {
    final next = widget.target.value;
    if (next == _target) return;
    _target = next;
    if (next == null) {
      _invalidate();
      setState(() {
        _phase = _Phase.idle;
        _problem = null;
      });
    } else {
      _open(next);
    }
  }

  /// The shown comma's profile was retired (its registration went): the
  /// view goes and opens again - in a new profile, once the old is settled.
  void _profilesChanged() {
    final target = _target;
    final profile = _profile;
    if (!mounted || target == null) return;
    if (profile == null) {
      // A distinct request from the newly registered target, not a retry
      // by the cancelled claim. Other pins and unrelated writes do nothing.
      if (widget.cookies._isRegistered(target.pin.hex) &&
          _requestEpoch != widget.cookies._epochOf(target.pin.hex)) {
        _open(target);
      }
      return;
    }
    if (widget.cookies.permits(target.pin, profile)) return;
    _open(target);
  }

  /// Every earlier view stops counting and goes away.
  void _invalidate() {
    _generation++;
    _timeout?.cancel();
    _timeout = null;
    _profile = null;
    final old = _surface;
    _surface = null;
    if (old != null) widget.cookies.retire(old);
  }

  void _open(KovawebTarget target) {
    late final int generation;
    setState(() => generation = _begin(target));
    _continue(generation, target);
  }

  /// The old view goes; the new one is being prepared (no setState).
  int _begin(KovawebTarget target) {
    _invalidate();
    _requestEpoch = widget.cookies._epochOf(target.pin.hex);
    if (widget.surfaceFactory == null) {
      _phase = _Phase.failed;
      _problem = KovawebProblem.unsupported;
    } else {
      _phase = _Phase.preparing;
      _problem = null;
    }
    return _generation;
  }

  Future<void> _continue(int generation, KovawebTarget target) async {
    final factory = widget.surfaceFactory;
    if (factory == null) return;
    if (identical(factory, _platformBlocked)) {
      // Allow initState to finish before reporting this fail-closed result.
      await Future<void>.value();
      if (_current(generation)) {
        _fail(generation, KovawebProblem.platformBlocked);
      }
      return;
    }
    // this comma's own web storage, written down before its first use
    final claim = await widget.cookies.claim(target.pin);
    if (!_current(generation)) return;
    final profile = claim.profile;
    if (profile == null) {
      _fail(generation, claim.problem ?? KovawebProblem.profileFailed);
      return;
    }
    _profile = profile;
    try {
      final surface = factory(
        _Host(this, generation, target, profile, fresh: claim.fresh),
      );
      _surface = surface;
      widget.cookies.attach(profile, surface);
      _timeout = Timer(
        widget.loadTimeout,
        () => _fail(generation, KovawebProblem.timeout),
      );
      await surface.initialize();
      if (!_current(generation)) return;
      if (!widget.cookies.permits(target.pin, profile)) {
        throw const KovawebBlocked(KovawebProblem.profileFailed);
      }
      _show(_Phase.loading, null);
      await surface.load();
    } on KovawebBlocked catch (blocked) {
      if (blocked.collided) widget.cookies.collided(target.pin, profile);
      _fail(generation, blocked.problem);
    } on Object {
      _fail(generation, KovawebProblem.unreachable);
    }
  }

  void _show(_Phase phase, KovawebProblem? problem) {
    if (!mounted) return;
    setState(() {
      _phase = phase;
      _problem = problem;
    });
  }

  bool _current(int generation) => mounted && generation == _generation;

  void _finished(int generation, String url) {
    final target = _target;
    if (!_current(generation) || target == null || !kovawebKeeps(target, url)) {
      return;
    }
    if (_phase != _Phase.loading) return;
    _timeout?.cancel();
    _timeout = null;
    _show(_Phase.shown, null);
  }

  void _fail(int generation, KovawebProblem problem) {
    if (!_current(generation) || _phase == _Phase.failed) return;
    _invalidate();
    _show(_Phase.failed, problem);
  }

  /// '접속 시도': kovaweb directly when there is an address (the road view
  /// connection is not waited for), else one connection attempt; the page
  /// opens when an address comes.
  void _tryAgain() {
    final target = _target;
    if (target != null) {
      _open(target);
      return;
    }
    widget.onConnectAttempt?.call();
    _show(_Phase.idle, null);
  }

  Future<bool> _confirm(int generation, String message) async {
    if (!_current(generation)) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
            key: const ValueKey('kovaweb-confirm-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const ValueKey('kovaweb-confirm-ok'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('확인'),
          ),
        ],
      ),
    );
    return ok == true && _current(generation);
  }

  KovawebProblem get _idleProblem => widget.autoConnectOff
      ? KovawebProblem.autoConnectOff
      : KovawebProblem.noComma;

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final surface = _surface;
    final busy = _phase == _Phase.preparing || _phase == _Phase.loading;
    final bar = _Bar(
      title: widget.title,
      onBack: widget.onBack,
      backTooltip: widget.backTooltip,
      onReload: busy ? null : _tryAgain,
      onOpenConnect: widget.onOpenConnect,
      onOpenInfo: widget.onOpenInfo,
    );
    // Nothing under the bar takes care of the home indicator or the
    // navigation bar any more (no bottom bar on this screen).
    final bottom = MediaQuery.paddingOf(context).bottom;
    final Widget body;
    if ((_phase == _Phase.loading || _phase == _Phase.shown) &&
        surface != null) {
      // kovaweb_fullview_1218: the page takes everything under the bar, edge
      // to edge (no side or top margin, no header in between), and stops
      // above the system's bottom inset. KOVA: 웹이 바 아래를 모두 씀.
      body = Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: Stack(
          key: const ValueKey('kovaweb-view'),
          children: [
            Positioned.fill(child: surface.build(context)),
            if (_phase == _Phase.loading)
              const Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: LinearProgressIndicator(
                  key: ValueKey('kovaweb-loading'),
                ),
              ),
          ],
        ),
      );
    } else {
      final scroll = widget.scrollController;
      final list = ListView(
        key: widget.scrollKey,
        controller: scroll,
        padding: widget.padding.copyWith(
          bottom: widget.padding.bottom + bottom,
        ),
        children: [
          if (target != null) _About(target: target),
          if (busy)
            const Padding(
              key: ValueKey('kovaweb-preparing'),
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            _Problem(problem: _problem ?? _idleProblem, onTry: _tryAgain),
        ],
      );
      body = scroll == null
          ? list
          : Scrollbar(controller: scroll, thumbVisibility: true, child: list);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bar,
        Expanded(child: body),
      ],
    );
  }
}

class _Host implements KovawebSurfaceHost {
  _Host(
    this._state,
    this._generation,
    this.target,
    this.profile, {
    required this.fresh,
  });

  final _KovawebTabState _state;
  final int _generation;

  @override
  final KovawebTarget target;

  @override
  final String profile;

  @override
  final bool fresh;

  @override
  void bound() => _state.widget.cookies.bound(profile);

  @override
  bool get isCurrent =>
      _state._current(_generation) &&
      _state.widget.cookies.permits(target.pin, profile);

  @override
  bool keeps(String url) => isCurrent && kovawebKeeps(target, url);

  @override
  bool passTls({
    required String? scheme,
    required String? host,
    required int? port,
    required List<int>? certificateDer,
  }) {
    // decided right here, with the generation checked now
    final verdict = judgeKovawebTls(
      target: target,
      current: isCurrent,
      scheme: scheme,
      host: host,
      port: port,
      certificateDer: certificateDer,
    );
    if (verdict == KovawebTlsVerdict.proceed) return true;
    if (verdict != KovawebTlsVerdict.stale) {
      _state._fail(_generation, kovawebProblemOf(verdict));
    }
    return false;
  }

  @override
  void finished(String url) => _state._finished(_generation, url);

  @override
  void failed(KovawebProblem problem) => _state._fail(_generation, problem);

  @override
  Future<bool> confirm(String message) => _state._confirm(_generation, message);
}

/// kovaweb_fullview_1218 (janpoo 12/18 07:47): the screen's one bar - the
/// way back to the settings summary, a short title and the tools the tab's
/// old header had (다시 열기 · 장치 연결 · Git·차량 정보, the only way to Git·
/// 차량 정보) - in one row of 48 px targets. KOVA: 뒤로 · 제목 · 도구 셋, 한 줄.
class _Bar extends StatelessWidget {
  const _Bar({
    required this.title,
    required this.onBack,
    required this.backTooltip,
    required this.onReload,
    required this.onOpenConnect,
    required this.onOpenInfo,
  });

  final String title;
  final VoidCallback? onBack;
  final String backTooltip;
  final VoidCallback? onReload;
  final VoidCallback? onOpenConnect;
  final VoidCallback? onOpenInfo;

  @override
  Widget build(BuildContext context) {
    final onBack = this.onBack;
    IconButton button(
      String key,
      String tip,
      IconData icon,
      VoidCallback? on, {
      double? size,
    }) => IconButton(
      key: ValueKey(key),
      tooltip: tip,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      onPressed: on,
      icon: Icon(icon, size: size),
    );
    // A bar stays one row at large text (2x at most, the title shortens),
    // so the page keeps its height on a short landscape phone.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 2,
      child: Material(
        key: const ValueKey('kova-settings-header'),
        color: Theme.of(context).colorScheme.surface,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: KovaTheme.divider)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  if (onBack != null)
                    button(
                      'settings-back',
                      backTooltip,
                      Icons.chevron_left_rounded,
                      onBack,
                      size: 30,
                    )
                  else
                    const SizedBox(width: 12),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        key: const ValueKey('settings-detail-title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                            ),
                      ),
                    ),
                  ),
                  button(
                    'kova-refresh',
                    'kovaweb 다시 열기',
                    Icons.refresh,
                    onReload,
                  ),
                  PopupMenuButton<String>(
                    key: const ValueKey('kova-more'),
                    tooltip: '더보기',
                    constraints: const BoxConstraints(minWidth: 160),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.more_vert),
                    onSelected: (action) {
                      if (action == 'connect') onOpenConnect?.call();
                      if (action == 'info') onOpenInfo?.call();
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        key: const ValueKey('kova-open-connect'),
                        value: 'connect',
                        enabled: onOpenConnect != null,
                        child: const Text('장치 연결'),
                      ),
                      PopupMenuItem(
                        key: const ValueKey('kova-open-info'),
                        value: 'info',
                        enabled: onOpenInfo != null,
                        child: const Text('Git·차량 정보'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The line the tab's old header had under its title, now only while there
/// is no page (the waiting, 접속 시도 and problem screens): where the page
/// opens and which address it is tried at.
class _About extends StatelessWidget {
  const _About({required this.target});

  final KovawebTarget? target;

  @override
  Widget build(BuildContext context) {
    final target = this.target;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
      child: Text(
        target == null ? '' : '${target.host}:${target.origin.port}',
        key: const ValueKey('kovaweb-about'),
        style: const TextStyle(
          color: KovaTheme.muted,
          fontSize: 13,
          height: 1.4,
        ),
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.problem, required this.onTry});

  final KovawebProblem problem;
  final VoidCallback onTry;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Card(
      key: const ValueKey('kovaweb-problem'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              KovawebText.problem(problem),
              key: ValueKey('kovaweb-problem-${problem.name}'),
              style: const TextStyle(fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('kovaweb-try'),
              onPressed: onTry,
              icon: const Icon(Icons.wifi_find),
              label: const Text(KovawebText.tryConnect),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The Android WebView (webview_flutter_android 4.14.1) of one target, bound
/// to that comma's own profile before anything else ([KovawebAndroid.bind]).
class WebViewKovawebSurface implements KovawebSurface {
  WebViewKovawebSurface(this._host, this._android);

  final KovawebSurfaceHost _host;
  final KovawebAndroid _android;
  late final WebViewController _controller = WebViewController();
  int? _webViewId;

  @override
  Future<void> initialize() async {
    final controller = _controller;
    final platform = controller.platform;
    if (platform is! AndroidWebViewController) {
      throw const KovawebBlocked(KovawebProblem.platformBlocked);
    }
    // 1. the comma's own profile first. WebViewCompat.setProfile must come
    // before any navigation, evaluateJavascript or getProfile; the plugin's
    // constructor has only sent WebSettings setters and its WebChromeClient
    // (asynchronous Pigeon calls this code cannot await - their native order
    // relative to this binding is not observed here, see RESULT_FIX4)
    final id = _webViewId = platform.webViewIdentifier;
    await _android.bind(id, _host.profile, fresh: _host.fresh);
    _host.bound();
    if (!_host.isCurrent) return;
    // 2. no SSL allowance remembered for this view (an aid, not the isolation)
    await _android.clearSsl(id);
    if (!_host.isCurrent) return;
    // 3. NavigationDelegate's convenience constructor does not wait for the
    // individual platform registrations (including Android's synchronous
    // navigation override flag). Await each platform operation explicitly.
    final delegate = NavigationDelegate();
    final policy = delegate.platform;
    await policy.setOnNavigationRequest(
      (request) => _host.keeps(request.url)
          ? NavigationDecision.navigate
          : NavigationDecision.prevent,
    );
    await policy.setOnSSlAuthError((error) {
      final pass = _tlsMatches(error, error.certificate?.data);
      unawaited(pass ? error.proceed() : error.cancel());
    });
    await policy.setOnPageFinished(_host.finished);
    await policy.setOnWebResourceError((error) {
      if (error.isForMainFrame != false) {
        _host.failed(KovawebProblem.unreachable);
      }
    });
    await policy.setOnHttpError((error) {
      final uri = error.request?.uri;
      if (uri != null &&
          kovawebKeeps(_host.target, uri.toString()) &&
          (uri.path.isEmpty || uri.path == '/')) {
        _host.failed(KovawebProblem.refused);
      }
    });
    await controller.setNavigationDelegate(delegate);
    await controller.setOnJavaScriptConfirmDialog(
      (request) => _host.confirm(request.message),
    );
    await platform.setAllowFileAccess(false);
    await platform.setAllowContentAccess(false);
    await platform.setGeolocationEnabled(false);
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
  }

  /// The TLS error of this very connection: its certificate and its
  /// address (Android: the URL; iOS, once it opens: the protection space's
  /// host and port).
  bool _tlsMatches(Object platform, List<int>? certificateDer) {
    String? scheme;
    String? host;
    int? port;
    if (platform is AndroidSslAuthError) {
      final uri = Uri.tryParse(platform.url);
      scheme = uri?.scheme;
      host = uri?.host;
      port = uri == null || !uri.hasPort ? null : uri.port;
    } else if (platform is WebKitSslAuthError) {
      scheme = 'https';
      host = platform.host;
      port = platform.port;
    }
    return _host.passTls(
      scheme: scheme,
      host: host,
      port: port,
      certificateDer: certificateDer,
    );
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);

  @override
  Future<void> load() => _controller.loadRequest(_host.target.origin);

  @override
  Future<void> close() async {
    final id = _webViewId;
    if (id != null) await _android.retire(id);
  }
}
