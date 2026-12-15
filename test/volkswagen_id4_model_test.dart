import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh_loader.dart';
import 'package:kovalink/src/vehicle_pack/model_pack_validator.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';
import 'package:kovalink/src/vehicle_pack/zip_writer.dart';

class _Files extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(File(key).readAsBytesSync());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id4 = VehicleModelLibrary.volkswagenId4ModelId;
  const directory = 'assets/vehicles/volkswagen_id4';

  group('automatic model for the recognized car', () {
    test('MEB and ID.4 names select the ID.4 model', () {
      for (final name in [
        'VOLKSWAGEN_ID4_MK1',
        'VOLKSWAGEN_ID4_MK2',
        'Volkswagen ID.4 2021-23',
        'volkswagen id 4',
        'VOLKSWAGEN_MEB',
        'AUDI_Q4_MEB',
        'MEB',
      ]) {
        expect(VehicleModelLibrary.autoModelIdFor(name), id4, reason: name);
      }
    });

    test('other cars keep the default model', () {
      for (final name in [
        null,
        '',
        'HYUNDAI_IONIQ_9',
        'KIA_EV9',
        'VOLKSWAGEN_GOLF_MK7',
        'VOLKSWAGEN_ID3_MK1',
        'HYUNDAI_ID40',
        'MEBX',
      ]) {
        expect(VehicleModelLibrary.autoModelIdFor(name), isNull, reason: name);
        expect(
          VehicleModelLibrary.effectiveModelId(
            selectedModelId: null,
            vehicleName: name,
          ),
          VehicleModelLibrary.defaultModelId,
        );
      }
    });

    test('an explicit choice wins over the recognized car', () {
      expect(
        VehicleModelLibrary.effectiveModelId(
          selectedModelId: null,
          vehicleName: 'VOLKSWAGEN_ID4_MK1',
        ),
        id4,
      );
      expect(
        VehicleModelLibrary.effectiveModelId(
          selectedModelId: 'kovalink-sedan',
          vehicleName: 'VOLKSWAGEN_ID4_MK1',
        ),
        'kovalink-sedan',
      );
    });
  });

  test(
    'bundled ID.4 pack validates, loads and fits the render budget',
    () async {
      final pack = ZipWriter.build([
        for (final file in ['vehicle.json', 'vehicle.glb', 'LICENSE.md'])
          ZipWriterEntry(file, File('$directory/$file').readAsBytesSync()),
      ]);
      final validation = ModelPackValidator.validate(pack);
      expect(validation.accepted, isTrue, reason: '${validation.rejection}');
      expect(validation.warnings, isEmpty);

      final library = VehicleModelLibrary(
        storageRoot: () async => Directory.systemTemp,
        bundle: _Files(),
      );
      expect((await library.list()).map((e) => e.id), contains(id4));
      final selected = await library.load(id4);
      expect(selected.manifest.id, id4);
      expect(selected.warnings, isEmpty);

      final loaded = await VehicleMeshLoader.load(
        selected.glbAssetPath,
        selected.manifest,
        bundle: _Files(),
      );
      final mesh = loaded.mesh;
      expect(mesh, isNotNull, reason: loaded.warnings.join('\n'));
      expect(
        mesh!.lod0.triangleCount,
        lessThanOrEqualTo(VehicleMeshSet.renderTriangleBudget),
      );
      expect(mesh.lod0.positions.every((p) => p.isFinite), isTrue);
      final roles = mesh.lod0.materials.map((m) => m.role).toSet();
      expect(
        roles,
        containsAll([
          MeshRole.paint,
          MeshRole.glass,
          MeshRole.tail,
          MeshRole.brake,
          MeshRole.tire,
          MeshRole.rim,
        ]),
      );
    },
  );
}
