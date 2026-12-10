// Inspect the mounted road, including an offstage route, not a cached request.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/models/road_scene.dart';

({
  CustomPainter painter,
  RoadScene scene,
  DirectorFrame director,
  SceneCamera camera,
})
activeRoadSurface(WidgetTester t) {
  final paints = t
      .widgetList<CustomPaint>(find.byType(CustomPaint, skipOffstage: false))
      .where(
        (w) => w.painter is FreshRoadPainter || w.painter is RoadWorldPainter,
      )
      .toList();
  expect(
    paints,
    hasLength(1),
    reason: 'exactly one actual road renderer mounted',
  );
  final paint = paints.single;
  final painter = paint.painter!;
  if (painter is FreshRoadPainter) {
    expect(
      find.byKey(
        const ValueKey('fresh-road-development-surface'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    final warning = paint.foregroundPainter;
    expect(warning, isA<FreshWarningPainter>());
    final frame = (warning as FreshWarningPainter).frame;
    expect(
      frame.showroom,
      0,
      reason: 'fresh only after showroom tween settles',
    );
    expect(warning.scene, same(painter.scene));
    expect(warning.viewport, painter.viewport);
    final element = find.byWidget(paint, skipOffstage: false).evaluate().single;
    final size = (element.renderObject! as RenderBox).size;
    return (
      painter: painter,
      scene: painter.scene,
      director: frame,
      camera: FreshMarkerCamera(size, viewport: painter.viewport),
    );
  }
  final legacy = painter as RoadWorldPainter;
  return (
    painter: legacy,
    scene: legacy.scene,
    director: legacy.director!,
    camera: legacy.director!.camera,
  );
}
