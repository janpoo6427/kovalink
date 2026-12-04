import 'dart:convert';

import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/network/tailscale_vpn.dart';
import 'package:kovalink/src/services/comma_link.dart';

enum LabAccessAction { status, add }

class LabAccessStatus {
  const LabAccessStatus({
    required this.state,
    required this.sshEnabled,
    required this.willEnable,
    required this.canChange,
    required this.hostname,
  });
  final String state;
  bool get installed => state == 'installed';
  final bool sshEnabled;
  final bool willEnable;
  final bool canChange;
  final String? hostname;
  static final _hostname = RegExp(
    r'^[a-zA-Z0-9](?:[a-zA-Z0-9.-]{0,251}[a-zA-Z0-9])?$',
  );

  static LabAccessStatus decode(
    KovaHttpResponse response,
    LabAccessAction action,
  ) {
    if (response.statusCode != 200) {
      throw LabAccessException(switch (response.statusCode) {
        401 || 403 => '이 장치의 소유자 연결을 확인해 주세요.',
        404 => '이 콤마는 실험실 키 기능을 지원하지 않아요. kovapilot을 업데이트해 주세요.',
        409 => 'P·시동 꺼짐 상태에서만 키를 추가해 주세요.',
        503 => '콤마의 실험실 키 서비스가 아직 준비되지 않았어요.',
        _ => '키 추가 결과를 확인할 수 없어요. 상태를 다시 확인해 주세요.',
      });
    }
    try {
      final value = jsonDecode(response.body);
      if (value is! Map<String, dynamic>) throw const FormatException();
      final key = value['key'];
      final ssh = value['ssh'];
      final host = value['hostname'];
      if (key is! Map<String, dynamic> ||
          ssh is! Map<String, dynamic> ||
          !const {'installed', 'missing', 'outdated'}.contains(key['state']) ||
          ssh['enabled'] is! bool ||
          ssh['willEnable'] is! bool ||
          ssh['user'] != 'comma' ||
          value['canChange'] is! bool ||
          !value.containsKey('hostname') ||
          (host != null && (host is! String || !_hostname.hasMatch(host)))) {
        throw const FormatException();
      }
      if (action == LabAccessAction.add) {
        final changed = value['changed'];
        if (changed is! Map<String, dynamic> ||
            changed['added'] is! bool ||
            changed['replaced'] is! int ||
            (changed['replaced'] as int) < 0 ||
            changed['sshEnabled'] is! bool) {
          throw const FormatException();
        }
      }
      final result = LabAccessStatus(
        state: key['state'] as String,
        sshEnabled: ssh['enabled'] as bool,
        willEnable: ssh['willEnable'] as bool,
        canChange: value['canChange'] as bool,
        hostname: host as String?,
      );
      if (action == LabAccessAction.add &&
          (!result.installed || !result.sshEnabled)) {
        throw const LabAccessException('키 저장 결과가 요청과 달라요. 상태를 다시 확인해 주세요.');
      }
      return result;
    } on FormatException {
      throw const LabAccessException('콤마의 실험실 키 응답 형식이 올바르지 않아요.');
    }
  }
}

class LabAccessClient {
  const LabAccessClient(this.link);
  final CommaLink link;
  bool get canManage => TailscaleVpnClient(link).canManage;

  Future<LabAccessStatus> run(LabAccessAction action) async {
    final session = link.session;
    final pin = link.registered?.pin;
    if (!canManage || session == null || pin == null) {
      throw const LabAccessException('같은 Wi-Fi에서 소유자 연결을 먼저 확인해 주세요.');
    }
    final base = session.endpoints.origin;
    const timeout = Duration(seconds: 8);
    late KovaHttpResponse response;
    try {
      response = action == LabAccessAction.status
          ? await session.transport.get(
              Uri.parse('$base/v1/lab-access'),
              timeout,
            )
          : await session.transport.postJson(
              Uri.parse('$base/v1/lab-access/install'),
              '',
              timeout,
            );
    } on Exception {
      if (!identical(link.session, session) ||
          session.isClosed ||
          link.registered?.pin != pin ||
          !canManage) {
        throw const LabAccessException('연결된 콤마가 바뀌었어요. 창을 닫고 다시 열어 주세요.');
      }
      rethrow;
    }
    if (!identical(link.session, session) ||
        session.isClosed ||
        link.registered?.pin != pin ||
        !canManage) {
      throw const LabAccessException('연결된 콤마가 바뀌었어요. 창을 닫고 다시 열어 주세요.');
    }
    return LabAccessStatus.decode(response, action);
  }
}

class LabAccessException implements Exception {
  const LabAccessException(this.message);
  final String message;
}
