// Opt-in real Filament resource/lamp/camera correctness test, not a mock.
import "dart:io";
import "dart:ui";
import "package:flutter_test/flutter_test.dart";
import "package:thermion_dart/thermion_dart.dart";
import "package:kovalink/src/features/road_view/scene3d/road_world_painter.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_camera.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_director.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_theme.dart";
import "package:kovalink/src/gpu_scene/gpu_road_renderer.dart";
import "package:kovalink/src/models/road_scene.dart";
import "../tool/gpu/headless_gpu.dart";
import "road_world_geometry_cache_test.dart" as fixture;

class CountingViewer extends ThermionViewerFFI {
  CountingViewer({required super.app});
  int loads = 0, destroys = 0, viewports = 0, lightAdds = 0, lightRemoves = 0;
  final lights = <ThermionEntity>[];
  @override
  Future<ThermionAsset> loadGltfFromBuffer(
    Uint8List data, {
    bool addToScene = true,
    int initialInstances = 1,
    bool releaseSourceData = false,
    Set<SceneAssetGeometryCapability> requiredGeometryCapabilities = const {},
    bool loadResourcesAsync = false,
    String? resourceUri,
  }) {
    loads++;
    return super.loadGltfFromBuffer(
      data,
      addToScene: addToScene,
      initialInstances: initialInstances,
      releaseSourceData: releaseSourceData,
      requiredGeometryCapabilities: requiredGeometryCapabilities,
      loadResourcesAsync: loadResourcesAsync,
      resourceUri: resourceUri,
    );
  }

  @override
  Future<void> destroyAsset(ThermionAsset asset) {
    destroys++;
    return super.destroyAsset(asset);
  }

  @override
  Future setViewport(int width, int height) {
    viewports++;
    return super.setViewport(width, height);
  }

  @override
  Future<ThermionEntity> addDirectLight(DirectLight light) async {
    lightAdds++;
    final e = await super.addDirectLight(light);
    lights.add(e);
    return e;
  }

  @override
  Future<void> removeLight(ThermionEntity e) async {
    lightRemoves++;
    lights.remove(e);
    await super.removeLight(e);
  }
}

void main() {
  test(
    "exact reuse, scrolling, lamps, camera, transitions and disposal",
    () async {
      final gpu = await HeadlessGpu.create(320, 240);
      final viewer = CountingViewer(app: gpu.app);
      await viewer.initialized;
      final renderer = GpuRoadRenderer(viewer, persistentGeometry: false);
      Future<void> update(
        RoadScene scene, {
        double studio = 0,
        SceneLayers layers = const SceneLayers(),
        int width = 320,
        SceneViewpoint viewpoint = SceneViewpoint.chase,
      }) async {
        final frame = SceneDirector().update(
          scene,
          Size(width.toDouble(), 240),
          viewpoint: viewpoint,
        );
        await renderer.update(
          GpuFrameInput(
            scene: scene,
            director: DirectorFrame(
              camera: frame.camera,
              path: frame.path,
              showroom: studio,
            ),
            width: width,
            height: 240,
            theme: SceneTheme.night,
            layers: layers,
            viewpoint: viewpoint,
          ),
        );
      }

      await update(fixture.scene());
      final loads = viewer.loads, destroys = viewer.destroys;
      final adds = viewer.lightAdds, removes = viewer.lightRemoves;
      final ids = [...viewer.lights];
      final positions = [
        for (final e in ids) gpu.app.lightManager.getPosition(e),
      ];
      await update(fixture.scene(time: 40000000));
      expect(viewer.loads, loads);
      expect(viewer.destroys, destroys);
      expect(viewer.lightAdds, adds);
      expect(viewer.lightRemoves, removes);
      expect(viewer.viewports, 1);
      final camera = await viewer.getActiveCamera();
      final projection = await camera.getProjectionMatrix();
      await update(fixture.scene(odo: .1), width: 400);
      expect(
        viewer.loads,
        loads + 1,
      ); // World moves, ribbon stays exactly equal.
      expect(viewer.destroys, destroys + 1);
      expect(viewer.lights, ids); // Moving lamps updated, not recreated.
      expect([
        for (final e in ids) gpu.app.lightManager.getPosition(e),
      ], isNot(positions));
      expect(viewer.viewports, 2);
      expect(await camera.getProjectionMatrix(), isNot(projection));
      final intensity = [
        for (final e in ids) gpu.app.lightManager.getIntensity(e),
      ];
      await update(fixture.scene(odo: .1, brake: true));
      expect(viewer.loads, loads + 1);
      expect([
        for (final e in ids) gpu.app.lightManager.getIntensity(e),
      ], isNot(intensity));
      await update(
        fixture.scene(odo: .1),
        layers: const SceneLayers(path: false),
      );
      expect(viewer.destroys, destroys + 2);
      await update(fixture.scene(odo: .1));
      expect(viewer.loads, loads + 2); // Path restored.
      await update(fixture.scene(curve: 1));
      expect(viewer.loads, loads + 4); // Both world and ribbon change.
      await update(fixture.scene(curve: 1), studio: .5);
      await update(fixture.scene(), studio: 1);
      final studioLoads = viewer.loads;
      await update(fixture.scene(odo: 30, curve: 3), studio: 1);
      expect(viewer.loads, studioLoads);
      await update(fixture.scene(), studio: 0);
      expect(viewer.loads, studioLoads + 2);
      // Lead-clipped fill disappears, but the full model centerline remains.
      // Equal inputs must still reuse that model-path asset.
      await update(fixture.scene(lead: .5));
      final emptyLoads = viewer.loads, emptyDestroys = viewer.destroys;
      await update(fixture.scene(lead: .5, time: 80000000));
      expect(viewer.loads, emptyLoads);
      expect(viewer.destroys, emptyDestroys);
      await update(fixture.scene());
      expect(viewer.loads, emptyLoads + 1);
      await renderer.dispose();
      expect(viewer.lights, isEmpty);
      await viewer.dispose();
    },
    skip: Platform.environment["KOVA_ROAD_CACHE_GPU"] != "1",
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
