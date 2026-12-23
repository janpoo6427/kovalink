import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'gateway_bev_mapping_test.dart' as fixture;

void main() {
  final out = Platform.environment['BEV_CAPTURE_OUT'];
  if (out == null) return;
  for (final size in [const Size(420, 900), const Size(900, 420)]) {
    testWidgets('BEV live and stale visual $size', (t) async {
      for (final family in ['Ahem', 'Roboto', 'NotoQA']) {
        await (FontLoader(family)..addFont(
              Future.value(
                ByteData.sublistView(
                  File(
                    '/usr/share/fonts/google-noto-cjk/NotoSansCJKkr-Regular.otf',
                  ).readAsBytesSync(),
                ),
              ),
            ))
            .load();
      }
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(
              ByteData.sublistView(
                File(
                  'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
                ).readAsBytesSync(),
              ),
            ),
          ))
          .load();
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = fixture.Feed()..frame(fixture.wire());
      final key = GlobalKey();
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'NotoQA'),
          home: Scaffold(
            body: RepaintBoundary(
              key: key,
              child: RoadViewScreen(
                enableLegacyRoadForTesting: true,
                controller: c,
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('gateway-bev')), findsOneWidget);
      Future<void> capture(String state) async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = (await t.runAsync(
          () => boundary.toImage(pixelRatio: 1),
        ))!;
        final bytes = (await t.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.png),
        ))!;
        Directory(out).createSync(recursive: true);
        File(
          '$out/bev-${size.width.toInt()}x${size.height.toInt()}-$state.png',
        ).writeAsBytesSync(bytes.buffer.asUint8List());
        image.dispose();
      }

      await capture('live');
      c.lost();
      await t.pump();
      expect(find.byKey(const ValueKey('gateway-bev')), findsNothing);
      await capture('lost');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    });
  }
}
