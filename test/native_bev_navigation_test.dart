import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/services/native_bev_frame.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'section_average_test.dart' show contract;
import 'gateway_bev_mapping_test.dart' show wire;

void main() {
  Map nav(Map<String, dynamic> data) =>
      nativeBevFrame(RoadScene.fromJson({...wire(), ...data}))['nav']! as Map;
  test(
    'existing section carries units, source, elapsed (not remaining time)',
    () {
      final n = nav({'sectionAverage': contract()});
      final s = n['gatewaySection'] as Map;
      expect(s['limitKph'], 80);
      expect(s['averageKph'], 83.4);
      expect(s['remainingM'], 3000);
      expect(s['elapsedS'], 120);
      expect(s['traveledM'], 2000);
      expect(s['targetKph'], 97);
      expect(s['averageSource'], 'car');
      expect(s['applied'], false);
      expect(n.containsKey('sec'), false);
      expect(s.containsKey('remainingS'), false);
    },
  );
  test('missing section values stay null; observed zero stays zero', () {
    final missing =
        nav({
              'sectionAverage': {'limitKph': 80},
            })['gatewaySection']
            as Map;
    expect(missing['averageKph'], isNull);
    expect(missing['remainingM'], isNull);
    final zero =
        nav({
              'sectionAverage': {
                'limitKph': 80,
                'averageKph': 0,
                'remainingM': 0,
              },
            })['gatewaySection']
            as Map;
    expect(zero['averageKph'], 0);
    expect(zero['remainingM'], 0);
    expect(nav({}).containsKey('gatewaySection'), false);
  });
  for (final state in ['red', 'yellow', 'green', 'unknown']) {
    test('signal $state keeps independent arrow and nullable countdown', () {
      final signal =
          nav({
                'trafficSignal': {
                  'state': state,
                  'leftArrow': true,
                  'distanceMeters': 0,
                },
              })['gatewaySignal']
              as Map;
      expect(signal['state'], state);
      expect(signal['leftArrow'], true);
      expect(signal['remainingS'], isNull);
      expect(signal['distanceM'], 0);
    });
  }
  test('existing speed/section camera alerts do not invent speed limit', () {
    final alerts =
        nav({
              'roadAlerts': [
                {'kind': 'speedCamera', 'distanceMeters': 0},
                {
                  'kind': 'sectionCamera',
                  'distanceMeters': 220.5,
                  'speedLimitKph': 80,
                },
                {'kind': 'tollgate', 'distanceMeters': 400},
              ],
            })['gatewayAlerts']
            as List;
    expect(alerts, hasLength(2));
    expect(alerts.first['limitKph'], isNull);
    expect(alerts.first['distanceM'], 0);
    expect(alerts.last['kind'], 'sectionCamera');
    expect(alerts.last['limitKph'], 80);
  });
  test(
    'pedestrian enters native person layer, cone never becomes a vehicle',
    () {
      final out = nativeBevFrame(
        RoadScene.fromJson({
          ...wire(),
          'objects': [
            {
              'id': 9,
              'kind': 'pedestrian',
              'distanceMeters': 12,
              'leftMeters': 2,
              'relativeSpeedMps': 0,
            },
            {
              'id': 10,
              'kind': 'trafficCone',
              'distanceMeters': 13,
              'leftMeters': 3,
              'relativeSpeedMps': 0,
            },
          ],
        }),
      );
      expect(out['gatewayObjects'], isEmpty);
      final people = out['seen'] as List;
      expect(people, hasLength(1));
      expect(people.single['k'], 'person');
      expect(people.single['x'], 12);
      expect(people.single['y'], -2);
    },
  );
}
