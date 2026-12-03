import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' as v;
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/hud/vehicle_lane_guidance.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/gpu_scene/glb_bounds.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/vehicle_model_manifest.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'lane_guidance_strip_test.dart' as fixture;

class FitSink implements GpuFrameSink, GpuEgoBoundsSource {
  int updates = 0;
  Duration delay = Duration.zero;
  VehicleDimensions? fit;
  @override
  Future<void> update(GpuFrameInput input) async {
    updates++;
    if (delay != Duration.zero) await Future<void>.delayed(delay);
  }

  @override
  VehicleDimensions? fittedEgoDimensions(VehicleDimensions d) => fit;
  @override
  Future<void> dispose() async {}
}

class FitHost extends GpuViewHost {
  FitHost(this.sink);
  final FitSink sink;
  GpuViewCallbacks? callbacks;
  @override
  String get label => 'bounds-test';
  @override
  GpuPresentationProbe get probe =>
      (_) async =>
          const GpuProbeResult(GpuProbeVerdict.visible, coverage: 1, lit: 1);
  @override
  Widget build(BuildContext context, GpuViewCallbacks cb) {
    if (callbacks == null) {
      callbacks = cb;
      scheduleMicrotask(() {
        cb.onViewerReady(sink);
        cb.onTextureReady();
      });
    }
    return const ColoredBox(color: Colors.green);
  }
}

VehicleModelLoadResult model(String id, VehicleDimensions dims) {
  final b = VehicleModelLoadResult.bundledDefault;
  return VehicleModelLoadResult(
    glbAssetPath: "/fixture/not-loaded-by-fake.glb",
    manifest: VehicleModelManifest(
      schemaVersion: 1,
      id: id,
      displayName: id,
      asset: b.manifest.asset,
      coordinateSystem: b.manifest.coordinateSystem,
      dimensions: dims,
      nodes: b.manifest.nodes,
      cameras: const {},
    ),
  );
}

void main() {
  test(
    'fitted imported corners match renderer _place matrix, not manifest width/height',
    () {
      final d = VehicleDimensions.reference;
      for (final box in [
        GlbBounds(v.Vector3(-2, -.3, -1), v.Vector3(1, 1.2, 4)),
        GlbBounds(v.Vector3(4, 3, 2), v.Vector3(6, 6, 8)),
      ]) {
        final fit = GpuRoadRenderer.dimensionsForFit(box, d);
        final k = d.length / math.max(1e-6, box.size.z);
        final matrix = v.Matrix4.translation(v.Vector3(0, 0, d.length))
          ..rotateY(math.pi)
          ..scaleByDouble(k, k, k, 1)
          ..translateByDouble(-box.center.x, -box.min.y, -box.min.z, 1);
        final profile = EgoVehicleProfile(
          displayName: 'import',
          dimensions: d,
          appearance: const VehicleAppearance(),
        );
        for (final size in [const Size(412, 811), const Size(915, 308)]) {
          final camera = SceneCamera.forViewpoint(
            SceneViewpoint.chase,
            size,
            profile,
          );
          final envelope = VehicleLaneGuidance.projectEgo(
            DirectorFrame(camera: camera),
            size,
            profile,
            fittedDimensions: fit,
          )!;
          var actual = Rect.zero;
          bool first = true;
          for (final x in [box.min.x, box.max.x]) {
            for (final y in [box.min.y, box.max.y]) {
              for (final z in [box.min.z, box.max.z]) {
                final f = matrix.transformed3(v.Vector3(x, y, z));
                final point = camera.project(V3(-f.z, -f.x, f.y))!.offset;
                final rect = Rect.fromLTWH(point.dx, point.dy, 0, 0);
                actual = first ? rect : actual.expandToInclude(rect);
                first = false;
              }
            }
          }
          expect(envelope.left, closeTo(actual.left, 1e-8));
          expect(envelope.right, closeTo(actual.right, 1e-8));
          expect(envelope.top, closeTo(actual.top, 1e-8));
          expect(envelope.bottom, closeTo(actual.bottom, 1e-8));
        }
      }
    },
  );
  testWidgets(
    'imported bounds flow through real surface; stable no update loop; model change invalidates',
    (t) async {
      t.view.physicalSize = const Size(412, 915);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final controller = GatewayController()
        ..mode = GatewayMode.demo
        ..scene = fixture.scene('picture');
      final models = ValueNotifier(
        model('import-a', VehicleDimensions.reference),
      );
      final sink = FitSink()
        ..fit = const VehicleDimensions(
          length: 4.5,
          width: 1.7,
          height: 1.1,
          wheelbase: 2.75,
        );
      final host = FitHost(sink);
      addTearDown(controller.dispose);
      addTearDown(models.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: RoadViewScreen(
            controller: controller,
            vehicleModel: models,
            gpuViewHost: host,
            gpuRetry: (_, _) => false,
            bottomControlsReserved: true,
          ),
        ),
      );
      await t.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
        findsOneWidget,
      );
      // Completed 60ms updates remain useful with fresh telemetry every 50ms.
      sink.delay = const Duration(milliseconds: 60);
      sink.fit = const VehicleDimensions(
        length: 4.5,
        width: 1.9,
        height: 1.35,
        wheelbase: 2.75,
      );
      controller.notifyListeners();
      await t.pump();
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 50));
        controller.notifyListeners();
        await t.pump();
      }
      final surface = t.widget<GpuRoadSurface>(find.byType(GpuRoadSurface));
      final guide = t.widget<VehicleLaneGuidance>(
        find.byType(VehicleLaneGuidance),
      );
      final expected = VehicleLaneGuidance.projectEgo(
        surface.request.director,
        const Size(412, 915),
        surface.request.vehicle,
        fittedDimensions: sink.fit,
      )!;
      expect(
        guide.ego,
        expected,
        reason: 'fit must arrive despite frame replacement',
      );
      sink.delay = Duration.zero;
      await t.pump(const Duration(milliseconds: 100));
      await t.pump();
      await t.pump();
      final count = sink.updates;
      await t.pump();
      await t.pump();
      expect(
        sink.updates,
        count,
        reason: 'read-only metadata must not create a rebuild loop',
      );
      sink.fit = null;
      models.value = model(
        'import-b',
        const VehicleDimensions(length: 5, width: 2, height: 1.8, wheelbase: 3),
      );
      await t.pump();
      await t.pump();
      expect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
        findsNothing,
        reason: 'never anchor a new model using old fitted metadata',
      );
      sink.fit = const VehicleDimensions(
        length: 5,
        width: 2,
        height: 1.3,
        wheelbase: 3,
      );
      controller.notifyListeners();
      await t.pump();
      await t.pump();
      expect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
