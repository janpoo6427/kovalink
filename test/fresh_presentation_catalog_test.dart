import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_presentation_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'all six explicit synthetic catalog assets are nonempty and distinct',
    () async {
      final outputs = <List<int>>[];
      for (final style in FreshPresentationStyle.values) {
        final rec = ui.PictureRecorder();
        final canvas = Canvas(rec);
        FreshPresentationAsset(
          style,
        ).paint(canvas, const Rect.fromLTWH(0, 0, 300, 220));
        final pic = rec.endRecording();
        final image = await pic.toImage(300, 220);
        final bytes = (await image.toByteData())!.buffer.asUint8List().toList();
        expect(bytes.where((b) => b != 0).length, greaterThan(500));
        for (final previous in outputs) {
          expect(bytes, isNot(equals(previous)));
        }
        outputs.add(bytes);
        image.dispose();
        pic.dispose();
      }
      expect(outputs.length, 6);
    },
  );
  test('explicit synthetic six-style labeled catalog capture', () async {
    final output = Platform.environment['FRESH_CATALOG_OUT'];
    if (output == null) return;
    final font = FontLoader('CatalogFont')
      ..addFont(
        File(
          '/usr/share/fonts/google-noto-vf/NotoSans[wght].ttf',
        ).readAsBytes().then((b) => ByteData.sublistView(b)),
      );
    await font.load();
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(
      const Rect.fromLTWH(0, 0, 1080, 680),
      Paint()..color = const Color(0xfff4f5f6),
    );
    void text(
      String s,
      Offset at,
      double size, {
      Color color = const Color(0xff26333e),
    }) {
      final p = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontSize: size,
            color: color,
            fontFamily: 'CatalogFont',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(c, at);
    }

    text('SYNTHETIC PRESENTATION CATALOG', const Offset(26, 18), 23);
    text(
      'EXPLICIT STYLE SELECTION ONLY / NOT LIVE OBJECT CLASSIFICATION',
      const Offset(26, 52),
      13,
    );
    for (final entry in FreshPresentationStyle.values.indexed) {
      final x = entry.$1 % 3 * 360.0, y = (entry.$1 ~/ 3) * 290.0 + 88;
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x + 12, y, 336, 267),
          const Radius.circular(14),
        ),
        Paint()..color = const Color(0xfffcfcfd),
      );
      FreshPresentationAsset(
        entry.$2,
      ).paint(c, Rect.fromLTWH(x + 25, y + 20, 310, 210));
      text(entry.$2.name.toUpperCase(), Offset(x + 25, y + 236), 17);
    }
    final pic = rec.endRecording(), image = await pic.toImage(1080, 680);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File(output).writeAsBytesSync(png!.buffer.asUint8List());
    image.dispose();
    pic.dispose();
  });
}
