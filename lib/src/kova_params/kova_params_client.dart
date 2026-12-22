// HTTP client for the kovapilot gateway settings API (docs/PROTOCOL.md,
// "Settings HTTP"). No request is ever treated as successful unless the
// gateway answered 200 with an authoritative document.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kovalink/src/kova_params/kova_params_document.dart';
import 'package:kovalink/src/models/vehicle_info.dart';
import 'package:kovalink/src/network/comma_link_text.dart';
import 'package:kovalink/src/network/gateway_pin.dart';
import 'package:kovalink/src/network/local_endpoint_policy.dart';

class KovaHttpResponse {
  const KovaHttpResponse(this.statusCode, this.body, {this.etag});
  final int statusCode;
  final String body;

  /// kova_gwlight_1222: the answer's ETag header (a gateway from
  /// kova_gwlight_1222 sends one with the settings document; null otherwise).
  final String? etag;
}

/// kova_gwlight_1222: a transport that can ask for a document only when it
/// changed (If-None-Match with the ETag held). A gateway from
/// kova_gwlight_1222 answers 304 with nothing when it is the same document;
/// an older one ignores the header and sends the whole document, as before.
abstract class KovaConditionalTransport {
  Future<KovaHttpResponse> getIfNoneMatch(
    Uri uri,
    Duration timeout,
    String? etag,
  );
}

/// Raw HTTP seam so tests can replace the network.
abstract class KovaParamsTransport {
  Future<KovaHttpResponse> get(Uri uri, Duration timeout);
  Future<KovaHttpResponse> postJson(Uri uri, String body, Duration timeout);
  void close();
}

/// dart:io transport. Bodies over [maxBodyBytes] are refused; a timed-out
/// request is aborted. A comma on Wi-Fi passes its session's client, which
/// checks the certificate pin, and [decorate] adds the token; [ownsClient]
/// false leaves that shared client open on [close].
class IoKovaParamsTransport
    implements KovaParamsTransport, KovaConditionalTransport {
  IoKovaParamsTransport({
    HttpClient? client,
    this.decorate,
    this.ownsClient = true,
  }) : _client = client ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 3);
    // Never use a system proxy for a local device.
    _client.findProxy = (_) => 'DIRECT';
  }

  static const maxBodyBytes = 1024 * 1024;
  final HttpClient _client;

  /// Called on every request before anything is sent (token header).
  final void Function(HttpClientRequest request)? decorate;
  final bool ownsClient;

  Future<KovaHttpResponse> _send(
    Future<HttpClientRequest> Function() open,
    Duration timeout, [
    String? body,
    String? ifNoneMatch,
  ]) async {
    HttpClientRequest? request;
    Future<KovaHttpResponse> run() async {
      request = await open();
      request!.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (ifNoneMatch != null) {
        request!.headers.set(HttpHeaders.ifNoneMatchHeader, ifNoneMatch);
      }
      decorate?.call(request!);
      if (body != null) {
        final bytes = utf8.encode(body);
        request!.headers.contentType = ContentType.json;
        request!.contentLength = bytes.length;
        request!.add(bytes);
      }
      final response = await request!.close();
      final chunks = <int>[];
      await for (final chunk in response) {
        chunks.addAll(chunk);
        if (chunks.length > maxBodyBytes) {
          throw const HttpException('gateway 응답이 너무 큽니다.');
        }
      }
      return KovaHttpResponse(
        response.statusCode,
        utf8.decode(chunks, allowMalformed: false),
        etag: response.headers.value(HttpHeaders.etagHeader),
      );
    }

    try {
      return await run().timeout(timeout);
    } on TimeoutException {
      request?.abort();
      rethrow;
    }
  }

  @override
  Future<KovaHttpResponse> get(Uri uri, Duration timeout) =>
      _send(() => _client.getUrl(uri), timeout);

  @override
  Future<KovaHttpResponse> postJson(Uri uri, String body, Duration timeout) =>
      _send(() => _client.postUrl(uri), timeout, body);

  @override
  Future<KovaHttpResponse> getIfNoneMatch(
    Uri uri,
    Duration timeout,
    String? etag,
  ) => _send(() => _client.getUrl(uri), timeout, null, etag);

  @override
  void close() {
    if (ownsClient) _client.close(force: true);
  }
}

enum KovaFailureKind {
  timeout,
  transport,
  http,
  format,
  schema,

  /// 401: the token was refused.
  unauthorized,

  /// 403 `wifi_client_required` / `local_client_required`.
  notAllowed,

  /// The certificate pin is not the registered comma's; nothing was sent.
  identity,
}

class KovaParamsException implements Exception {
  const KovaParamsException(this.kind, this.message, {this.statusCode});
  final KovaFailureKind kind;
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class KovaGatewayHealth {
  const KovaGatewayHealth({
    required this.status,
    required this.schemaVersion,
    this.bindScope,
    this.authentication,
    this.owner,
    this.ownerRegistered,
    this.ownerPairing,
    this.ownerPairingAllowed,
    this.reader,
    this.appLink,
  });
  final String status;
  final int schemaVersion;
  final String? bindScope;
  final String? authentication;

  /// Wi-Fi: this request carried the comma owner's token (null: older
  /// kovapilot that does not say).
  final bool? owner;

  /// Wi-Fi: some phone is registered as the owner.
  final bool? ownerRegistered;

  /// Wi-Fi: the comma can show an owner code (automatic Wi-Fi).
  final bool? ownerPairing;

  /// Request-time server decision; consumers must expire it after 10 seconds.
  final bool? ownerPairingAllowed;

  /// kova_kovaweb_1216_fix2: this request carried a read-only token (kovaweb
  /// '앱 연결') - it reads the comma, over the VPN too, and is never an owner
  /// (null: a kovapilot that does not say).
  final bool? reader;

  /// kova_kovaweb_1216_fix2: the comma gives a read-only token for a code
  /// made on kovaweb, on this Wi-Fi (`POST /v1/app-link/confirm`).
  final bool? appLink;
}

sealed class KovaUpdateOutcome {
  const KovaUpdateOutcome();
}

/// 200: the gateway stored the value and returned the new document.
class KovaUpdateApplied extends KovaUpdateOutcome {
  const KovaUpdateApplied(this.document);
  final KovaParamsDocument document;
}

/// 409 revision_conflict: someone changed the document first.
class KovaUpdateConflict extends KovaUpdateOutcome {
  const KovaUpdateConflict();
}

/// 4xx/5xx with an error code; nothing was stored.
class KovaUpdateRejected extends KovaUpdateOutcome {
  const KovaUpdateRejected({
    required this.code,
    required this.statusCode,
    required this.reason,
  });
  final String code;
  final int statusCode;

  /// Korean, user-facing; never the raw gateway message.
  final String reason;
}

/// No answer in time. The value may or may not have been stored.
class KovaUpdateTimedOut extends KovaUpdateOutcome {
  const KovaUpdateTimedOut();
}

/// Transport/format failure. The value may or may not have been stored.
class KovaUpdateFailed extends KovaUpdateOutcome {
  const KovaUpdateFailed(this.message);
  final String message;
}

/// Maps a gateway error to a short Korean reason without echoing details.
String kovaRejectionReason(String code, String message) {
  final lower = message.toLowerCase();
  return switch (code) {
    'update_forbidden' when lower.contains('parked and disengaged') =>
      '완전히 정차(P 또는 D+브레이크)하고 주행보조를 해제한 뒤 다시 해 주세요.',
    'update_forbidden' when lower.contains('parked') =>
      'P에 두고 완전히 정차한 뒤 다시 해 주세요.',
    'update_forbidden' when lower.contains('offroad') =>
      '이 버전에서는 시동을 꺼야 저장할 수 있어요. 시동을 켠 채 저장하려면 kovapilot을 업데이트해 주세요.',
    'update_forbidden' when lower.contains('read-only') =>
      '읽기 전용 항목이라 바꿀 수 없어요.',
    'update_forbidden' => '차에서 이 변경을 막았어요.',
    'invalid_value' when lower.contains('unknown setting') =>
      '차가 모르는 항목이에요. 새로고침해 주세요.',
    'invalid_value' when lower.contains('out of range') =>
      '차에서 쓸 수 있는 범위를 벗어났어요.',
    'invalid_value' => '차에서 받을 수 없는 값이에요.',
    'invalid_request' || 'invalid_json' => '차가 요청을 읽지 못했어요. 앱을 업데이트해 주세요.',
    'kova_params_unavailable' => '차에서 설정을 불러올 수 없어요. 잠시 뒤 다시 해 주세요.',
    'local_client_required' => '콤마를 찾았지만 아직 휴대폰 연결을 허용하지 않아요.',
    'authentication_required' => KovaLinkText.message(
      KovaLinkProblem.tokenRejected,
    ),
    'wifi_client_required' => KovaLinkText.message(KovaLinkProblem.notAllowed),
    _ => '차에서 변경을 막았어요.',
  };
}

/// kova_gwlight_1222: one settings read - the [document], or [unchanged]
/// (the gateway said 304 for the ETag sent: keep the one held). [etag] is the
/// answer's (null from an older gateway, which never says 304).
class KovaParamsFetch {
  const KovaParamsFetch(KovaParamsDocument this.document, this.etag)
    : unchanged = false;
  const KovaParamsFetch.unchanged(this.etag)
    : document = null,
      unchanged = true;
  final KovaParamsDocument? document;
  final String? etag;
  final bool unchanged;
}

class KovaParamsClient {
  KovaParamsClient(
    this.baseUri, {
    KovaParamsTransport? transport,
    this.timeout = const Duration(seconds: 5),
  }) : transport = transport ?? IoKovaParamsTransport();

  /// Validates [endpoint] with the local-only policy first.
  static KovaParamsClient? tryCreate(
    String endpoint, {
    KovaParamsTransport? transport,
    Duration timeout = const Duration(seconds: 5),
    void Function(String error)? onError,
  }) {
    final error = LocalEndpointPolicy.validateSettings(endpoint);
    if (error != null) {
      onError?.call(error);
      return null;
    }
    return KovaParamsClient(
      LocalEndpointPolicy.settingsBase(endpoint),
      transport: transport,
      timeout: timeout,
    );
  }

  final Uri baseUri;
  final KovaParamsTransport transport;
  final Duration timeout;

  Uri _uri(String path) => baseUri.replace(path: path);

  Future<KovaHttpResponse> _guard(
    Future<KovaHttpResponse> Function() call,
  ) async {
    try {
      return await call();
    } on TimeoutException {
      throw const KovaParamsException(
        KovaFailureKind.timeout,
        '차에서 응답이 없어요. 잠시 뒤 다시 해 주세요.',
      );
    } on FormatException {
      throw const KovaParamsException(
        KovaFailureKind.format,
        '차에서 받은 내용을 읽을 수 없어요.',
      );
    } on GatewayIdentityMismatch {
      throw KovaParamsException(
        KovaFailureKind.identity,
        KovaLinkText.message(KovaLinkProblem.identityMismatch),
      );
    } on GatewayOriginRefused {
      throw const KovaParamsException(
        KovaFailureKind.transport,
        '차에 연결할 수 없어요. 같은 네트워크에 있는지 확인해 주세요.',
      );
    } on IOException {
      throw const KovaParamsException(
        KovaFailureKind.transport,
        '차에 연결할 수 없어요. 같은 네트워크에 있는지 확인해 주세요.',
      );
    }
  }

  /// 401 and 403 answers from a comma on Wi-Fi, or null for others.
  static KovaParamsException? _accessError(KovaHttpResponse response) {
    if (response.statusCode == 401) {
      return KovaParamsException(
        KovaFailureKind.unauthorized,
        KovaLinkText.message(KovaLinkProblem.tokenRejected),
        statusCode: 401,
      );
    }
    if (response.statusCode == 403) {
      Object? json;
      try {
        json = jsonDecode(response.body);
      } on FormatException {
        json = null;
      }
      final code = _error(json)?.$1;
      // local_client_required (a loopback-only gateway) keeps its own
      // message: see kovaRejectionReason.
      if (code == 'wifi_client_required') {
        return KovaParamsException(
          KovaFailureKind.notAllowed,
          KovaLinkText.message(KovaLinkProblem.notAllowed),
          statusCode: 403,
        );
      }
    }
    return null;
  }

  static Object? _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const KovaParamsException(
        KovaFailureKind.format,
        '차에서 받은 내용을 읽을 수 없어요.',
      );
    }
  }

  static (String, String)? _error(Object? decoded) {
    if (decoded is Map && decoded['error'] is Map) {
      final error = decoded['error'] as Map;
      final code = error['code'];
      final message = error['message'];
      if (code is String) return (code, message is String ? message : '');
    }
    return null;
  }

  Future<KovaGatewayHealth> health() async {
    final response = await _guard(
      () => transport.get(_uri('/v1/health'), timeout),
    );
    if (_accessError(response) case final error?) throw error;
    if (response.statusCode != 200) {
      throw KovaParamsException(
        KovaFailureKind.http,
        '차에 연결하지 못했어요. 잠시 뒤 다시 해 주세요.',
        statusCode: response.statusCode,
      );
    }
    final json = _decode(response.body);
    if (json is! Map || json['status'] is! String) {
      throw const KovaParamsException(
        KovaFailureKind.format,
        '차에서 받은 내용을 읽을 수 없어요.',
      );
    }
    final major = kovaSchemaMajor(json['schemaVersion']);
    if (major != supportedKovaParamsSchema) {
      throw const KovaParamsException(
        KovaFailureKind.schema,
        '차의 kovapilot 버전과 맞지 않아요. 앱을 업데이트해 주세요.',
      );
    }
    return KovaGatewayHealth(
      status: json['status'] as String,
      schemaVersion: major!,
      bindScope: json['bindScope'] is String
          ? json['bindScope'] as String
          : null,
      authentication: json['authentication'] is String
          ? json['authentication'] as String
          : null,
      owner: json['owner'] is bool ? json['owner'] as bool : null,
      ownerRegistered: json['ownerRegistered'] is bool
          ? json['ownerRegistered'] as bool
          : null,
      ownerPairingAllowed: json['ownerPairingAllowed'] is bool
          ? json['ownerPairingAllowed'] as bool
          : null,
      ownerPairing: json['ownerPairing'] is bool
          ? json['ownerPairing'] as bool
          : null,
      reader: json['reader'] is bool ? json['reader'] as bool : null,
      appLink: json['appLink'] is bool ? json['appLink'] as bool : null,
    );
  }

  KovaParamsDocument _document(Object? json) {
    try {
      return KovaParamsDocument.fromJson(json);
    } on KovaParamsSchemaUnsupported catch (error) {
      throw KovaParamsException(KovaFailureKind.schema, error.message);
    } on KovaParamsFormatException {
      // The parser's reason is for developers; the screen gets one line.
      throw const KovaParamsException(
        KovaFailureKind.format,
        '차에서 받은 설정을 읽을 수 없어요.',
      );
    }
  }

  Future<KovaParamsDocument> fetch() async {
    final response = await _guard(
      () => transport.get(_uri('/v1/kova-params'), timeout),
    );
    return _fetched(response);
  }

  /// kova_gwlight_1222: reads the document, sending [etag] (the one held)
  /// when the transport can: a 304 for it is [KovaParamsFetch.unchanged].
  /// A transport without [KovaConditionalTransport] reads as [fetch].
  Future<KovaParamsFetch> fetchIfChanged(String? etag) async {
    final transport = this.transport;
    if (transport is! KovaConditionalTransport) {
      return KovaParamsFetch(await fetch(), null);
    }
    final conditional = transport as KovaConditionalTransport;
    final response = await _guard(
      () => conditional.getIfNoneMatch(_uri('/v1/kova-params'), timeout, etag),
    );
    if (etag != null && response.statusCode == 304) {
      return KovaParamsFetch.unchanged(response.etag ?? etag);
    }
    return KovaParamsFetch(_fetched(response), response.etag);
  }

  KovaParamsDocument _fetched(KovaHttpResponse response) {
    if (_accessError(response) case final error?) throw error;
    final json = _decode(response.body);
    if (response.statusCode != 200) {
      final error = _error(json);
      throw KovaParamsException(
        KovaFailureKind.http,
        error == null
            ? '설정을 불러오지 못했어요. 잠시 뒤 다시 해 주세요.'
            : kovaRejectionReason(error.$1, error.$2),
        statusCode: response.statusCode,
      );
    }
    return _document(json);
  }

  /// Reuses settings' pinned/authenticated transport. Only 404/501 are legacy.
  Future<VehicleInfoSnapshot?> fetchVehicleInfo() async {
    final response = await _guard(
      () => transport.get(_uri('/v1/vehicle-info'), timeout),
    );
    if (_accessError(response) case final error?) throw error;
    if (response.statusCode == 404 || response.statusCode == 501) return null;
    if (response.statusCode != 200) {
      throw KovaParamsException(
        KovaFailureKind.http,
        '차량 정보를 불러오지 못했어요.',
        statusCode: response.statusCode,
      );
    }
    try {
      return VehicleInfoSnapshot.fromJson(_decode(response.body));
    } on FormatException {
      throw const KovaParamsException(
        KovaFailureKind.format,
        '차량 정보를 읽을 수 없어요.',
      );
    }
  }

  Future<KovaUpdateOutcome> update(
    String key,
    Object? value,
    int expectedRevision, {
    Object? expectedValue,
  }) async {
    final body = jsonEncode({
      'key': key,
      'value': value,
      'expectedRevision': expectedRevision,
      'expectedValue': ?expectedValue,
    });
    final KovaHttpResponse response;
    try {
      response = await _guard(
        () => transport.postJson(_uri('/v1/kova-params/update'), body, timeout),
      );
    } on KovaParamsException catch (error) {
      return error.kind == KovaFailureKind.timeout
          ? const KovaUpdateTimedOut()
          : KovaUpdateFailed(error.message);
    }
    final Object? json;
    try {
      json = _decode(response.body);
    } on KovaParamsException catch (error) {
      return KovaUpdateFailed(error.message);
    }
    if (response.statusCode == 200) {
      try {
        return KovaUpdateApplied(_document(json));
      } on KovaParamsException catch (error) {
        return KovaUpdateFailed(error.message);
      }
    }
    final error = _error(json);
    if (error == null) {
      return const KovaUpdateFailed('차에서 받은 내용을 읽을 수 없어요.');
    }
    if (response.statusCode == 409 && error.$1 == 'revision_conflict') {
      return const KovaUpdateConflict();
    }
    return KovaUpdateRejected(
      code: error.$1,
      statusCode: response.statusCode,
      reason: kovaRejectionReason(error.$1, error.$2),
    );
  }

  void close() => transport.close();
}
