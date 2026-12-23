import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import "dart:ui" as ui;
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/road_view_screen.dart";
import "package:kovalink/src/features/road_view/render_quality.dart";
import "package:kovalink/src/features/road_view/scene3d/road_world_painter.dart";
import "package:kovalink/src/features/road_view/scene3d/vehicle_mesh_painter.dart";
import "package:kovalink/src/models/road_scene.dart";
import "package:kovalink/src/services/gateway_controller.dart";
import "package:kovalink/src/services/demo_drive_scenario.dart";
import "package:kovalink/src/vehicle_mesh/vehicle_mesh.dart";

void main() {
  test(
    "same high-resolution scene light path reduces submitted mesh triangles",
    () {
      final scene = DemoDriveScenario(
        route: DemoRoute.highway,
      ).sceneAt(const Duration(seconds: 28));
      int count(bool light) {
        var triangles = 0;
        final recorder = ui.PictureRecorder();
        RoadWorldPainter(
          scene: scene,
          lightweight: light,
          onVehicleDrawn: (_, pose, stats) => triangles += stats.trianglesIn,
        ).paint(Canvas(recorder), const Size(1080, 2400));
        recorder.endRecording().dispose();
        return triangles;
      }

      final before = count(false), after = count(true);
      debugPrint("MESH_TRIANGLES baseline=$before light=$after");
      expect(after, lessThan(before));
    },
  );

  testWidgets("driving bypasses GPU at all qualities including stopped D", (
    t,
  ) async {
    final controller = GatewayController()..mode = GatewayMode.demo;
    addTearDown(controller.dispose);
    var gpuCalls = 0;
    for (final quality in RenderQuality.values) {
      for (final speed in [0.0, 22.0]) {
        controller.scene = RoadScene.fromJson({
          "monotonicTimeNanos": 1000000000,

          "gear": "drive",
          "speedMps": speed,
        });
        await t.pumpWidget(
          MaterialApp(
            home: RoadViewScreen(
              enableLegacyRoadForTesting: true,
              controller: controller,
              renderQuality: quality,
              nativeVehicleOverlay: true,
              gpuSurfaceBuilder: (_, request) {
                gpuCalls++;
                return const SizedBox();
              },
            ),
          ),
        );
        await t.pump();
        expect(gpuCalls, 0);
        final painters = t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((w) => w.painter)
            .whereType<RoadWorldPainter>();
        expect(painters, isEmpty);
        expect(
          t
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((w) => w.painter)
              .whereType<FreshRoadPainter>(),
          hasLength(1),
        );
        expect(
          t.widget<DriveHud>(find.byType(DriveHud)).projectedEgo,
          isNotNull,
          reason: "obsolete native toggle must not disable Canvas guidance",
        );
        expect(t.takeException(), isNull);
      }
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    "showroom GPU stays pure while visible and unmounts before fresh road",
    (t) async {
      final controller = GatewayController();
      addTearDown(controller.dispose);
      var calls = 0;
      Widget screen() => MaterialApp(
        home: RoadViewScreen(
          enableLegacyRoadForTesting: true,
          controller: controller,
          gpuSurfaceBuilder: (_, request) {
            calls++;
            expect(request.director.showroom, 1);
            return const SizedBox(key: ValueKey("gpu"));
          },
        ),
      );
      await t.pumpWidget(screen());
      expect(find.byKey(const ValueKey("gpu")), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        controller.mode = GatewayMode.demo;
        controller.scene = RoadScene.fromJson({
          "monotonicTimeNanos": 1000000000,
          "gear": "drive",
          "speedMps": 20,
        });
        await t.pumpWidget(screen());
        final studioElement = find
            .byKey(const ValueKey("gpu"))
            .evaluate()
            .single;
        expect(find.byKey(const ValueKey('park-orbit-gesture')), findsNothing);
        await t.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const ValueKey("gpu")), findsOneWidget);
        expect(
          find.byKey(const ValueKey("gpu")).evaluate().single,
          same(studioElement),
        );
        expect(
          find.byKey(const ValueKey('fresh-road-development-surface')),
          findsNothing,
        );
        // By 700ms the studio is gone and the incoming fresh road is visible.
        await t.pump(const Duration(milliseconds: 600));
        expect(find.byKey(const ValueKey("gpu")), findsNothing);
        expect(studioElement.mounted, isFalse);
        expect(
          find.byKey(const ValueKey('fresh-road-development-surface')),
          findsOneWidget,
        );
        final before = calls;
        await t.pump(const Duration(milliseconds: 500));
        expect(calls, before);
        expect(
          t
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((w) => w.painter)
              .whereType<FreshRoadPainter>(),
          hasLength(1),
        );
        expect(
          t
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((w) => w.painter)
              .whereType<RoadWorldPainter>(),
          isEmpty,
        );
        controller.mode = GatewayMode.disconnected;
        await t.pumpWidget(screen());
        await t.pump(const Duration(seconds: 2));
        expect(find.byKey(const ValueKey("gpu")), findsOneWidget);
        expect(t.takeException(), isNull);
      }
      await t.pumpWidget(const SizedBox());
    },
  );

  test("bounded objects preserve lead and blind spot before distance", () {
    final scene = RoadScene.fromJson({
      "speedMps": 0,
      "monotonicTimeNanos": 1000000000,

      "objects": [
        for (var i = 0; i < 40; i++)
          {
            "id": i,
            "distanceMeters": i + 1,
            "leftMeters": 3.6,
            "relativeSpeedMps": 0,
          },
        {
          "id": 98,
          "distanceMeters": 100,
          "leftMeters": 0,
          "relativeSpeedMps": 0,
          "isLead": true,
        },
        {
          "id": 99,
          "distanceMeters": -12,
          "leftMeters": 3.6,
          "relativeSpeedMps": 0,
          "blindSpot": true,
        },
      ],
    });
    final selected = RoadWorldPainter.lightObjects(scene);
    expect(selected.length, RoadWorldPainter.lightObjectLimit);
    expect(selected.map((o) => o.id), containsAll([98, 99]));
    expect(selected.first.id, 98);
    expect(
      RoadWorldPainter.lightObjects(scene).map((o) => o.id),
      selected.map((o) => o.id),
    );
  });

  test(
    "light road caps per-car triangles and repaints when policy changes",
    () {
      final scene = DemoDriveScenario(
        route: DemoRoute.highway,
      ).sceneAt(const Duration(seconds: 28));
      final stats = <int>[];
      final painter = RoadWorldPainter(
        scene: scene,
        lightweight: true,
        onVehicleDrawn: (object, pose, s) {
          stats.add(s.trianglesIn);
          expect(
            s.trianglesIn,
            lessThanOrEqualTo(
              object == null
                  ? VehicleMeshSet.lod1Triangles
                  : VehicleMeshSet.lod2Triangles,
            ),
          );
        },
      );
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size(412, 915));
      recorder.endRecording().dispose();
      expect(stats, isNotEmpty);
      expect(painter.shouldRepaint(RoadWorldPainter(scene: scene)), isTrue);
      expect(
        RoadWorldPainter(
          scene: scene,
          options: SoftwareRenderOptions.off,
        ).shouldRepaint(RoadWorldPainter(scene: scene)),
        isTrue,
      );
    },
  );
}
