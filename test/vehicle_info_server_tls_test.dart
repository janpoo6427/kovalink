import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/kovapilot_endpoints.dart';
import 'support/fake_wifi_gateway.dart';

void main() {
  test(
    'actual server responses traverse pinned authenticated TLS client',
    () async {
      final server = await HttpServer.bindSecure(
        '127.0.0.1',
        0,
        fixtureServerContext('device_a'),
      );
      addTearDown(() => server.close(force: true));
      final files = [
        '2_big_running',
        '4_big_failed_local_running',
        '5_pid_start_time_changed',
        '6_modelv2_stale',
        '7_offroad',
      ];
      int index = 0;
      server.listen((req) async {
        expect(req.uri.path, '/v1/vehicle-info');
        expect(req.headers.value('authorization'), 'Bearer $testToken');
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          File(
            'test/fixtures/vehicle_info_server/${files[index++]}.json',
          ).readAsStringSync(),
        );
        await req.response.close();
      });
      final session = GatewaySession(
        endpoints: KovapilotEndpoints(
          host: '127.0.0.1',
          port: server.port,
          secure: true,
        ),
        credentials: GatewayCredentials(
          pin: fixturePin(pinDeviceA),
          token: testToken,
        ),
      );
      addTearDown(session.close);
      final client = KovaParamsClient(
        Uri.parse('https://127.0.0.1:${server.port}'),
        transport: session.transport,
      );
      for (final file in files) {
        final info = (await client.fetchVehicleInfo())!;
        final raw = jsonDecode(
          File(
            'test/fixtures/vehicle_info_server/$file.json',
          ).readAsStringSync(),
        );
        expect(info.running, raw['models']['running']);
        expect(info.selectedVehicleName, raw['selectedVehicleName']);
        expect(info.localModel.toJson(), raw['models']['local']);
        expect(info.bigModel.toJson(), raw['models']['big']);
      }
      expect(index, 5);
    },
  );
}
