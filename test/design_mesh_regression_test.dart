import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh.dart';
import 'package:kovalink/src/gpu_scene/vehicle_gpu_glb.dart';

void main() {
  test('front plate has depth separation from grille on SUV and sedan', () {
    for (final mesh in [BuiltinVehicles.suv, BuiltinVehicles.sedan]) {
      final plate = <double>[], grille = <double>[];
      for (var t = 0; t < mesh.triangleCount; t++) {
        final m = mesh.materials[mesh.triangleMaterials[t]];
        for (var k = 0; k < 3; k++) {
          final v = mesh.indices[t * 3 + k];
          final x = mesh.positions[v * 3];
          if (x < 4) continue;
          if (m.role == MeshRole.plate) plate.add(x);
          if (m.name == 'KL_Grille_Decal') grille.add(x);
        }
      }
      expect(plate, isNotEmpty);
      expect(grille, isNotEmpty);
      expect(plate.first - grille.first, closeTo(.004, .00001));
      expect(mesh.triangleCount, lessThan(5000));
    }
  });
  test('GPU cabin stays below roof and behind sloping windshield', () {
    for (final body in [BuiltinBody.suv, BuiltinBody.sedan]) {
      final b = BuiltinVehicles.builderFor(body);
      final mesh = b.build();
      final glb = VehicleGpuGlb.write(b, rearAxleX: 0);
      final header = ByteData.sublistView(glb);
      final jsonLength = header.getUint32(12, Endian.little);
      final doc =
          jsonDecode(utf8.decode(glb.sublist(20, 20 + jsonLength)))
              as Map<String, dynamic>;
      final nodes = (doc['nodes'] as List).cast<Map<String, dynamic>>();
      final cabin = nodes.singleWhere((n) => n['name'] == 'Cabin');
      final primitive = doc['meshes'][cabin['mesh']]['primitives'][0];
      final accessor = doc['accessors'][primitive['attributes']['POSITION']];
      final hi = (accessor['max'] as List).cast<num>();
      final lo = (accessor['min'] as List).cast<num>();
      expect(hi[1], lessThan(mesh.bounds.height * .75));
      expect(hi[2], lessThan(mesh.bounds.length * .67));
      expect(hi[0] - lo[0], lessThan(mesh.bounds.width * .5));
    }
  });
}
