import 'package:kovalink/src/services/fresh_six_demo.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_presentation_catalog.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road_frame.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/fresh_road_demo.dart';

void main() {
  testWidgets('fresh HUD uses telemetry and clears stale speed', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(960, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FreshRoadFrame(scene: freshRoadDemo(8, count: 6), night: false),
        ),
      ),
    );
    expect(find.text('79'), findsOneWidget);
    expect(find.text('ASSIST ACTIVE'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FreshRoadFrame(scene: RoadScene.unavailable, night: false),
        ),
      ),
    );
    expect(find.text('79'), findsNothing);
    expect(find.text('DATA UNAVAILABLE'), findsOneWidget);
  });
  testWidgets('final composed still capture', (tester) async {
    final out = Platform.environment['FRESH_FRAME_OUT'];
    if (out == null) return;
    await tester.runAsync(() async {
      final font = FontLoader('Roboto')
        ..addFont(
          File(
            '/usr/share/fonts/google-noto-vf/NotoSans[wght].ttf',
          ).readAsBytes().then((b) => ByteData.sublistView(b)),
        );
      await font.load();
    });
    await tester.binding.setSurfaceSize(const Size(960, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: key,
            child: FreshRoadFrame(
              scene: freshSixDemo(),
              night: false,
              syntheticStyles: {
                for (final e in FreshPresentationStyle.values.indexed)
                  e.$1: e.$2,
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(out).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  });
}
