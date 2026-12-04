import "persistent_road_geometry.dart";
import 'dart:async';
import 'package:kovalink/src/models/vehicle_model_manifest.dart';
import 'dart:math' as math;

import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show RoadWorldPainter, SceneLayers;
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_object_filter.dart';
import 'package:kovalink/src/gpu_scene/glb_bounds.dart';
import 'package:kovalink/src/gpu_scene/road_world_glb.dart';
import 'package:kovalink/src/gpu_scene/scene_look.dart';
import 'package:kovalink/src/gpu_scene/vehicle_gpu_glb.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/object_orientation.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_figures.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';
import 'package:kovalink/src/vehicle_mesh/mesh_builder.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh.dart';
import 'package:thermion_dart/thermion_dart.dart';
// ignore: implementation_imports
import 'package:thermion_dart/src/filament/src/implementation/ffi_ktx1_bundle.dart';
// ignore: implementation_imports
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';

/// Built-in GPU body kinds.
enum GpuBody { suv, sedan, truck, pedestrian, cyclist, cone }

/// Lazily built GPU vehicle assets shared by every renderer.
class GpuVehicleLibrary {
  GpuVehicleLibrary._();

  static final Map<GpuBody, VehicleGpuAsset> _cache = {};

  static VehicleGpuAsset of(GpuBody body) => _cache.putIfAbsent(body, () {
    final builder = switch (body) {
      GpuBody.suv => BuiltinVehicles.builderFor(BuiltinBody.suv),
      GpuBody.sedan => BuiltinVehicles.builderFor(BuiltinBody.sedan),
      GpuBody.truck => BuiltinVehicles.builderFor(BuiltinBody.truck),
      GpuBody.pedestrian => BuiltinFigures.pedestrianBuilder(),
      GpuBody.cyclist => BuiltinFigures.cyclistBuilder(),
      GpuBody.cone => BuiltinFigures.coneBuilder(),
    };
    if (body == GpuBody.suv) _roofDetails(builder, rails: false);
    if (body == GpuBody.sedan) _roofDetails(builder, rails: false);
    return VehicleGpuGlb.build(
      builder,
      rearAxleX: 0,
      cabin: body == GpuBody.suv || body == GpuBody.sedan,
    );
  });

  /// Close-up details the GPU view can afford: roof rails following the
  /// roof line (SUV) and a shark-fin antenna (both), in trim black.
  static void _roofDetails(MeshBuilder b, {required bool rails}) {
    final mesh = b.build();
    final p = mesh.positions;
    var minX = double.infinity, maxX = -double.infinity, maxY = 0.0;
    for (var i = 0; i < p.length; i += 3) {
      minX = math.min(minX, p[i]);
      maxX = math.max(maxX, p[i]);
      maxY = math.max(maxY, p[i + 1].abs());
    }
    final length = maxX - minX;
    const bins = 40;
    // Roof height profile near the side of the roof (|y| ~ 0.62 width/2).
    final roof = List<double>.filled(bins + 1, -1);
    for (var i = 0; i < p.length; i += 3) {
      if (p[i + 1].abs() > maxY * 0.7) continue;
      final k = ((p[i] - minX) / length * bins).round().clamp(0, bins);
      roof[k] = math.max(roof[k], p[i + 2]);
    }
    final top = roof.reduce(math.max);
    const trim = BuiltinVehicles.pillar;
    b.part('Body');
    if (rails) {
      // Rails where the roof is within 6 cm of its top.
      final idx = [
        for (var k = 0; k <= bins; k++)
          if (roof[k] > top - 0.06) k,
      ];
      if (idx.length >= 3) {
        for (final side in const [1.0, -1.0]) {
          final y0 = side * maxY * 0.52, y1 = side * maxY * 0.60;
          for (var j = 0; j < idx.length - 1; j++) {
            final xa = minX + idx[j] / bins * length,
                xb = minX + idx[j + 1] / bins * length;
            final za = roof[idx[j]] + 0.045, zb = roof[idx[j + 1]] + 0.045;
            b.smoothQuad(
              [P3(xa, y0, za), P3(xb, y0, zb), P3(xb, y1, zb), P3(xa, y1, za)],
              const [P3(0, 0, 1), P3(0, 0, 1), P3(0, 0, 1), P3(0, 0, 1)],
              trim,
              const P3(0, 0, 1),
            );
            b.poly(
              [
                P3(xa, y1, za),
                P3(xb, y1, zb),
                P3(xb, y1, zb - 0.05),
                P3(xa, y1, za - 0.05),
              ],
              trim,
              P3(0, side, 0),
            );
            b.poly(
              [
                P3(xa, y0, za),
                P3(xb, y0, zb),
                P3(xb, y0, zb - 0.05),
                P3(xa, y0, za - 0.05),
              ],
              trim,
              P3(0, -side, 0),
            );
          }
        }
      }
    }
    // Shark-fin antenna near the rear of the roof.
    var kr = 0;
    for (var k = 0; k <= bins; k++) {
      if (roof[k] > top - 0.03) {
        kr = k;
        break;
      }
    }
    final x0 = minX + kr / bins * length + 0.05, z0 = roof[kr] - 0.005;
    const half = 0.035;
    final tip = P3(x0 + 0.04, 0, z0 + 0.075);
    for (final side in const [1.0, -1.0]) {
      b.poly(
        [P3(x0, side * half, z0), P3(x0 + 0.18, side * half * 0.4, z0), tip],
        trim,
        P3(0, side, 0),
      );
    }
    b.poly(
      [P3(x0, half, z0), P3(x0, -half, z0), tip],
      trim,
      const P3(-1, 0, 0.4),
    );
  }

  /// Body for a tracked object (same SUV/sedan mix as the software path).
  static GpuBody bodyFor(TrackedObject object) {
    switch (object.kind) {
      case TrackedObjectKind.truck:
        return GpuBody.truck;
      case TrackedObjectKind.pedestrian:
        return GpuBody.pedestrian;
      case TrackedObjectKind.cyclist:
        return GpuBody.cyclist;
      case TrackedObjectKind.trafficCone:
        return GpuBody.cone;
      default:
        final set = RoadWorldPainter.builtinBodyFor(object);
        return identical(set, BuiltinVehicles.suvSet)
            ? GpuBody.suv
            : GpuBody.sedan;
    }
  }
}

/// Inputs for one GPU frame.
class GpuFrameInput {
  const GpuFrameInput({
    required this.scene,
    required this.director,
    required this.width,
    required this.height,
    this.theme = SceneTheme.clear,
    this.layers = const SceneLayers(),
    this.vehicle = EgoVehicleProfile.builtIn,
    this.egoPackGlb,
    this.egoPackKey,
    this.viewpoint = SceneViewpoint.chase,
    this.egoBodyNode,
    this.egoExcludeNodes = const {},
  });

  /// Nodes the pack manifest excludes from display (`excludeNodes`).
  final Set<String> egoExcludeNodes;

  /// Body node of an imported pack (manifest `nodes.body`), used to fit it
  /// and to hide staging props (cloths, stands) shipped in sample models.
  final String? egoBodyNode;

  final SceneViewpoint viewpoint;

  final RoadScene scene;
  final DirectorFrame director;
  final int width;
  final int height;
  final SceneTheme theme;
  final SceneLayers layers;
  final EgoVehicleProfile vehicle;

  /// GLB of an imported model pack for the ego (null = built-in SUV).
  final Uint8List? egoPackGlb;
  final String? egoPackKey;
}

class GpuFrameStats {
  const GpuFrameStats({
    required this.worldTriangles,
    required this.vehicles,
    required this.lights,
    required this.buildMs,
  });

  final int worldTriangles;
  final int vehicles;
  final int lights;
  final int buildMs;
}

class _Slot {
  _Slot(this.asset, this.layout, {this.mirror});

  final ThermionAsset asset;
  final VehicleGpuAsset? layout;
  final ThermionAsset? mirror;
  final _materials = <MeshRole, List<MaterialInstance>>{};
  final _mirrorMaterials = <MeshRole, List<MaterialInstance>>{};
  final _wheels = <String, ThermionEntity>{};
  final _mirrorWheels = <String, ThermionEntity>{};
  bool visible = true;
  double spin = 0;
  int? paint;
  final _lampState = <MeshRole, double>{};

  Future<void> bind(FilamentApp app) async {
    final layout = this.layout;
    if (layout == null) return;
    for (final (target, mats, wheels) in [
      (asset, _materials, _wheels),
      if (mirror != null) (mirror!, _mirrorMaterials, _mirrorWheels),
    ]) {
      for (final entry in layout.roles.entries) {
        final entity = await target.getChildEntity(entry.key);
        if (entity == null) continue;
        if (entry.key.startsWith('Wheel')) wheels[entry.key] = entity;
        for (var i = 0; i < entry.value.length; i++) {
          final role = entry.value[i];
          if (role != MeshRole.paint && !_isLamp(role)) continue;
          // thermion 0.7's ThermionAsset.getMaterialInstanceAt ignores the
          // primitive index, so ask the renderable manager directly.
          final mi = await app.renderableManager.getMaterialInstanceAt(
            entity,
            i,
          );
          if (mi == null) continue;
          (mats[role] ??= []).add(mi);
        }
      }
    }
  }

  static bool _isLamp(MeshRole r) => switch (r) {
    MeshRole.tail ||
    MeshRole.brake ||
    MeshRole.turnLeft ||
    MeshRole.turnRight ||
    MeshRole.reverse ||
    MeshRole.headlight => true,
    _ => false,
  };

  Future<void> setPaint(int argb) async {
    if (paint == argb) return;
    paint = argb;
    final c = _linear(argb);
    for (final mi in [...?_materials[MeshRole.paint]]) {
      await mi.setParameterFloat4('baseColorFactor', c[0], c[1], c[2], 1);
    }
    // Puddle reflections are darker than the car itself.
    for (final mi in [...?_mirrorMaterials[MeshRole.paint]]) {
      await mi.setParameterFloat4(
        'baseColorFactor',
        c[0] * 0.35,
        c[1] * 0.35,
        c[2] * 0.35,
        1,
      );
    }
  }

  Future<void> setLamp(MeshRole role, double strength) async {
    if (_lampState[role] == strength) return;
    _lampState[role] = strength;
    final color = GpuMaterials.lampColor(role);
    for (final mi in [...?_materials[role], ...?_mirrorMaterials[role]]) {
      await mi.setParameterFloat3(
        'emissiveFactor',
        color[0] * strength,
        color[1] * strength,
        color[2] * strength,
      );
    }
  }

  static List<double> _linear(int argb) {
    double ch(int s) {
      final c = ((argb >> s) & 0xFF) / 255.0;
      return c <= 0.04045
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    }

    return [ch(16), ch(8), ch(0)];
  }
}

/// Real-time PBR road view on Filament (via thermion): clearcoat paint and
/// glass with image-based reflections, soft PCSS sun shadows with contact
/// shadows, SSAO, bloom on lamps, fog, ACES tone mapping and MSAA+TAA;
/// day / sunset / night (headlights and street lamps light the road) and
/// rain (wet glossy asphalt with mirrored vehicle reflections).
///
/// The same class drives the phone view (thermion_flutter texture) and the
/// worker's headless captures (EGL surfaceless), so captures show exactly
/// the scene code, meshes and materials the app uses.
class GpuRoadRenderer {
  GpuRoadRenderer(
    this.viewer, {
    this.assetPrefix = "asset://",
    bool persistentGeometry = true,
  }) : _persistentSupported = persistentGeometry;

  final ThermionViewer viewer;

  /// Prefix for bundled asset paths passed to the engine's resource loader.
  final String assetPrefix;

  FilamentApp get app => viewer.app;
  View get view => viewer.view;

  SceneTheme? _theme;
  RoadType? _roadType;
  SceneLook? _look;
  ThermionEntity? _sun;
  final _lightEntities = <ThermionEntity>[];
  final _lightStates = <DirectLight>[];
  (int, int)? _viewport;
  ThermionAsset? _world;
  ThermionAsset? _ribbon;
  final _pools = <String, List<_Slot>>{};
  _Slot? _ego;
  String? _egoKey;
  GlbBounds? _egoFit;

  /// Display-only bounds. Reads the very same cached fit used by _place;
  /// never reloads assets, changes transforms, or feeds telemetry.
  VehicleDimensions? fittedEgoDimensions(VehicleDimensions dimensions) {
    if (_ego?.layout != null) return dimensions;
    final box = _egoFit;
    if (box == null) return null;
    return dimensionsForFit(box, dimensions);
  }

  static VehicleDimensions dimensionsForFit(
    GlbBounds box,
    VehicleDimensions dimensions,
  ) {
    final k = dimensions.length / math.max(1e-6, box.size.z);
    return VehicleDimensions(
      length: box.size.z * k,
      width: box.size.x * k,
      height: box.size.y * k,
      wheelbase: dimensions.wheelbase,
    );
  }

  bool _postSet = false;

  static const _maxLampLights = 6;

  Future<void> _setupPost() async {
    if (_postSet) return;
    _postSet = true;
    await viewer.setPostProcessing(true);
    await view.setRenderQuality(QualityLevel.HIGH);
    await viewer.setAntiAliasing(true, false, true);
    await viewer.setShadowsEnabled(true);
    await view.setShadowType(ShadowType.PCSS);
    await view.setSoftShadowOptions(
      const SoftShadowOptions(penumbraScale: 2.2, penumbraRatioScale: 1.4),
    );
    await view.setAmbientOcclusionOptions(
      const AmbientOcclusionOptions(
        enabled: true,
        radius: 0.55,
        power: 1.3,
        intensity: 1.1,
        resolution: 0.5,
        quality: QualityLevel.HIGH,
        lowPassFilter: QualityLevel.HIGH,
        upsampling: QualityLevel.HIGH,
      ),
    );
    await view.setDithering(true);
    final grading = await view.createColorGradingBuilder();
    final mapper = await ToneMapper.pbrNeutral(app);
    grading
      ..quality(QualityLevel.HIGH)
      ..toneMapper(mapper)
      ..contrast(1.05)
      ..vibrance(1.0);
    await view.setColorGrading(await grading.build());
  }

  Future<void> _applyLook(SceneTheme theme, RoadType roadType) async {
    if (_theme == theme && _roadType == roadType) return;
    final look = SceneLook.resolve(theme, roadType);
    final themeChanged = _theme != theme;
    final wetChanged = (_look?.wetness ?? 0) > 0.5 != look.wetness > 0.5;
    _theme = theme;
    _roadType = roadType;
    _look = look;
    if (wetChanged) await _dropVehicles();
    if (themeChanged) {
      await viewer.loadIbl(
        '${assetPrefix}assets/environments/${look.environmentName}_ibl.ktx',
        intensity: look.iblIntensity,
      );
      await _loadSkybox(
        '${assetPrefix}assets/environments/${look.environmentName}_skybox.ktx',
        look,
      );
    }
    if (_sun != null) {
      await viewer.removeLight(_sun!);
      _sun = null;
    }
    final (sx, sy, sz) = look.sunDirection;
    final toLight = toFilament(sx, sy, sz);
    _sun = await viewer.addDirectLight(
      DirectLight(
        type: LightType.SUN,
        color: LinearColor(
          look.sunColor[0],
          look.sunColor[1],
          look.sunColor[2],
        ),
        intensity: look.sunLux,
        castShadows: look.sunLux > 1000,
        direction: Vector3(-toLight[0], -toLight[1], -toLight[2]),
        position: Vector3.zero(),
        sunAngularRadius: 1.2,
        sunHaloSize: 8,
        sunHaloFallof: 60,
      ),
    );
    await app.lightManager.setShadowOptions(
      _sun!,
      ShadowOptions(
        mapSize: 2048,
        shadowCascades: 3,
        shadowFar: 140,
        constantBias: 0.002,
        normalBias: 1.0,
        lispsm: true,
        screenSpaceContactShadows: true,
        stepCount: 16,
        maxShadowDistance: 0.35,
        shadowBulbRadius: 0.06,
      ),
    );
    await view.setBloom(true, look.bloom);
    await view.setFogOptions(
      FogOptions(
        enabled: true,
        distance: look.fogStart,
        density: look.fogDensity,
        height: 0,
        heightFalloff: 0.035,
        maximumOpacity: 0.92,
        // Keep the baked sky (at infinity) out of the fog.
        cutOffDistance: 900,
        linearColor: Vector3(
          look.fogColor[0],
          look.fogColor[1],
          look.fogColor[2],
        ),
        inScatteringStart: theme == SceneTheme.sunset ? 10 : 0,
        inScatteringSize: theme == SceneTheme.sunset ? 24 : -1,
      ),
    );
    final cam = await viewer.getActiveCamera();
    // EV100 = log2(N² / t) at ISO 100.
    const aperture = 16.0;
    final shutter = aperture * aperture / math.pow(2, look.ev100);
    await cam.setExposure(aperture, shutter.toDouble(), 100);
  }

  Skybox? _skybox;
  Texture? _skyTexture;

  /// Skybox at the same intensity as the IBL (thermion's loadSkybox uses a
  /// fixed default, which over-brightens night skies).
  Future<void> _loadSkybox(String path, SceneLook look) async {
    final data = await app.loadResource(path);
    final bundle =
        await FFIKtx1Bundle.create(app as FFIFilamentApp, data)
            as FFIKtx1Bundle;
    late Future<Texture> created;
    final released = withVoidCallback((id, callback) {
      created = bundle.createTexture(
        onTextureUploadComplete: callback,
        textureUploadCompleteRequestId: id,
      );
    });
    final texture = await created;
    final sky = await app.buildSkybox(
      texture: texture,
      intensity: look.iblIntensity,
      showSun: look.sunDiskRadiance > 0,
    );
    await (viewer as ThermionViewerFFI).scene.setSkybox(sky);
    final oldSky = _skybox, oldTexture = _skyTexture;
    _skybox = sky;
    _skyTexture = texture;
    await oldSky?.destroy();
    await oldTexture?.destroy();
    unawaited(released.then((_) => bundle.destroy()));
  }

  Future<void> _dropVehicles() async {
    for (final slot in [..._pools.values.expand((p) => p), ?_ego]) {
      await viewer.destroyAsset(slot.asset);
      if (slot.mirror != null) {
        await viewer.destroyAsset(slot.mirror!);
      }
    }
    _pools.clear();
    _ego = null;
  }

  Future<ThermionAsset> _load(Uint8List glb, {bool shadows = true}) async {
    final asset = await viewer.loadGltfFromBuffer(glb, addToScene: true);
    await asset.setCastShadows(shadows);
    await asset.setReceiveShadows(true);
    return asset;
  }

  Future<_Slot> _newSlot(
    String key,
    Uint8List glb,
    VehicleGpuAsset? layout,
  ) async {
    final asset = await _load(glb);
    ThermionAsset? mirror;
    if ((_look?.wetness ?? 0) > 0.5) {
      mirror = await _load(glb, shadows: false);
    }
    final slot = _Slot(asset, layout, mirror: mirror);
    await slot.bind(app);
    return slot;
  }

  Future<void> _hide(_Slot slot) async {
    if (!slot.visible) return;
    slot.visible = false;
    final far = Matrix4.translation(Vector3(0, -500, 0));
    await slot.asset.setTransform(far);
    await slot.mirror?.setTransform(far);
  }

  /// Places [slot] with its rear bumper at scene ([rearX], [leftY]), yaw
  /// (radians, left positive) and scale to the requested size.
  Future<void> _place(
    _Slot slot, {
    required double rearX,
    required double leftY,
    required double yaw,
    required double sx,
    required double sy,
    required double sz,
    required double layoutRearX,
    double layoutX = 0,
    double layoutY = 0,
    double steer = 0,
    double spinDelta = 0,
  }) async {
    slot.visible = true;
    // Pack frame: +Z forward, +X left, +Y up, origin at the rear bumper
    // (layoutRearX shifts packs whose origin is the rear axle; layoutX/Y
    // center imported packs laterally and put their wheels on the ground).
    final p = toFilament(rearX, leftY, 0);
    final m = Matrix4.translation(Vector3(p[0], p[1], p[2]))
      ..rotateY(math.pi + yaw)
      ..scaleByDouble(sy, sz, sx, 1)
      ..translateByDouble(-layoutX, -layoutY, -layoutRearX, 1);
    await slot.asset.setTransform(m);
    if (slot.mirror case final mirror?) {
      final mm = Matrix4.diagonal3Values(1, -1, 1)..multiply(m);
      await mirror.setTransform(mm);
    }
    final layout = slot.layout;
    if (layout == null) return;
    slot.spin += spinDelta;
    for (final entry in layout.wheelPivots.entries) {
      final front = entry.key.startsWith('Wheel_F');
      final w =
          Matrix4.translation(
              Vector3(entry.value[0], entry.value[1], entry.value[2]),
            )
            ..rotateY(front ? steer : 0)
            ..rotateX(slot.spin);
      final e = slot._wheels[entry.key];
      if (e != null) {
        await slot.asset.setTransform(w, entity: e);
      }
      final me = slot._mirrorWheels[entry.key];
      if (me != null) {
        await slot.mirror!.setTransform(w, entity: me);
      }
    }
  }

  double? _lastTime;
  double _lastStudio = 0;
  PersistentRoadGeometry? _persistentWorld;
  PersistentRoadGeometry? _persistentRibbon;
  bool _persistentSupported;
  RoadWorldGeometryKey? _worldKey;
  RoadWorldMesh? _worldMesh;
  RoadWorldGeometryKey? _ribbonKey;
  int _ribbonTriangles = 0;

  Future<GpuFrameStats> update(GpuFrameInput input) async {
    final sw = Stopwatch()..start();
    final scene = input.scene;
    final studio = input.director.showroom.clamp(0.0, 1.0);
    await _setupPost();
    final viewport = (input.width, input.height);
    if (_viewport != viewport) {
      await viewer.setViewport(input.width, input.height);
      _viewport = viewport;
    }
    final lookChanged = _theme != input.theme || _roadType != scene.roadType;
    await _applyLook(input.theme, scene.roadType);
    final look = _look!;
    if (studio != _lastStudio || (studio > 0 && lookChanged)) {
      await view.setFogOptions(
        FogOptions(
          enabled: studio < 1,
          distance: look.fogStart,
          density: look.fogDensity * (1 - studio),
          height: 0,
          heightFalloff: 0.035,
          maximumOpacity: 0.92,
          cutOffDistance: 900,
          linearColor: Vector3(
            look.fogColor[0],
            look.fogColor[1],
            look.fogColor[2],
          ),
          inScatteringStart: input.theme == SceneTheme.sunset ? 10 : 0,
          inScatteringSize: input.theme == SceneTheme.sunset ? 24 : -1,
        ),
      );
      _lastStudio = studio;
    }
    final t = scene.monotonicTimeNanos / 1e9;
    final dt = _lastTime == null ? 0.0 : (t - _lastTime!).clamp(0.0, 0.5);
    _lastTime = t;

    // Only exactly equal geometry can reuse a live asset. Motion/odometer,
    // lane fades, path sweeps and showroom blends invalidate immediately.
    final worldLayers = input.layers.copyWithPath(false);
    final worldKey = RoadWorldGeometryKey.capture(
      scene,
      look,
      layers: worldLayers,
      showroom: studio,
      egoLength: input.vehicle.dimensions.length,
      egoWidth: input.vehicle.dimensions.width,
    );
    if (_worldKey != worldKey || (_world == null && _persistentWorld == null)) {
      final world = RoadWorldGlb.build(
        scene,
        look,
        layers: worldLayers,
        showroom: studio,
        egoLength: input.vehicle.dimensions.length,
        egoWidth: input.vehicle.dimensions.width,
      );
      // Crossfade changes every PBR material; retain the exact GLB path
      // instead of recreating many material owners and geometry assets.
      final usePersistent = _persistentSupported && studio == 0;
      if (!usePersistent) await _persistentWorld?.setVisible(false);
      if (usePersistent) {
        _persistentWorld ??= PersistentRoadGeometry(viewer);
        try {
          await _persistentWorld!.update(world, shadows: studio == 0);
          await _persistentWorld!.setVisible(true);
        } on UnsupportedError {
          await _persistentWorld!.dispose();
          _persistentWorld = null;
          _persistentSupported = false;
          await _persistentRibbon?.dispose();
          _persistentRibbon = null;
          _ribbonKey = null;
        }
      }
      final old = _world;
      _world = usePersistent && _persistentSupported
          ? null
          : await _load(world.glb, shadows: studio == 0);
      _worldMesh = world;
      _worldKey = worldKey;
      if (old != null) await viewer.destroyAsset(old);
    }
    final world = _worldMesh!;

    if (input.layers.path && studio < 1) {
      final ribbonKey = RoadWorldGeometryKey.capture(
        scene,
        look,
        path: input.director.path,
        ribbonOnly: true,
        showroom: studio,
      );
      if (_ribbonKey != ribbonKey) {
        final ribbon = RoadWorldGlb.build(
          scene,
          look,
          layers: const SceneLayers(
            lanes: false,
            objects: false,
            scenery: false,
          ),
          path: input.director.path,
          ribbonOnly: true,
          showroom: studio,
        );
        // Showroom blending changes material alpha every frame; match the
        // world fallback instead of rebuilding all ribbon material owners.
        final usePersistentRibbon = _persistentSupported && studio == 0;
        if (!usePersistentRibbon) await _persistentRibbon?.setVisible(false);
        if (usePersistentRibbon) {
          _persistentRibbon ??= PersistentRoadGeometry(viewer);
          try {
            await _persistentRibbon!.update(ribbon, shadows: false);
            await _persistentRibbon!.setVisible(true);
          } on UnsupportedError {
            await _persistentRibbon!.dispose();
            _persistentRibbon = null;
            _persistentSupported = false;
            // Existing world stays valid this frame; rebuild via GLB next.
            _worldKey = null;
          }
        }
        final next =
            (!usePersistentRibbon || !_persistentSupported) &&
                ribbon.triangles > 0
            ? await _load(ribbon.glb, shadows: false)
            : null;
        final old = _ribbon;
        _ribbon = next;
        _ribbonKey = ribbonKey;
        _ribbonTriangles = ribbon.triangles;
        if (old != null) await viewer.destroyAsset(old);
      }
    } else {
      await _persistentRibbon?.dispose();
      _persistentRibbon = null;
      final old = _ribbon;
      _ribbon = null;
      _ribbonKey = null;
      _ribbonTriangles = 0;
      if (old != null) await viewer.destroyAsset(old);
    }

    // Ego.
    final egoKey = input.egoPackKey ?? 'builtin-suv';
    if (_egoKey != egoKey || _ego == null) {
      if (_ego != null) {
        await viewer.destroyAsset(_ego!.asset);
        if (_ego!.mirror != null) {
          await viewer.destroyAsset(_ego!.mirror!);
        }
      }
      final layout = input.egoPackGlb == null
          ? GpuVehicleLibrary.of(GpuBody.suv)
          : null;
      _ego = await _newSlot('ego', input.egoPackGlb ?? layout!.glb, layout);
      _egoKey = egoKey;
      if (input.egoPackGlb case final glb?) {
        final fit = GlbBounds.vehicle(
          glb,
          body: input.egoBodyNode,
          exclude: input.egoExcludeNodes,
        );
        _egoFit = fit?.bounds;
        for (final prop in fit?.props ?? const <String>{}) {
          for (final target in [_ego!.asset, ?_ego!.mirror]) {
            final e = await target.getChildEntity(prop);
            if (e != null) {
              await target.setTransform(
                Matrix4.translation(Vector3(0, -1000, 0)),
                entity: e,
              );
            }
          }
        }
      } else {
        _egoFit = null;
      }
    }
    final ego = _ego!;
    final dims = input.vehicle.dimensions;
    final egoLayout = ego.layout;
    var egoScale = (1.0, 1.0, 1.0);
    var egoRear = 0.0, egoX = 0.0, egoY = 0.0;
    if (egoLayout != null) {
      egoScale = (
        dims.length / egoLayout.length,
        dims.width / egoLayout.width,
        dims.height / egoLayout.height,
      );
      egoRear = egoLayout.rearX;
    } else {
      // Imported pack: fit its rendered bounds (node transforms applied)
      // to the manifest length, centered, wheels on the ground.
      final box = _egoFit;
      if (box != null) {
        final k = dims.length / math.max(1e-6, box.size.z);
        egoScale = (k, k, k);
        egoRear = box.min.z;
        egoX = box.center.x;
        egoY = box.min.y;
      }
    }
    final steer = (scene.steeringAngleDegrees / 15.5 * math.pi / 180).clamp(
      -0.6,
      0.6,
    );
    final wheelRadius = 0.36;
    // Showroom uses an external camera even with the driver preference.
    if (input.viewpoint == SceneViewpoint.driver && studio == 0) {
      await _hide(ego);
    } else {
      ego.visible = true;
      await _place(
        ego,
        rearX: -dims.length,
        leftY: 0,
        yaw: 0,
        sx: egoScale.$1,
        sy: egoScale.$2,
        sz: egoScale.$3,
        layoutRearX: egoRear,
        layoutX: egoX,
        layoutY: egoY,
        steer: steer,
        spinDelta: studio > 0 ? 0 : scene.speedMps * dt / wheelRadius,
      );
    }
    await ego.setPaint(input.vehicle.appearance.paintArgb);
    final blink = (scene.monotonicTimeNanos ~/ 500000000).isEven;
    await ego.setLamp(
      MeshRole.tail,
      GpuMaterials.lampStrength(MeshRole.tail, on: look.headlights),
    );
    await ego.setLamp(
      MeshRole.brake,
      GpuMaterials.lampStrength(MeshRole.brake, on: scene.brakeActive),
    );
    await ego.setLamp(
      MeshRole.turnLeft,
      GpuMaterials.lampStrength(
        MeshRole.turnLeft,
        on: scene.leftBlinker && blink,
      ),
    );
    await ego.setLamp(
      MeshRole.turnRight,
      GpuMaterials.lampStrength(
        MeshRole.turnRight,
        on: scene.rightBlinker && blink,
      ),
    );
    await ego.setLamp(
      MeshRole.headlight,
      GpuMaterials.lampStrength(MeshRole.headlight, on: look.headlights),
    );
    await ego.setLamp(
      MeshRole.reverse,
      GpuMaterials.lampStrength(
        MeshRole.reverse,
        on: scene.gear == VehicleGear.reverse,
      ),
    );

    // Other road users.
    final used = <String, int>{};
    final lead = scene.renderedLeadObject;
    var shown = 0;
    final oncomingHeadlights = <(double, double)>[];
    for (final o in scene.renderedObjects) {
      if (!input.layers.objects || studio >= 0.5) break;
      if (o.distanceMeters < -40 || o.distanceMeters > 200) continue;
      // Like the software view: ego-lane vehicles well behind the ego would
      // fill the chase camera's near field; side-lane ones behind are drawn
      // while on screen (SceneObjectFilter).
      if (!SceneObjectFilter.draws(o, input.viewpoint, input.director.camera)) {
        continue;
      }
      final body = switch (o.kind) {
        TrackedObjectKind.unknown => null,
        _ => GpuVehicleLibrary.bodyFor(o),
      };
      if (body == null) continue;
      final layout = GpuVehicleLibrary.of(body);
      final key = body.name;
      final pool = _pools.putIfAbsent(key, () => []);
      final index = used[key] = (used[key] ?? -1) + 1;
      if (index >= pool.length) {
        pool.add(await _newSlot(key, layout.glb, layout));
      }
      final slot = pool[index];
      final length = o.lengthMeters ?? layout.length;
      final crossing = o.crossingHeading;
      final pose = ObjectOrientation.pose(
        scene,
        o,
        length,
        _laneYaw(scene, o.distanceMeters + length / 2),
      );
      final oncoming = pose.oncoming;
      final speed =
          (crossing == null ? null : o.motionSpeedMps) ??
          (scene.speedMps + o.relativeSpeedMps).abs();
      await _place(
        slot,
        rearX: pose.rearX,
        leftY: pose.leftY,
        yaw: pose.yaw,
        sx: length / layout.length,
        sy: (o.widthMeters ?? layout.width) / layout.width,
        sz: (o.heightMeters ?? layout.height) / layout.height,
        layoutRearX: layout.rearX,
        spinDelta: speed * dt / (body == GpuBody.cyclist ? 0.34 : 0.36),
      );
      if (body == GpuBody.suv ||
          body == GpuBody.sedan ||
          body == GpuBody.truck) {
        await slot.setPaint(
          o.displayPaint(
            _paintFor(o, identical(o, lead), look),
            scene.monotonicTimeNanos,
          ),
        );
        await slot.setLamp(
          MeshRole.tail,
          GpuMaterials.lampStrength(MeshRole.tail, on: look.headlights),
        );
        await slot.setLamp(
          MeshRole.brake,
          GpuMaterials.lampStrength(MeshRole.brake, on: o.brakeLights),
        );
        await slot.setLamp(
          MeshRole.headlight,
          GpuMaterials.lampStrength(MeshRole.headlight, on: look.headlights),
        );
        if (oncoming && look.headlights) {
          oncomingHeadlights.add((o.distanceMeters, o.leftMeters));
        }
      } else if (body == GpuBody.cyclist) {
        await slot.setLamp(
          MeshRole.tail,
          GpuMaterials.lampStrength(MeshRole.tail, on: true),
        );
      }
      shown++;
    }
    for (final entry in _pools.entries) {
      final n = (used[entry.key] ?? -1) + 1;
      for (var i = n; i < entry.value.length; i++) {
        await _hide(entry.value[i]);
      }
    }

    // Lights: ego headlights, tail glow, street lamps, oncoming beams.
    final lights = <DirectLight>[];
    final egoRearX = -dims.length;
    if (look.headlights) {
      for (final side in const [1.0, -1.0]) {
        final pos = toFilament(-0.15, side * dims.width * 0.36, 0.72);
        final aim = toFilament(28, side * 0.6 - steer * 6, -0.05);
        final dir = Vector3(aim[0] - pos[0], aim[1] - pos[1], aim[2] - pos[2])
          ..normalize();
        lights.add(
          DirectLight(
            type: LightType.FOCUSED_SPOT,
            color: const LinearColor(1.0, 0.96, 0.90),
            intensity: look.headlightLumens,
            position: Vector3(pos[0], pos[1], pos[2]),
            direction: dir,
            falloffRadius: 90,
            spotLightConeInner: 0.18,
            spotLightConeOuter: 0.62,
            castShadows: false,
          ),
        );
      }
      _tailGlow(
        lights,
        look,
        egoRearX,
        dims.width,
        scene.brakeActive ? (look.night ? 0.8 : 0.42) : 0.2,
      );
    } else if (scene.brakeActive) {
      _tailGlow(lights, look, egoRearX, dims.width, 0.3);
    }
    if (look.streetLights) {
      final lamps = [...world.lamps]
        ..sort((a, b) => (a.x - 10).abs().compareTo((b.x - 10).abs()));
      for (final lamp in lamps.take(_maxLampLights)) {
        final pos = toFilament(lamp.x, lamp.y, lamp.z);
        lights.add(
          DirectLight(
            type: LightType.FOCUSED_SPOT,
            color: const LinearColor(1.0, 0.80, 0.55),
            intensity: look.lampLumens,
            position: Vector3(pos[0], pos[1], pos[2]),
            direction: Vector3(0, -1, 0),
            falloffRadius: 26,
            spotLightConeInner: 0.6,
            spotLightConeOuter: 1.15,
          ),
        );
      }
    }
    for (final (x, y) in oncomingHeadlights.take(2)) {
      final pos = toFilament(x, y, 0.7);
      final aim = toFilament(x - 25, y, 0);
      lights.add(
        DirectLight(
          type: LightType.FOCUSED_SPOT,
          color: const LinearColor(1.0, 0.96, 0.90),
          intensity: look.headlightLumens,
          position: Vector3(pos[0], pos[1], pos[2]),
          direction: Vector3(aim[0] - pos[0], aim[1] - pos[1], aim[2] - pos[2])
            ..normalize(),
          falloffRadius: 60,
          spotLightConeInner: 0.2,
          spotLightConeOuter: 0.6,
        ),
      );
    }
    if (studio > 0) {
      // Soft studio key/fill, exposure-compensated for the active theme.
      for (final (x, y, z, level) in [
        (-dims.length - 2, 4.0, 5.0, 0.8),
        (1.0, -4.0, 4.0, 0.5),
      ]) {
        final pos = toFilament(x, y, z);
        final aim = toFilament(-dims.length / 2, 0, dims.height / 2);
        final dir = Vector3(aim[0] - pos[0], aim[1] - pos[1], aim[2] - pos[2])
          ..normalize();
        lights.add(
          DirectLight(
            type: LightType.FOCUSED_SPOT,
            color: const LinearColor(0.92, 0.96, 1),
            intensity: level * studio / look.exposure * 650,
            position: Vector3(pos[0], pos[1], pos[2]),
            direction: dir,
            falloffRadius: 30,
            spotLightConeInner: 0.5,
            spotLightConeOuter: 1.1,
            castShadows: false,
          ),
        );
      }
    }
    await _syncLights(lights);

    await _setCamera(input);
    return GpuFrameStats(
      worldTriangles: world.triangles + _ribbonTriangles,
      vehicles: shown + 1,
      lights: lights.length + 1,
      buildMs: sw.elapsedMilliseconds,
    );
  }

  /// Red light the tail/brake lamps throw on the road behind the ego: a
  /// spot aimed backward and down from each lamp, so it lights the road
  /// and not the car's own tailgate. [level] = on-screen road brightness.
  void _tailGlow(
    List<DirectLight> lights,
    SceneLook look,
    double rearX,
    double width,
    double level,
  ) {
    for (final side in const [1.0, -1.0]) {
      final pos = toFilament(rearX - 0.08, side * width * 0.36, 0.85);
      final aim = toFilament(rearX - 3.2, side * width * 0.45, 0);
      lights.add(
        DirectLight(
          type: LightType.FOCUSED_SPOT,
          color: const LinearColor(1.0, 0.04, 0.05),
          intensity: level / look.exposure * 110,
          position: Vector3(pos[0], pos[1], pos[2]),
          direction: Vector3(aim[0] - pos[0], aim[1] - pos[1], aim[2] - pos[2])
            ..normalize(),
          falloffRadius: 7,
          spotLightConeInner: 0.35,
          spotLightConeOuter: 1.0,
        ),
      );
    }
  }

  Future<void> _syncLights(List<DirectLight> lights) async {
    // Keep positional slots; changes of light type/static settings recreate
    // that slot. Supported LightManager setters update only changed values.
    while (_lightEntities.length > lights.length) {
      await viewer.removeLight(_lightEntities.last);
      _lightEntities.removeLast();
      _lightStates.removeLast();
    }
    final manager = app.lightManager;
    for (var i = 0; i < lights.length; i++) {
      final next = lights[i];
      if (i == _lightEntities.length) {
        _lightEntities.add(await viewer.addDirectLight(next));
        _lightStates.add(next);
        continue;
      }
      final old = _lightStates[i];
      if (old.type != next.type ||
          old.castShadows != next.castShadows ||
          old.colorTemperature != next.colorTemperature ||
          old.sunAngularRadius != next.sunAngularRadius ||
          old.sunHaloSize != next.sunHaloSize ||
          old.sunHaloFallof != next.sunHaloFallof) {
        final entity = await viewer.addDirectLight(next);
        await viewer.removeLight(_lightEntities[i]);
        _lightEntities[i] = entity;
      } else {
        final e = _lightEntities[i];
        if (old.position != next.position) {
          manager.setPosition(
            e,
            next.position.x,
            next.position.y,
            next.position.z,
          );
        }
        if (old.direction != next.direction) {
          manager.setDirection(
            e,
            next.direction.x,
            next.direction.y,
            next.direction.z,
          );
        }
        if (old.color != next.color) {
          manager.setColor(e, next.color.r, next.color.g, next.color.b);
        }
        if (old.falloffRadius != next.falloffRadius) {
          manager.setFalloff(e, next.falloffRadius);
        }
        final coneChanged =
            old.spotLightConeInner != next.spotLightConeInner ||
            old.spotLightConeOuter != next.spotLightConeOuter;
        if (coneChanged) {
          manager.setSpotLightCone(
            e,
            next.spotLightConeInner,
            next.spotLightConeOuter,
          );
        }
        // Focused-spot luminous intensity depends on the cone angle.
        if (old.intensity != next.intensity || coneChanged) {
          manager.setIntensity(e, next.intensity);
        }
      }
      _lightStates[i] = next;
    }
  }

  Future<void> _setCamera(GpuFrameInput input) async {
    final cam = await viewer.getActiveCamera();
    final camera = input.director.camera;
    final aspect = input.width / input.height;
    if (camera is PerspectiveCamera) {
      // Preserve the shared camera's off-axis principal point. Deriving
      // height from center.y would turn a lens shift into a different FOV.
      final near = camera.nearDepth * 0.6;
      final frustum = camera.frustum(near);
      await cam.setProjection(
        Projection.Perspective,
        frustum.left,
        frustum.right,
        frustum.bottom,
        frustum.top,
        near,
        1200,
      );
      final e = camera.eye;
      final eye = toFilament(e.x, e.y, e.z);
      final f = camera.forward, u = camera.up, l = camera.left;
      final fwd = toFilament(f.x, f.y, f.z);
      final up0 = toFilament(u.x, u.y, u.z);
      final left = toFilament(l.x, l.y, l.z);
      final r = input.director.rollRadians;
      final up = [
        for (var i = 0; i < 3; i++)
          up0[i] * math.cos(r) + left[i] * math.sin(r),
      ];
      await cam.lookAt(
        Vector3(eye[0], eye[1], eye[2]),
        focus: Vector3(
          eye[0] + fwd[0] * 10,
          eye[1] + fwd[1] * 10,
          eye[2] + fwd[2] * 10,
        ),
        up: Vector3(up[0], up[1], up[2]),
      );
    } else {
      // Top-down: orthographic-like high perspective looking straight down.
      await cam.setProjectionFromVerticalFieldOfView(24, 1, 1200, aspect);
      await cam.lookAt(
        Vector3(0, 150, -12),
        focus: Vector3(0, 0, -12),
        up: Vector3(0, 0, -1),
      );
    }
  }

  static int _paintFor(TrackedObject o, bool lead, SceneLook look) {
    if (lead) return 0xFF4F6FE8;
    const colors = [
      0xFFF2F3F5,
      0xFFE6E8EA,
      0xFFB9BEC4,
      0xFF6B7178,
      0xFF23262A,
      0xFF2D3E5C,
      0xFFF2F3F5,
      0xFF8C2A2E,
    ];
    final id = o.displayAppearanceId ?? o.id ?? (o.distanceMeters * 10).round();
    var h = (id * 0x27d4eb2d) & 0x7fffffff;
    h = (h ^ (h >> 15)) * 0x2c1b3c6d & 0x7fffffff;
    return colors[h % colors.length];
  }

  static double _laneYaw(RoadScene scene, double x) {
    if (scene.plannedPath.length < 2) return 0;
    final last = scene.plannedPath.last.forwardMeters;
    final a = math.min(x - 2, last - 4);
    final slope = (scene.pathLeftAt(a + 4) - scene.pathLeftAt(a)) / 4;
    return math.atan(slope).clamp(-0.6, 0.6);
  }

  Future<void> dispose() async {
    for (final e in _lightEntities) {
      await viewer.removeLight(e);
    }
    if (_sun != null) {
      await viewer.removeLight(_sun!);
    }
    await _persistentWorld?.dispose();
    await _persistentRibbon?.dispose();
    _persistentWorld = null;
    _persistentRibbon = null;
    await viewer.destroyAssets();
    _pools.clear();
    _ego = null;
    _world = null;
    _worldMesh = null;
    _worldKey = null;
    _ribbonKey = null;
    _ribbonTriangles = 0;
    _lightEntities.clear();
    _lightStates.clear();
    _viewport = null;
    _ribbon = null;
  }
}

extension on SceneLayers {
  SceneLayers copyWithPath(bool path) =>
      SceneLayers(lanes: lanes, objects: objects, path: path, scenery: scenery);
}
