import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_ego_model.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_projection.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/vehicle_model_manifest.dart';
import 'package:kovalink/src/services/vehicle_model_repository.dart';
import 'package:kovalink/src/vehicle_mesh/glb_writer.dart';
import 'package:kovalink/src/vehicle_mesh/mesh_builder.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh_loader.dart';

const scene = RoadScene(
  monotonicTimeNanos: 1000000000,
  speedMps: 20,
  setSpeedMps: 25,
  steeringAngleDegrees: 0,
  engaged: true,
  plannedPath: [],
  leftLane: [],
  rightLane: [],
  objects: [],
);
const size = Size(800, 600);
Future<Uint8List> render(
  VehicleModelLoadResult? model, {
  bool night = false,
  String? name,
}) async {
  final r = ui.PictureRecorder();
  FreshRoadPainter(
    scene: scene,
    night: night,
    egoModel: model,
  ).paint(Canvas(r), size);
  final p = r.endRecording();
  final image = await p.toImage(800, 600);
  final pixels = (await image.toByteData())!.buffer.asUint8List();
  final out = Platform.environment['FRESH_VEHICLE_OUT'];
  if (out != null && name != null) {
    Directory(out).createSync(recursive: true);
    File('$out/$name-${night ? 'night' : 'day'}.png').writeAsBytesSync(
      (await image.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List(),
    );
  }
  image.dispose();
  p.dispose();
  return pixels;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final models = <String, VehicleModelLoadResult>{};
  setUpAll(() async {
    for (final name in ['kovalink_basic', 'kovalink_sedan', 'toy_car']) {
      final result = await VehicleModelRepository.loadBundled(
        directory: 'assets/vehicles/$name/',
      );
      final loaded = await VehicleMeshLoader.load(
        result.glbAssetPath,
        result.manifest,
      );
      expect(loaded.mesh, isNotNull, reason: loaded.warnings.join(', '));
      models[name] = result.withMesh(loaded.mesh, loaded.warnings);
    }
    // A real GLB round-trip, not a hand-injected fake mesh. Deliberately use
    // the basic ID with a file:// URL: ID collisions must not hide uploads.
    final builder = MeshBuilder();
    builder.box(
      const P3(0, -1, 0),
      const P3(5, 1, 1),
      const MeshMaterial(name: 'CustomBody', baseColor: 0xff21c681),
    );
    builder.box(
      const P3(1, -.8, 1),
      const P3(3.2, .8, 2),
      const MeshMaterial(name: 'CustomCab', baseColor: 0xffe6af24),
    );
    builder.box(
      const P3(-.01, -.7, .4),
      const P3(0, .7, .7),
      const MeshMaterial(
        name: 'Rear_Decal',
        role: MeshRole.tail,
        baseColor: 0xffff0000,
      ),
    );
    builder.box(
      const P3(5, -.7, .4),
      const P3(5.01, .7, .7),
      const MeshMaterial(name: 'Front_Decal', baseColor: 0xff0000ff),
    );
    final base = VehicleModelLoadResult.bundledDefault;
    final manifest = base.manifest.copyWith(
      dimensions: const VehicleDimensions(
        length: 5,
        width: 2,
        height: 2,
        wheelbase: 3,
      ),
    );
    final glb = GlbWriter.write(builder, rearAxleX: 1);
    final upload = File('build/fresh-vehicle-test-upload.glb');
    upload.parent.createSync(recursive: true);
    upload.writeAsBytesSync(glb);
    try {
      final loaded = await VehicleMeshLoader.load(
        'file://${upload.absolute.path}',
        manifest,
      );
      expect(loaded.mesh, isNotNull, reason: loaded.warnings.join(', '));
      models['upload'] = VehicleModelLoadResult(
        manifest: manifest,
        glbAssetPath: 'file://${upload.absolute.path}',
        mesh: loaded.mesh,
        warnings: loaded.warnings,
      );
    } finally {
      upload.deleteSync();
    }
  });
  tearDownAll(FreshEgoModel.clearCache);
  test(
    'approved basic retains exact pixels before and after GLB loading',
    () async {
      for (final night in [false, true]) {
        final expected = await render(null, night: night);
        expect(
          await render(VehicleModelLoadResult.bundledDefault, night: night),
          orderedEquals(expected),
        );
        expect(
          await render(models['kovalink_basic'], night: night, name: 'basic'),
          orderedEquals(expected),
        );
      }
    },
  );
  test(
    'actual builtins and file upload retain selected geometry, rear orientation and envelope',
    () async {
      for (final entry in models.entries) {
        final model = FreshEgoModel(entry.value);
        if (entry.key == 'kovalink_basic') continue;
        expect(model.approvedDefault, isFalse);
        expect(model.mesh, same(entry.value.mesh!.lod0));
        expect(
          model.mesh.triangleCount,
          lessThanOrEqualTo(VehicleMeshSet.renderTriangleBudget),
        );
        final projection = FreshProjection(size);
        final bounds = FreshLiveAdapter.egoBounds(size, egoModel: entry.value)!;
        expect(bounds, model.bounds(projection));
        expect(bounds.left, greaterThan(0));
        expect(bounds.right, lessThan(size.width));
        expect(bounds.top, greaterThan(0));
        expect(bounds.bottom, lessThan(size.height));
        final positions = model.mesh.positions;
        for (var i = 0; i < positions.length; i += 3) {
          final q = projection.project(
            model.worldPoint(positions[i], positions[i + 1], positions[i + 2]),
          )!;
          expect(bounds.inflate(.001).contains(q), isTrue);
        }
        final rear = projection.project(
          ScenePoint(forwardMeters: -model.length, leftMeters: 0),
        )!;
        final front = projection.project(
          const ScenePoint(forwardMeters: 0, leftMeters: 0),
        )!;
        expect(rear.dy, greaterThan(front.dy));
        for (final night in [false, true]) {
          final bytes = await render(
            entry.value,
            night: night,
            name: entry.key,
          );
          expect(bytes, isNot(orderedEquals(await render(null, night: night))));
        }
      }
      // The asymmetric fixture has a red rear and blue front: rear faces camera.
      final bytes = await render(models['upload']);
      var red = 0, blue = 0;
      for (var i = 0; i < bytes.length; i += 4) {
        if (bytes[i] > bytes[i + 1] * 1.6 && bytes[i] > bytes[i + 2] * 1.6) {
          red++;
        }
        if (bytes[i + 2] > bytes[i] * 1.6 &&
            bytes[i + 2] > bytes[i + 1] * 1.6) {
          blue++;
        }
      }
      expect(red, greaterThan(10));
      expect(blue, 0);
    },
  );
  test(
    'fresh and reused camera projections are identical for mesh vertices',
    () {
      final fresh = FreshProjection(size);
      final camera = FreshMarkerCamera(size);
      for (final x in [-7.0, -4.6, 0.0]) {
        for (final y in [-1.5, 0.0, 1.5]) {
          final a = fresh.project(
            ScenePoint(forwardMeters: x, leftMeters: y, upMeters: 1.2),
          )!;
          final b = camera.project(V3(x, y, 1.2))!.offset;
          expect((a - b).distance, lessThan(1e-9));
        }
      }
    },
  );
  test(
    'loader failures retain warnings and draw its built-in fallback, not the approved basic',
    () async {
      final original = models['upload']!;
      final failed = original.withMesh(null, ['deliberate load failure']);
      expect(FreshEgoModel(failed).approvedDefault, isFalse);
      expect(failed.warnings, contains('deliberate load failure'));
      expect(
        await render(failed),
        isNot(orderedEquals(await render(original))),
      );
    },
  );
  test('cache reuses full mesh recording and bounds retained pictures', () {
    FreshEgoModel.clearCache();
    var timestamp = 1000000000;
    void draw(VehicleModelLoadResult model, bool night) {
      final telemetry = RoadScene(
        monotonicTimeNanos: timestamp++,
        speedMps: 21,
        setSpeedMps: 25,
        steeringAngleDegrees: 1,
        engaged: true,
        plannedPath: const [],
        leftLane: const [],
        rightLane: const [],
        objects: const [],
      );
      final r = ui.PictureRecorder();
      FreshRoadPainter(
        scene: telemetry,
        night: night,
        egoModel: model,
      ).paint(Canvas(r), size);
      r.endRecording().dispose();
    }

    final before = FreshEgoModel.debugBuildCount;
    for (var i = 0; i < 30; i++) {
      draw(models['upload']!, false);
    }
    expect(FreshEgoModel.debugBuildCount - before, 1);
    // Repository creates profiles per getter; their value equality is crucial.
    expect(models['upload']!.profile, models['upload']!.profile);
    draw(models['upload']!.withMesh(models['upload']!.mesh), false);
    expect(FreshEgoModel.debugBuildCount - before, 1);
    FreshEgoModel.clearCache();
    expect(FreshEgoModel.debugCachedPictures, 0);
    draw(models['upload']!, false);
    expect(FreshEgoModel.debugBuildCount - before, 2);
    for (final model in models.values) {
      draw(model, false);
      draw(model, true);
    }
    expect(FreshEgoModel.debugCachedPictures, lessThanOrEqualTo(4));
  });
  test('fresh implementation never invokes an old road renderer', () {
    for (final file in Directory(
      'lib/src/features/road_view/fresh_road',
    ).listSync().whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final text = file.readAsStringSync();
      expect(text, isNot(contains('RoadWorldPainter(')));
      expect(text, isNot(contains('GpuRoadSurface(')));
      if (text.contains('road_world_painter.dart')) {
        expect(text, contains('show SceneLayers'));
      }
    }
  });
}
