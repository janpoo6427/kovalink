import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_ego_model.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' as v;
import 'package:kovalink/src/features/road_view/gpu_road_surface.dart';
import 'package:kovalink/src/features/road_view/hud/vehicle_lane_guidance.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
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
    'Canvas fit follows rendered profile immediately; telemetry is stable; model change replaces bounds',
    (t) async {
      const size = Size(412, 915);
      t.view.physicalSize = size;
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
            enableLegacyRoadForTesting: true,
            controller: controller,
            vehicleModel: models,
            gpuViewHost: host,
            gpuRetry: (_, _) => false,
            bottomControlsReserved: true,
          ),
        ),
      );

      Rect expectCanvasFit() {
        expect(find.byType(GpuRoadSurface), findsNothing);
        expect(host.callbacks, isNull);
        expect(sink.updates, 0);
        final painter = t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((w) => w.painter)
            .whereType<FreshRoadPainter>()
            .single;
        expect(painter.egoModel, same(models.value));
        expect(painter.scene, same(controller.scene));
        final warnings = t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((w) => w.foregroundPainter)
            .whereType<FreshWarningPainter>()
            .single;
        expect(warnings.egoModel, same(models.value));
        expect(warnings.warningScene.objects, same(controller.scene.objects));
        final hud = t.widget<DriveHud>(find.byType(DriveHud));
        final expected = FreshLiveAdapter.egoBounds(
          size,
          viewport: painter.viewport,
          egoModel: models.value,
        )!;
        expect(
          hud.projectedEgo,
          expected,
          reason:
              'Fresh selected mesh and camera own HUD, never unrendered GPU fit',
        );
        final selected = FreshEgoModel(painter.egoModel);
        final projection = FreshProjection(size, viewport: painter.viewport);
        final vertices = selected.mesh.positions;
        for (var i = 0; i < vertices.length; i += 3) {
          final point = projection.project(
            selected.worldPoint(vertices[i], vertices[i + 1], vertices[i + 2]),
          )!;
          expect(expected.inflate(.001).contains(point), isTrue);
        }
        return expected;
      }

      expectCanvasFit();
      // Frequent telemetry must keep correct fit without ever booting the GPU.
      sink.delay = const Duration(milliseconds: 60);
      sink.fit = const VehicleDimensions(
        length: 4.5,
        width: 1.9,
        height: 1.35,
        wheelbase: 2.75,
      );
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 50));
        controller.notifyListeners();
        await t.pump();
        expectCanvasFit();
      }
      await t.pump();
      await t.pump();
      expect(
        t.binding.hasScheduledFrame,
        isFalse,
        reason: 'read-only fit must not create a rebuild loop',
      );
      final previous = expectCanvasFit();
      sink.fit = null;
      models.value = model(
        'import-b',
        const VehicleDimensions(length: 5, width: 2, height: 1.8, wheelbase: 3),
      );
      await t.pump();
      final changed = expectCanvasFit();
      expect(
        changed,
        isNot(previous),
        reason: 'new model must not reuse old fitted bounds',
      );
      sink.fit = const VehicleDimensions(
        length: 5,
        width: 2,
        height: 1.3,
        wheelbase: 3,
      );
      controller.notifyListeners();
      await t.pump();
      expectCanvasFit();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'real GPU surface still publishes delayed fit and rejects replaced-model metadata',
    (t) async {
      final sink = FitSink()..fit = VehicleDimensions.reference;
      final host = FitHost(sink);
      final selected = ValueNotifier(
        model('import-a', VehicleDimensions.reference),
      );
      addTearDown(selected.dispose);
      final received = <VehicleDimensions?>[];
      await t.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<VehicleModelLoadResult>(
            valueListenable: selected,
            builder: (_, value, _) => GpuRoadSurface(
              host: host,
              request: GpuSurfaceRequest(
                scene: fixture.scene('picture'),
                director: DirectorFrame(
                  camera: SceneCamera.forViewpoint(
                    SceneViewpoint.chase,
                    const Size(412, 915),
                    value.profile,
                  ),
                ),
                theme: SceneTheme.clear,
                layers: const SceneLayers(),
                vehicle: value.profile,
                viewpoint: SceneViewpoint.chase,
                egoGlbPath: value.glbAssetPath,
              ),
              onEgoBounds: (_, fit) => received.add(fit),
              onFallback: (failure) =>
                  fail('unexpected GPU fallback: $failure'),
            ),
          ),
        ),
      );
      await t.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await t.pump();
      expect(received, isNotEmpty);
      expect(received.last, same(sink.fit));
      sink.delay = const Duration(milliseconds: 60);
      sink.fit = const VehicleDimensions(
        length: 4.5,
        width: 1.9,
        height: 1.35,
        wheelbase: 2.75,
      );
      final before = received.length;
      for (var i = 0; i < 8; i++) {
        selected.value = model('import-a', VehicleDimensions.reference);
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(received.length, greaterThan(before));
      expect(
        received.last,
        same(sink.fit),
        reason: 'fit survives faster telemetry replacement',
      );
      await t.pump(const Duration(milliseconds: 100));
      final count = sink.updates;
      await t.pump();
      await t.pump();
      expect(
        sink.updates,
        count,
        reason: 'metadata does not create an update loop',
      );
      // Start an old-model frame, then replace the model before it completes.
      selected.value = model('import-a', VehicleDimensions.reference);
      await t.pump();
      selected.value = model(
        'import-b',
        const VehicleDimensions(length: 5, width: 2, height: 1.8, wheelbase: 3),
      );
      await t.pump();
      final beforeReplacement = received.length;
      sink.fit = null;
      await t.pump(const Duration(milliseconds: 60));
      expect(
        received.length,
        beforeReplacement,
        reason:
            'completion for old dimensions must never publish for a new model',
      );
      await t.pump(const Duration(milliseconds: 60));
      expect(received.length, beforeReplacement + 1);
      expect(received.last, isNull);
      sink.delay = Duration.zero;
      sink.fit = const VehicleDimensions(
        length: 5,
        width: 2,
        height: 1.3,
        wheelbase: 3,
      );
      selected.value = model('import-b', selected.value.manifest.dimensions);
      await t.pump();
      expect(received.last, same(sink.fit));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
