// Opt-in real Filament test: native asset transforms, not renderer counters.
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';
import '../tool/gpu/headless_gpu.dart';

class _EgoTrackingViewer extends ThermionViewerFFI {
  _EgoTrackingViewer({required super.app});
  ThermionAsset? ego;
  int egoLoads = 0;

  @override
  Future<ThermionAsset> loadGltfFromBuffer(
    Uint8List data, {
    bool addToScene = true,
    int initialInstances = 1,
    bool releaseSourceData = false,
    Set<SceneAssetGeometryCapability> requiredGeometryCapabilities = const {},
    bool loadResourcesAsync = false,
    String? resourceUri,
  }) async {
    final asset = await super.loadGltfFromBuffer(
      data,
      addToScene: addToScene,
      initialInstances: initialInstances,
      releaseSourceData: releaseSourceData,
      requiredGeometryCapabilities: requiredGeometryCapabilities,
      loadResourcesAsync: loadResourcesAsync,
      resourceUri: resourceUri,
    );
    if (identical(data, GpuVehicleLibrary.of(GpuBody.suv).glb)) {
      ego = asset;
      egoLoads++;
    }
    return asset;
  }
}

void main() {
  test(
    'native driver/showroom ego visibility and sustained chase showroom',
    () async {
      const size = Size(320, 240);
      final gpu = await HeadlessGpu.create(320, 240);
      final viewer = _EgoTrackingViewer(app: gpu.app);
      await viewer.initialized;
      // Render the tracking viewer itself so captures exercise the same scene.
      await gpu.app.renderManager.detach(
        gpu.viewer.view,
        swapChain: gpu.swapChain,
      );
      await gpu.app.renderManager.attach(viewer.view, gpu.swapChain);
      final renderer = GpuRoadRenderer(viewer);
      Future<void> update(SceneViewpoint viewpoint, double blend) async {
        final road = SceneDirector().update(
          RoadScene.idle,
          size,
          viewpoint: viewpoint,
        );
        await renderer.update(
          GpuFrameInput(
            scene: RoadScene.idle,
            director: SceneDirector.showroomFrame(
              road,
              size,
              EgoVehicleProfile.builtIn,
              blend,
            ),
            width: 320,
            height: 240,
            viewpoint: viewpoint,
          ),
        );
        expect(viewer.ego, isNotNull);
        final transform = await viewer.ego!.getWorldTransform();
        final y = transform.getTranslation().y;
        if (viewpoint == SceneViewpoint.driver && blend == 0) {
          expect(y, closeTo(-500, 1e-6), reason: 'ordinary driver hides ego');
        } else {
          expect(
            y.abs(),
            lessThan(5),
            reason: '$viewpoint showroom=$blend restores native ego',
          );
        }
        await gpu.app.capture(
          gpu.swapChain,
          view: viewer.view,
          pixelDataType: PixelDataType.UBYTE,
        );
      }

      try {
        for (final blend in [
          0.0,
          .001,
          .25,
          .5,
          .75,
          1.0,
          1.0,
          .5,
          .001,
          0.0,
        ]) {
          await update(SceneViewpoint.driver, blend);
        }
        await update(SceneViewpoint.chase, 0);
        final ego = viewer.ego;
        final loads = viewer.egoLoads;
        // Same camera class and same showroom blend across sustained updates.
        for (var i = 0; i < 30; i++) {
          await update(SceneViewpoint.chase, 1);
          expect(viewer.ego, same(ego));
          expect(viewer.egoLoads, loads);
        }
        await update(SceneViewpoint.driver, 1);
        await update(SceneViewpoint.driver, 0);
      } finally {
        await renderer.dispose();
        await viewer.dispose();
        await gpu.dispose();
      }
    },
    skip: Platform.environment['KOVA_DRIVER_SHOWROOM_GPU'] != '1',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
