import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';
import 'package:kovalink/src/vehicle_mesh/glb_writer.dart';
import 'package:kovalink/src/vehicle_mesh/mesh_builder.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh_loader.dart';
import 'package:kovalink/src/vehicle_pack/model_pack_validator.dart';
import 'package:kovalink/src/vehicle_pack/zip_writer.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';

class _Files extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(File(key).readAsBytesSync());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (body, id, dir) in [
    (BuiltinBody.suv, 'kovalink-basic', 'kovalink_basic'),
    (BuiltinBody.sedan, 'kovalink-sedan', 'kovalink_sedan'),
  ]) {
    test(
      '$id deterministic original geometry, runtime load, pack and axle contract',
      () async {
        final b = BuiltinVehicles.builderFor(body);
        final mesh = b.build();
        final bytes = GlbWriter.write(b, rearAxleX: .95);
        expect(
          bytes,
          orderedEquals(
            GlbWriter.write(BuiltinVehicles.builderFor(body), rearAxleX: .95),
          ),
        );
        final directory = 'assets/vehicles/$dir';
        expect(
          bytes,
          orderedEquals(File('$directory/vehicle.glb').readAsBytesSync()),
        );
        expect(bytes.length, lessThan(24 * 1024 * 1024));
        expect(mesh.triangleCount, inInclusiveRange(6500, 20000));
        expect(mesh.positions.every((p) => p.isFinite), isTrue);
        // Check every corner, not only the first vertex or a 99% allowance.
        for (var t = 0; t < mesh.triangleCount; t++) {
          P3 point(int k) {
            final i = mesh.indices[t * 3 + k] * 3;
            return P3(
              mesh.positions[i],
              mesh.positions[i + 1],
              mesh.positions[i + 2],
            );
          }

          final face = (point(1) - point(0)).cross(point(2) - point(0));
          expect(
            face.length,
            greaterThan(1e-10),
            reason: 'zero-area triangle $t',
          );
          for (var k = 0; k < 3; k++) {
            final i = mesh.indices[t * 3 + k] * 3;
            final n = P3(
              mesh.normals[i],
              mesh.normals[i + 1],
              mesh.normals[i + 2],
            );
            expect(n.length, closeTo(1, 1e-5));
            expect(
              face.dot(n),
              greaterThan(0),
              reason: 'triangle $t corner $k',
            );
          }
        }

        final pack = ZipWriter.build([
          for (final file in ['vehicle.json', 'vehicle.glb', 'LICENSE.md'])
            ZipWriterEntry(file, File('$directory/$file').readAsBytesSync()),
        ]);
        final validation = ModelPackValidator.validate(pack);
        expect(validation.accepted, isTrue, reason: '${validation.rejection}');
        expect(pack.length, lessThan(32 * 1024 * 1024));
        final library = VehicleModelLibrary(
          storageRoot: () async => Directory.systemTemp,
          bundle: _Files(),
        );
        final selected = await library.load(id);
        expect(selected.manifest.id, id);
        expect(selected.warnings, isEmpty);
        final loaded = await VehicleMeshLoader.load(
          selected.glbAssetPath,
          selected.manifest,
          bundle: _Files(),
        );
        expect(loaded.mesh, isNotNull, reason: loaded.warnings.join('\n'));
        expect(loaded.mesh!.lod0.triangleCount, mesh.triangleCount);
        expect(
          loaded.mesh!.lod1.triangleCount,
          lessThanOrEqualTo(VehicleMeshSet.lod1Triangles),
        );
        expect(
          loaded.mesh!.lod2.triangleCount,
          lessThanOrEqualTo(VehicleMeshSet.lod2Triangles),
        );
        final data = ByteData.sublistView(bytes);
        final len = data.getUint32(12, Endian.little);
        final gltf =
            jsonDecode(utf8.decode(bytes.sublist(20, 20 + len)))
                as Map<String, dynamic>;
        final nodes = (gltf['nodes'] as List).cast<Map<String, dynamic>>();
        for (final name in [
          'Wheel_FL',
          'Wheel_FR',
          'Wheel_RL',
          'Wheel_RR',
          'Brake_L',
          'Brake_R',
          'Brake_C',
          'Turn_FL',
          'Turn_FR',
          'Turn_RL',
          'Turn_RR',
          'Reverse_L',
          'Reverse_R',
        ]) {
          expect(nodes.any((n) => n['name'] == name), isTrue, reason: name);
        }
        for (final node in nodes.where(
          (n) => (n['name'] as String).startsWith('Wheel_'),
        )) {
          final translation = (node['translation'] as List).cast<num>();
          final front = (node['name'] as String).startsWith('Wheel_F');
          expect(translation[2], closeTo(front ? 2.8 : 0, 1e-5));
          expect(
            translation[1],
            closeTo(body == BuiltinBody.suv ? .36 : .33, 1e-5),
          );
        }
        // Inner arch skin must stay clear of the tire envelope above each axle.
        for (final axle in [.95, 3.75]) {
          final r = body == BuiltinBody.suv ? .36 : .33;
          final candidates = <double>[];
          for (var v = 0; v < mesh.vertexCount; v++) {
            if (mesh.materials[mesh.vertexMaterials[v]].role !=
                MeshRole.paint) {
              continue;
            }
            final i = v * 3;
            if ((mesh.positions[i] - axle).abs() < .001 &&
                mesh.positions[i + 1].abs() > .78) {
              candidates.add(mesh.positions[i + 2]);
            }
          }
          expect(candidates, isNotEmpty);
          expect(
            candidates.reduce((a, b) => a < b ? a : b),
            greaterThan(r * 2 + .025),
          );
        }
      },
    );
  }
  test('both bundled choices preserve existing toy selection', () async {
    final library = VehicleModelLibrary(
      storageRoot: () async => Directory.systemTemp,
      bundle: _Files(),
    );
    expect(
      (await library.list()).map((e) => e.id),
      containsAll(['kovalink-basic', 'kovalink-sedan', 'khronos-toy-car']),
    );
    expect(
      (await library.load('khronos-toy-car')).manifest.id,
      'khronos-toy-car',
    );
  });
}
