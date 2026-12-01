import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/kova_params/kova_params_client.dart';
import 'package:kovalink/src/network/gateway_session.dart';
import 'package:kovalink/src/network/kovapilot_endpoints.dart';
import 'support/fake_wifi_gateway.dart';

void main() {
  test(
    'vehicle-info uses authenticated pinned TLS and refuses wrong identity before HTTP',
    () async {
      final gateway = await FakeWifiGateway.start(address: '127.0.0.1');
      addTearDown(gateway.close);
      GatewaySession session(String pin) => GatewaySession(
        endpoints: KovapilotEndpoints(
          host: gateway.address,
          port: gateway.port,
          secure: true,
        ),
        credentials: GatewayCredentials(pin: fixturePin(pin), token: testToken),
      );
      final good = session(pinDeviceA);
      addTearDown(good.close);
      final client = KovaParamsClient(
        Uri.parse(gateway.origin),
        transport: good.transport,
      );
      // Legacy fixture answers 404, still proving routing and authentication.
      expect(await client.fetchVehicleInfo(), isNull);
      expect(gateway.requests.single.path, '/v1/vehicle-info');
      expect(gateway.requests.single.authorization, 'Bearer $testToken');
      final wrong = session(pinDeviceB);
      addTearDown(wrong.close);
      await expectLater(
        KovaParamsClient(
          Uri.parse(gateway.origin),
          transport: wrong.transport,
        ).fetchVehicleInfo(),
        throwsA(
          isA<KovaParamsException>().having(
            (e) => e.kind,
            'kind',
            KovaFailureKind.identity,
          ),
        ),
      );
      expect(gateway.requestCount, 1);
    },
  );
}
