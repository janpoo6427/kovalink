import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/native_bev_frame.dart';
import 'gateway_bev_mapping_test.dart' show wire;

void main() {
  RoadScene scene(Map<String, dynamic> fields) =>
      RoadScene.fromJson({...wire(), ...fields});
  Map ego(RoadScene s) => nativeBevFrame(s)['ego']! as Map;
  const keys = ['latActive', 'longActive', 'aEgo', 'gasPressed'];
  const native = ['lat', 'lon', 'acc', 'gas'];

  test('missing, null and wrong types remain independently unknown', () {
    for (final value in [null, 'false', '0', [], <String, dynamic>{}]) {
      final s = scene({for (final key in keys) key: value});
      expect(s.signals.latActive, isNull);
      expect(s.signals.longActive, isNull);
      expect(s.signals.aEgo, isNull);
      expect(s.signals.gasPressed, isNull);
      for (final key in native) {
        expect(ego(s).containsKey(key), isFalse);
      }
    }
    final absent = scene({});
    for (final key in native) {
      expect(ego(absent).containsKey(key), isFalse);
    }
    for (final invalid in [0, 1, -1, 'true']) {
      final s = scene({
        'latActive': invalid,
        'longActive': invalid,
        'gasPressed': invalid,
      });
      expect(s.signals.latActive, isNull);
      expect(s.signals.longActive, isNull);
      expect(s.signals.gasPressed, isNull);
    }
    for (final invalid in [
      true,
      false,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      final s = scene({'aEgo': invalid});
      expect(s.signals.aEgo, isNull);
      expect(ego(s).containsKey('acc'), isFalse);
    }
  });

  test('observed zero and false survive adapter with strict boolean types', () {
    final s = scene({
      'latActive': false,
      'longActive': false,
      'aEgo': 0,
      'gasPressed': false,
    });
    expect(s.signals.aEgo, 0.0);
    expect(s.signals.latActive, false);
    expect(s.signals.longActive, false);
    expect(s.signals.gasPressed, false);
    final out = ego(s);
    expect(out['lat'], false);
    expect(out['lon'], false);
    expect(out['gas'], false);
    expect(out['acc'], 0.0);
    for (final key in ['yaw', 'pdl', 'pwr', 'aux', 'soc']) {
      expect(out.containsKey(key), false);
    }
  });

  test(
    'negative acceleration and lat on while engaged false are preserved',
    () {
      final s = scene({
        'engaged': false,
        'latActive': true,
        'longActive': false,
        'aEgo': -2.75,
        'gasPressed': true,
      });
      expect(ego(s)['eng'], 0);
      expect(ego(s)['lat'], true);
      expect(ego(s)['lon'], false);
      expect(ego(s)['acc'], -2.75);
      expect(ego(s)['gas'], true);
      final copy = s.withGeometry(
        plannedPath: [],
        laneLines: [],
        roadEdges: [],
      );
      expect(copy.signals, same(s.signals));
      expect(ego(copy), ego(s));
      expect(nativeBevFrame(copy)['t'], s.monotonicTimeNanos / 1e9);
    },
  );

  test(
    'each independently missing field clears without inferring from engaged',
    () {
      final values = <String, dynamic>{
        'latActive': true,
        'longActive': true,
        'aEgo': 1.25,
        'gasPressed': true,
      };
      for (var i = 0; i < keys.length; i++) {
        final fields = {...values}..remove(keys[i]);
        final s = scene({...fields, 'engaged': true});
        final out = ego(s);
        for (var j = 0; j < native.length; j++) {
          expect(out.containsKey(native[j]), j != i);
          if (j != i) expect(out[native[j]], values[keys[j]]);
        }
      }
      final first = scene(values);
      expect(ego(first)['lat'], true);
      final next = scene({});
      for (final key in native) {
        expect(ego(next).containsKey(key), false);
      }
      expect(next.signals.latActive, isNull);
      expect(next.signals.longActive, isNull);
      expect(next.signals.gasPressed, isNull);
      expect(next.signals.aEgo, isNull);
    },
  );

  test(
    'app preserves server observations without its own gear eligibility',
    () {
      for (final gear in ['park', 'reverse', 'neutral', 'drive', 'unknown']) {
        final s = scene({'gear': gear, 'aEgo': -0.5, 'gasPressed': true});
        expect(ego(s)['acc'], -0.5);
        expect(ego(s)['gas'], true);
      }
    },
  );
}
