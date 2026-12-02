import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/renderer_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'update CPU metrics are explicitly not FPS, survive unrelated reports and reset',
    () {
      final d = RendererDiagnostics.instance;
      d.reset();
      expect(d.value.sceneUpdateTiming, isNull);
      d.setSceneUpdateTiming('100회 · 평균 4.5ms · p95 7.0ms · 최대 9.0ms');
      expect(d.value.toText(), contains('장면 갱신 처리: 100회'));
      expect(d.value.toText(), contains('(화면 FPS 아님)'));
      d.setQuality('고품질');
      expect(d.value.sceneUpdateTiming, contains('4.5ms'));
      d.setSceneUpdateTiming(null);
      expect(d.value.sceneUpdateTiming, isNull);
      d.reset();
    },
  );
}
