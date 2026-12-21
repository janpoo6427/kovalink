// The registered comma, its token and the one open session to it. Shared by
// auto-connect, the connection screen, the kovapilot settings tab, the
// camera and Git, so they all use the same pinned client and token.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/network/comma_link_text.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/device_discovery.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/network/local_endpoint_policy.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/kovapilot_endpoints.dart';
import 'package:kovalink/src/network/app_link.dart';
import 'package:kovalink/src/network/owner_pairing.dart';
import 'package:kovalink/src/settings/app_settings.dart';

typedef GatewaySessionFactory =
    GatewaySession Function(
      KovapilotEndpoints endpoints,
      GatewayCredentials? credentials,
    );

GatewaySession _defaultSession(
  KovapilotEndpoints endpoints,
  GatewayCredentials? credentials,
) => GatewaySession(endpoints: endpoints, credentials: credentials);

/// Result of an authenticated `/v1/health` through a session.
typedef GatewayCheck = ({KovaLinkProblem? problem, KovaGatewayHealth? health});

class CommaLink extends ChangeNotifier {
  CommaLink({
    required this.settings,
    required this.tokens,
    GatewaySessionFactory? sessionFactory,
    this.timeout = const Duration(seconds: 5),
  }) : _sessionFactory = sessionFactory ?? _defaultSession;

  final SettingsController settings;
  final CommaTokenStore tokens;
  final GatewaySessionFactory _sessionFactory;
  final Duration timeout;

  GatewaySession? _session;
  bool _disposed = false;

  /// The open session (null until a comma is connected).
  GatewaySession? get session => _session;

  /// Last `/v1/health` the comma answered through [session].
  KovaGatewayHealth? health;

  /// Why the last [open] or [register] failed; null when fine.
  KovaLinkProblem? problem;

  RegisteredComma? get registered {
    final preferred = settings.value.registeredComma;
    final live = session;
    if (live == null) return preferred;
    return preferred?.pin == (live.credentials?.pin ?? live.localNetworkPin)
        ? preferred
        : null;
  }

  RegisteredComma? registrationFor(KovaDevice device) => settings
      .value
      .registeredCommas
      .where((comma) => comma.isPresentedBy(device))
      .firstOrNull;

  /// Serialize token-store writes with registration removal. A newer intent
  /// invalidates in-flight network checks before they can publish a session.
  Future<void>? _pending;
  int _revision = 0;
  Future<T> _run<T>(Future<T> Function(int) action, T cancelled) {
    final revision = ++_revision;
    final previous = _pending;
    final done = Completer<void>();
    _pending = done.future;
    Future<T> run() async {
      try {
        if (previous != null) await previous;
        if (!_current(revision)) return cancelled;
        return await action(revision);
      } finally {
        if (identical(_pending, done.future)) _pending = null;
        done.complete();
      }
    }

    return run();
  }

  bool _current(int revision) => !_disposed && revision == _revision;
  void cancelPending() => _revision++;

  /// On automatic Wi-Fi the comma refused this phone's owner token (another
  /// phone registered since); the session then runs without it.
  bool ownerRejected = false;

  /// The session sends this phone's owner token (bearer Wi-Fi, or the owner
  /// on automatic Wi-Fi).
  bool get isOwner {
    final session = _session;
    return session != null && !session.isClosed && session.sendsToken;
  }

  /// The network may authorize a new gateway. A saved registration still
  /// limits automatic connection to that certificate.
  bool canAttach(KovaDevice device) {
    if (!device.secure) return true;
    final pin =
        session?.localNetworkPin ??
        session?.credentials?.pin ??
        settings.value.registeredComma?.pin;
    return pin == null ? canSelect(device) : pin.matches(device.pin);
  }

  bool canSelect(KovaDevice device) =>
      !device.secure ||
      registrationFor(device) != null ||
      (device.localNetwork && device.pin != null);

  /// The session for the comma at [address] (any path on its origin).
  GatewaySession? sessionFor(String address) {
    final session = _session;
    if (session == null || session.isClosed) return null;
    final uri = Uri.tryParse(address);
    return uri != null && session.covers(uri) ? session : null;
  }

  /// Camera availability follows checked gateway identity, not driving data.
  /// A saved address alone is never sufficient. VPN additionally requires the
  /// active pin to belong to a registered comma; server permission still wins.
  String? get cameraEndpoint {
    final active = session;
    final checked = health;
    if (active == null ||
        active.isClosed ||
        problem != null ||
        checked == null ||
        checked.status != 'ok' ||
        checked.bindScope != active.expectedScope ||
        checked.authentication != active.wifiAuthentication ||
        !active.endpoints.secure ||
        active.wifiAuthentication == null) {
      return null;
    }
    if (LocalEndpointPolicy.isTailnetAddress(active.endpoints.host)) {
      final pin = active.credentials?.pin ?? active.localNetworkPin;
      if (!settings.value.registeredCommas.any((comma) => comma.pin == pin)) {
        return null;
      }
    }
    final endpoint = active.endpoints.signaling;
    return LocalEndpointPolicy.validateSignaling(endpoint) == null
        ? endpoint
        : null;
  }

  /// Opens the session to [device] and checks it (pin, then token). Null
  /// when it is ready; the problem otherwise. A working session to the same
  /// address is kept.
  Future<KovaLinkProblem?> open(KovaDevice device) => _run<KovaLinkProblem?>(
    (revision) => _open(device, revision),
    KovaLinkProblem.noAnswer,
  );

  Future<KovaLinkProblem?> _open(KovaDevice device, int revision) async {
    final endpoints = KovapilotEndpoints(
      host: device.host,
      port: device.port,
      secure: device.secure,
    );
    final comma = registrationFor(device);
    final current = _session;
    if (!device.secure) {
      _replace(null);
      health = null;
      problem = null;
      ownerRejected = false;
      _notify();
      return null;
    }
    if (!canSelect(device)) {
      return _fail(
        device.localNetwork
            ? KovaLinkProblem.identityMismatch
            : KovaLinkProblem.needsRegistration,
      );
    }
    if (current != null &&
        !current.isClosed &&
        current.endpoints == endpoints &&
        (device.localNetwork
            ? current.localNetworkPin == device.pin &&
                  (LocalEndpointPolicy.isTailnetAddress(device.host)
                      ? !current.sendsToken
                      : (current.sendsToken || ownerRejected || comma == null))
            : current.localNetworkPin == null &&
                  current.credentials?.pin == device.pin)) {
      return _ok(current, health);
    }
    final pin = device.pin!;
    final token =
        (device.localNetwork &&
                LocalEndpointPolicy.isTailnetAddress(device.host)) ||
            comma == null
        ? null
        : await tokens.read(pin);
    if (!_current(revision)) return KovaLinkProblem.noAnswer;
    if (!device.localNetwork && token == null) {
      return _fail(KovaLinkProblem.needsToken);
    }
    var rejected = false;
    var candidate = device.localNetwork
        ? GatewaySession(
            endpoints: endpoints,
            localNetworkPin: pin,
            credentials: token == null
                ? null
                : GatewayCredentials(pin: pin, token: token),
          )
        : _sessionFactory(
            endpoints,
            GatewayCredentials(pin: pin, token: token!),
          );
    var result = await check(candidate);
    // kova_kovaweb_1216_fix2: a read-only token (kovaweb '앱 연결') is kept
    // like an owner's - the comma says so with `reader`.
    if (_current(revision) &&
        device.localNetwork &&
        token != null &&
        (result.problem == KovaLinkProblem.tokenRejected ||
            (result.problem == null &&
                result.health?.owner != true &&
                result.health?.reader != true))) {
      candidate.close();
      rejected = result.problem == KovaLinkProblem.tokenRejected;
      candidate = GatewaySession(endpoints: endpoints, localNetworkPin: pin);
      result = await check(candidate);
    }
    if (!_current(revision) || result.problem != null) {
      candidate.close();
      return _current(revision)
          ? _fail(result.problem!)
          : KovaLinkProblem.noAnswer;
    }
    ownerRejected = rejected;
    _replace(candidate);
    if (comma != null) _remember(comma, endpoints);
    return _ok(candidate, result.health);
  }

  void _remember(
    RegisteredComma comma,
    KovapilotEndpoints endpoints, {
    bool prefer = true,
  }) {
    final updated = LocalEndpointPolicy.isTailnetAddress(endpoints.host)
        ? comma.withVpnHost(endpoints.host)
        : comma.at(endpoints.host, endpoints.port);
    unawaited(
      settings.update((s) {
        if (prefer ||
            s.registeredComma == null ||
            s.registeredComma?.pin == comma.pin) {
          return s.copyWith(registeredComma: updated);
        }
        return s.copyWith(
          otherCommas: [
            for (final c in s.registeredCommas.skip(1))
              if (c.pin != comma.pin) c,
            updated,
          ],
        );
      }),
    );
  }

  /// Authenticated `/v1/health` through [session]. Stores nothing.
  Future<GatewayCheck> check(GatewaySession session) async {
    final client = KovaParamsClient(
      Uri.parse(session.endpoints.origin),
      transport: session.transport,
      timeout: timeout,
    );
    try {
      final health = await client.health();
      if (session.endpoints.secure &&
          (health.bindScope != session.expectedScope ||
              health.authentication != session.wifiAuthentication)) {
        return (problem: KovaLinkProblem.notKova, health: health);
      }
      return (problem: null, health: health);
    } on KovaParamsException catch (error) {
      return (problem: problemOf(error.kind), health: null);
    }
  }

  static KovaLinkProblem problemOf(KovaFailureKind kind) => switch (kind) {
    KovaFailureKind.unauthorized => KovaLinkProblem.tokenRejected,
    KovaFailureKind.identity => KovaLinkProblem.identityMismatch,
    KovaFailureKind.notAllowed => KovaLinkProblem.notAllowed,
    KovaFailureKind.schema => KovaLinkProblem.versionMismatch,
    KovaFailureKind.timeout ||
    KovaFailureKind.transport => KovaLinkProblem.noAnswer,
    KovaFailureKind.http || KovaFailureKind.format => KovaLinkProblem.notKova,
  };

  /// Registers the comma at [host]:[port] with [pin] and [token] once the
  /// comma answered with that certificate and accepted that token. Nothing
  /// is saved otherwise. Other registrations are kept.
  Future<KovaLinkProblem?> register({
    required String host,
    required int port,
    required GatewayPin pin,
    required String token,
  }) => _run<KovaLinkProblem?>((revision) async {
    final candidate = _sessionFactory(
      KovapilotEndpoints(host: host, port: port, secure: true),
      GatewayCredentials(pin: pin, token: token),
    );
    final result = await check(candidate);
    if (result.problem case final problem?) {
      candidate.close();
      return problem;
    }
    if (!_current(revision)) {
      candidate.close();
      return KovaLinkProblem.noAnswer;
    }
    try {
      await tokens.write(pin, token);
    } catch (_) {
      candidate.close();
      rethrow;
    }
    final comma =
        settings.value.registeredCommas
            .where((c) => c.pin == pin)
            .firstOrNull ??
        RegisteredComma(pin: pin, host: host, port: port);
    if (!_current(revision)) {
      if (!_disposed) _remember(comma, candidate.endpoints, prefer: false);
      candidate.close();
      return KovaLinkProblem.noAnswer;
    }
    ownerRejected = false;
    _replace(candidate);
    _remember(comma, candidate.endpoints);
    return _ok(candidate, result.health);
  }, KovaLinkProblem.noAnswer);

  /// Asks the comma on automatic Wi-Fi to show an owner code on its screen.
  Future<OwnerCodeRequest> requestOwnerCode() async {
    final session = _session;
    if (session == null ||
        session.isClosed ||
        session.localNetworkPin == null) {
      return const OwnerCodeRefused(OwnerPairingText.failed);
    }
    final result = await OwnerPairingClient(session).requestCode();
    return identical(session, _session) && !session.isClosed
        ? result
        : const OwnerCodeRefused(OwnerPairingText.failed);
  }

  /// Sends the code from the comma screen. On success the owner token is
  /// stored, this comma becomes the registered one and the session sends
  /// the token from now on.
  Future<OwnerCodeResult> confirmOwnerCode(String code) {
    final requested = session;
    const cancelled = OwnerCodeFailed(OwnerPairingText.failed);
    return _run<OwnerCodeResult>((revision) async {
      if (requested != _session) return cancelled;
      final session = _session;
      final pin = session?.localNetworkPin;
      if (session == null || session.isClosed || pin == null) {
        return const OwnerCodeFailed(OwnerPairingText.failed);
      }
      final result = await OwnerPairingClient(session).confirm(code);
      if (result is! OwnerCodeAccepted) return result;
      // The gateway already issued (and rotated) this pin's owner token.
      // Preserve it even if a different selection is waiting, but do not
      // let the old acknowledgement take over the selected session.
      await tokens.write(pin, result.token);
      if (_disposed) return cancelled;
      final comma =
          registered ??
          RegisteredComma(
            pin: pin,
            host: session.endpoints.host,
            port: session.endpoints.port,
          );
      _remember(comma, session.endpoints, prefer: _current(revision));
      if (!_current(revision)) return cancelled;
      final owner = GatewaySession(
        endpoints: session.endpoints,
        credentials: GatewayCredentials(pin: pin, token: result.token),
        localNetworkPin: pin,
      );
      final checked = await check(owner);
      if (!_current(revision)) {
        owner.close();
        return cancelled;
      }
      if (checked.problem != null || checked.health?.owner != true) {
        owner.close();
        _notify();
        return const OwnerCodeFailed(
          '등록은 됐지만 콤마에 다시 연결하지 못했어요. 잠시 뒤 다시 연결해 주세요.',
        );
      }
      ownerRejected = false;
      _ok(owner, checked.health);
      return result;
    }, cancelled);
  }

  /// kova_kovaweb_1216_fix2 [인증 고침 A1] (D10 A): sends the one-time code
  /// made on kovaweb (네트워크 > 앱 연결) on the comma's Wi-Fi. The comma
  /// answers a read-only token: it is stored like an owner token, this comma
  /// becomes the registered one and the session sends it from now on (the VPN
  /// reads take it). It changes nothing on the comma.
  Future<AppLinkResult> confirmAppLinkCode(String code) {
    final requested = session;
    const cancelled = AppLinkFailed(AppLinkText.failed);
    return _run<AppLinkResult>((revision) async {
      if (requested != _session) return cancelled;
      final session = _session;
      final pin = session?.localNetworkPin;
      if (session == null || session.isClosed || pin == null) {
        return const AppLinkFailed(AppLinkText.wifiOnly);
      }
      final result = await AppLinkClient(session).confirm(code);
      if (result is! AppLinkAccepted) return result;
      // kovalink_review_fixes (L3): the phone's secure storage may refuse the
      // token. Then nothing is registered or shown as linked and the error
      // (it could carry the token) goes no further; the comma used the code
      // up, so a new one is made on kovaweb.
      try {
        await tokens.write(pin, result.token);
      } catch (_) {
        return const AppLinkFailed(AppLinkText.notSaved);
      }
      if (_disposed) return cancelled;
      final comma =
          registered ??
          RegisteredComma(
            pin: pin,
            host: session.endpoints.host,
            port: session.endpoints.port,
          );
      _remember(comma, session.endpoints, prefer: _current(revision));
      if (!_current(revision)) return cancelled;
      final reader = GatewaySession(
        endpoints: session.endpoints,
        credentials: GatewayCredentials(pin: pin, token: result.token),
        localNetworkPin: pin,
      );
      final checked = await check(reader);
      if (!_current(revision)) {
        reader.close();
        return cancelled;
      }
      if (checked.problem != null ||
          (checked.health?.reader != true && checked.health?.owner != true)) {
        reader.close();
        _notify();
        return const AppLinkFailed('연결은 됐지만 콤마에 다시 닿지 못했어요. 잠시 뒤 다시 연결해 주세요.');
      }
      ownerRejected = false;
      _ok(reader, checked.health);
      return result;
    }, cancelled);
  }

  /// Removes the registration and its token, and closes the session.
  Future<void> forget() async {
    final comma = registered;
    if (comma == null) return;
    await _run<bool>((revision) async {
      await tokens.delete(comma.pin);
      if (_disposed) return false;
      _replace(null);
      health = null;
      problem = null;
      ownerRejected = false;
      await settings.update((s) => s.withoutComma(comma));
      _notify();
      return true;
    }, false);
  }

  KovaLinkProblem? _ok(GatewaySession session, KovaGatewayHealth? health) {
    _replace(session);
    this.health = health;
    problem = null;
    _notify();
    return null;
  }

  KovaLinkProblem _fail(KovaLinkProblem problem) {
    this.problem = problem;
    _notify();
    return problem;
  }

  void _replace(GatewaySession? next) {
    final previous = _session;
    _session = next;
    if (previous != null && !identical(previous, next)) previous.close();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _replace(null);
    super.dispose();
  }
}
