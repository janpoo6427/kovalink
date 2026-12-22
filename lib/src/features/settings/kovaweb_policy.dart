// kovalink_webtab_1217 (janpoo 12/17 10:03 글 1582926276996366438): the
// comma's settings web (kovaweb, kovapilot gateway/kovaweb/app.py WEB_PORT
// 8085) opens inside the settings > kovapilot tab. These are the pure rules:
// whose kovaweb (address and pin), whether a TLS certificate error may be
// passed, and which navigations stay in the view. No Flutter, no network.
//
// TLS (비서실장님 12/17 10:1x): kovaweb is served with the same TLS context
// and server.pem as the KovaLink API (kovapilot gateway/lan.py 230-232 and
// 394-396), so the pin the app already holds for the comma ([GatewayPin],
// SHA-256 of the DER SubjectPublicKeyInfo) is compared with the certificate
// the web view hands over in its TLS error callback, with the app's own
// [GatewayPin.ofCertificateDer].
//
// 한계 (숨기지 않음, '강제 핀' 아님): 플랫폼 기본 인증 검증 + 자체서명 오류 시 핀 비교,
// 모든 연결의 강제 핀 검증은 아님. 핀 비교는 플랫폼이 인증서 검증 오류를 낼 때만 돎.
// 플랫폼 검증을 통과하는 인증서(정상 PKI·사용자/기관 설치 CA)에는 비교가 안 돎 — 앱 API 의
// 엄격한 핀보다 약함. Android 는 오류 때만 불리고 승인이 기억될 수 있음 — kovalink_webtab_fix4:
// 새 웹뷰마다 첫 요청 전에 clearSslPreferences 를 부르고, 그 표·연결이 콤마마다 따로인 프로필에
// 묶이는지는 Chromium 구현 기준 추정(실기기 미확인).
import 'package:flutter/foundation.dart';
import 'package:kovalink/src/features/connect/kovaweb_card.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/local_endpoint_policy.dart';
import 'package:kovalink/src/network/device_discovery.dart';

/// One comma's kovaweb: its selected LAN or connected VPN IPv4 and pin.
@immutable
class KovawebTarget {
  const KovawebTarget({required this.host, required this.pin});

  /// The comma's private Wi-Fi IPv4 or the current pinned VPN session's IP.
  final String host;

  /// The comma's certificate pin: the registered one, else the one the
  /// current session checks on every connection.
  final GatewayPin pin;

  /// `https://<host>:8085/` - no token, query or user info.
  Uri get origin =>
      Uri(scheme: 'https', host: host, port: kovawebPort, path: '/');

  @override
  bool operator ==(Object other) =>
      other is KovawebTarget && other.host == host && other.pin.matches(pin);

  @override
  int get hashCode => Object.hash(host, pin);

  @override
  String toString() => 'KovawebTarget($host, ${pin.short})';
}

/// The kovaweb of the comma the app has picked, or null.
///
/// With a live session that comma is the session's: the pin is its
/// registration's when it is registered (the same value), else the pin the
/// session checks on every connection; the address is the session's when it
/// is a private Wi-Fi IPv4 or a secure VPN API session, else the
/// registration's last LAN address. A current VPN IP wins over saved Wi-Fi. Without a
/// session it is the preferred registration. This does not wait for the
/// road view or ask the comma anything: no health check, owner or VPN
/// registration is needed (비서실장님 12/17 10:14). Without an address or a
/// pin there is nothing to open (no trust on first use).
KovawebTarget? kovawebTargetFor({
  GatewaySession? session,
  List<RegisteredComma> registered = const [],
}) {
  if (session != null && !session.isClosed) {
    final pin = session.credentials?.pin ?? session.localNetworkPin;
    if (pin == null) return null;
    final registration = registered
        .where((comma) => comma.pin.matches(pin))
        .firstOrNull;
    final endpoints = session.endpoints;
    // Only reuse the selected pinned VPN API session. Do not broaden the
    // external-browser helper or discover/guess VPN peers from saved data.
    final vpnHost =
        endpoints.secure &&
            endpoints.port == kovaGatewayTailnetPort &&
            LocalEndpointPolicy.isTailnetAddress(endpoints.host)
        ? endpoints.host
        : null;
    final host =
        vpnHost ??
        kovawebUri(endpoints.host)?.host ??
        kovawebUri(registration?.host)?.host;
    return host == null
        ? null
        : KovawebTarget(host: host, pin: registration?.pin ?? pin);
  }
  final preferred = registered.firstOrNull;
  final host = kovawebUri(preferred?.host)?.host;
  return preferred == null || host == null
      ? null
      : KovawebTarget(host: host, pin: preferred.pin);
}

/// What the TLS error callback of the web view may answer.
enum KovawebTlsVerdict {
  /// The certificate is the comma's: the error may be passed.
  proceed,

  /// Another key than the comma's.
  otherCertificate,

  /// No certificate came with the error (Android before 10 gives none).
  noCertificate,

  /// The certificate could not be read.
  unreadableCertificate,

  /// The error is for another address than this kovaweb.
  otherOrigin,

  /// The view or the target that asked is not the current one any more.
  stale,
}

/// [proceed] only when the view that asked is still the current one, the
/// error is for this kovaweb (https, the comma's IP, 8085) and the
/// certificate that came with the error has the comma's pin. Everything
/// else is cancelled: no trust-all, no answer from a check made beforehand.
KovawebTlsVerdict judgeKovawebTls({
  required KovawebTarget target,
  required bool current,
  required String? scheme,
  required String? host,
  required int? port,
  required List<int>? certificateDer,
}) {
  if (!current) return KovawebTlsVerdict.stale;
  if (scheme?.toLowerCase() != 'https' ||
      host == null ||
      host.toLowerCase() != target.host.toLowerCase() ||
      port != kovawebPort) {
    return KovawebTlsVerdict.otherOrigin;
  }
  if (certificateDer == null || certificateDer.isEmpty) {
    return KovawebTlsVerdict.noCertificate;
  }
  GatewayPin? presented;
  try {
    presented = GatewayPin.ofCertificateDer(certificateDer);
  } on Object {
    presented = null;
  }
  if (presented == null) return KovawebTlsVerdict.unreadableCertificate;
  return presented.matches(target.pin)
      ? KovawebTlsVerdict.proceed
      : KovawebTlsVerdict.otherCertificate;
}

/// True when [url] is this kovaweb's own origin (https, the comma's IP,
/// port 8085, no user info). Everything else stays out of the view and is
/// not opened anywhere else either. kovaweb's plain-http answer on the same
/// port is a 308 to exactly this origin, so only that redirect is followed.
bool kovawebKeeps(KovawebTarget target, String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      uri.scheme.toLowerCase() == 'https' &&
      uri.userInfo.isEmpty &&
      uri.host.toLowerCase() == target.host.toLowerCase() &&
      uri.hasPort &&
      uri.port == kovawebPort;
}

/// Why the kovapilot tab shows no kovaweb.
enum KovawebProblem {
  /// No address or pin for the picked comma yet.
  noComma,

  /// No address yet and 자동 연결 is off.
  autoConnectOff,

  /// The certificate is not the comma's.
  otherCertificate,

  /// The certificate could not be checked (none, unreadable, other address).
  certificateUnchecked,

  /// The page could not be reached.
  unreachable,

  /// No answer in time.
  timeout,

  /// kovaweb answered the page with an error status.
  refused,

  /// The web data of this comma's removed registration is not cleared yet;
  /// a new registration of it opens only after that.
  cookiesNotCleared,

  /// This comma's registration changed (removed, or removed and registered
  /// again) while its web storage was being picked: that attempt ended with
  /// nothing (kovalink_webtab_fix6).
  registrationChanged,

  /// This comma's own web storage could not be written down on the phone.
  profileNotSaved,

  /// This phone's Android WebView has no separate profiles (MULTI_PROFILE).
  profileUnsupported,

  /// The web view could not be bound to this comma's own profile.
  profileFailed,

  /// Not opened inside the app on this platform in this version (iOS).
  platformBlocked,

  /// No web view on this device.
  unsupported,
}

KovawebProblem kovawebProblemOf(KovawebTlsVerdict verdict) =>
    verdict == KovawebTlsVerdict.otherCertificate
    ? KovawebProblem.otherCertificate
    : KovawebProblem.certificateUnchecked;

abstract final class KovawebText {
  static const title = '콤마 설정 웹(kovaweb)';
  static const tryConnect = '접속 시도';

  /// One line under the title.
  static const about = '콤마 설정을 열려면 Wi-Fi나 VPN으로 연결해 주세요.';

  static String problem(KovawebProblem problem) => switch (problem) {
    KovawebProblem.noComma => '콤마가 연결되어 있지 않습니다.',
    KovawebProblem.autoConnectOff => '콤마가 연결되어 있지 않습니다.',
    KovawebProblem.otherCertificate =>
      '등록한 콤마와 인증서가 달라 연결을 막았어요. 콤마가 맞는지 확인한 뒤 다시 등록해 주세요.',
    KovawebProblem.certificateUnchecked => '콤마 인증서를 확인하지 못해 열지 않았어요.',
    KovawebProblem.unreachable =>
      '콤마 설정을 열 수 없어요. Wi-Fi·VPN 연결과 kovapilot 버전을 확인해 주세요.',
    KovawebProblem.timeout => '콤마가 응답하지 않아요. Wi-Fi·VPN 연결을 확인해 주세요.',
    KovawebProblem.refused => '콤마가 연결을 거절했어요.',
    KovawebProblem.cookiesNotCleared =>
      '이전 로그인 정보를 지우지 못했어요. \'접속 시도\'를 눌러 다시 정리해 주세요.',
    KovawebProblem.registrationChanged => '콤마 등록 정보가 바뀌었어요. \'접속 시도\'를 눌러 주세요.',
    KovawebProblem.profileNotSaved =>
      '콤마 설정 화면을 준비하지 못했어요. 휴대폰에 필요한 정보를 저장할 수 없습니다.',
    KovawebProblem.profileUnsupported =>
      'Android System WebView 업데이트가 필요해요. 업데이트 후 \'접속 시도\'를 눌러 주세요.',
    KovawebProblem.profileFailed => '콤마 설정 화면을 준비하지 못했어요. 다시 시도해 주세요.',
    KovawebProblem.platformBlocked => 'iPhone·iPad에서는 아직 앱 안에서 콤마 설정을 열 수 없어요.',
    KovawebProblem.unsupported => '이 기기에서는 앱 안에서 콤마 설정 웹을 열 수 없어요.',
  };
}
