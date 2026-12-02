import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/network/local_endpoint_policy.dart';
import 'models.dart';

class ModelApiException implements Exception {
  const ModelApiException(this.code, {this.uncertain = false});
  final String code;
  final bool uncertain;
  @override
  String toString() => reasonText(code);
}

class ModelsClient {
  ModelsClient(String endpoint, this.transport)
    : base = LocalEndpointPolicy.settingsBase(endpoint) {
    if (LocalEndpointPolicy.validateSettings(endpoint) != null) {
      throw const FormatException('Invalid endpoint');
    }
  }
  final Uri base;
  final KovaParamsTransport transport;
  Future<Object?> call(String path, [Map<String, dynamic>? body]) async {
    try {
      final uri = base.replace(
        path: '/v1/models$path',
        query: null,
        fragment: null,
      );
      final response = await (body == null
          ? transport.get(uri, const Duration(seconds: 8))
          : transport.postJson(
              uri,
              jsonEncode(body),
              const Duration(seconds: 8),
            ));
      Object? json;
      try {
        json = jsonDecode(response.body);
      } catch (_) {
        json = null;
      }
      if (response.statusCode != 200 && response.statusCode != 202) {
        final code = json is Map && json['error'] is Map
            ? (json['error'] as Map)['code']
            : null;
        throw ModelApiException(
          response.statusCode == 404 || response.statusCode == 405
              ? 'unsupported'
              : code is String
              ? code
              : 'http',
          // A proxy/server failure can hide a committed mutation. Replay only
          // the exact ID/body, and only after another explicit driver action.
          uncertain: body != null && response.statusCode >= 500,
        );
      }
      if (json is! Map<String, dynamic> ||
          (body != null &&
              (json['error'] != null ||
                  json['revision'] is! int ||
                  (json['revision'] as int) < 0))) {
        throw ModelApiException('format', uncertain: body != null);
      }
      return json;
    } on ModelApiException {
      rethrow;
    } on TimeoutException {
      throw const ModelApiException('transport', uncertain: true);
    } on IOException {
      throw const ModelApiException('transport', uncertain: true);
    } on FormatException {
      throw ModelApiException('format', uncertain: body != null);
    }
  }

  Future<ModelSnapshot> status() async {
    try {
      return ModelSnapshot(await call(''));
    } on FormatException {
      throw const ModelApiException('format');
    }
  }
}
