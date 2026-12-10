import 'dart:math' as math;
import 'package:flutter/rendering.dart';
import 'fresh_projected_asset.dart';

/// Explicit preview choices, never inferred from live RoadScene kinds.
enum FreshPresentationStyle { sedan, suv, truck, motorcycle, bus, pedestrian }

/// Same metric asset as synthetic road preview, viewed from catalogue camera.
class FreshPresentationAsset {
  const FreshPresentationAsset(this.style);
  final FreshPresentationStyle style;
  void paint(Canvas canvas, Rect rect, {Color body = const Color(0xffc2c8ce)}) {
    final asset = FreshProjectedAsset(style);
    final (l, w, h) = asset.dimensions;
    final scale =
        math.min(
          rect.width / (l * .80 + w * .84),
          rect.height / (l * .29 + h + 1.0),
        ) *
        .84;
    canvas.save();
    canvas.clipRect(rect);
    asset.paint(
      canvas,
      (x, y, z) => Offset(
        rect.center.dx + ((x - l / 2) * .80 - y * .84) * scale,
        rect.center.dy + ((x - l / 2) * -.29 + y * .25 - z + h * .45) * scale,
      ),
      body: body,
      depth: (x, y, z) => x * .5 + y * .8 - z * .3,
    );
    canvas.restore();
  }
}
