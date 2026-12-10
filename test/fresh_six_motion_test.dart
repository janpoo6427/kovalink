import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/fresh_road_main.dart';
import 'package:kovalink/src/services/fresh_six_demo.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';

void main() {
  test(
    'six-class synthetic motion keeps identities and expires explicitly',
    () {
      final a = freshSixDemo(), b = freshSixDemo(seconds: 1);
      expect(a.objects.length, 6);
      expect(b.objects.map((o) => o.id), a.objects.map((o) => o.id));
      expect(
        b.objects.every((o) => o.kind == TrackedObjectKind.unknown),
        isTrue,
      );
      expect(
        b.objects.first.distanceMeters,
        isNot(a.objects.first.distanceMeters),
      );
      expect(freshSixDemo(seconds: 25.5).telemetryFresh, isFalse);
      expect(freshSixDemo(seconds: 25.5).objects, isEmpty);
      expect(freshSixDemo(seconds: 26).objects.length, 6);
    },
  );
  testWidgets(
    'preview entry actually renders six explicit styles and theme toggle',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: FreshRoadPreview()));
      FreshRoadPainter painter() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<FreshRoadPainter>()
          .single;
      expect(painter().syntheticStyles.length, 6);
      expect(painter().night, isFalse);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('NIGHT'));
      await tester.pump();
      expect(painter().night, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
