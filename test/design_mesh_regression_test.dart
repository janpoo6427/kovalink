import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';
import 'package:kovalink/src/vehicle_mesh/sculpted_vehicles.dart';
import 'package:kovalink/src/vehicle_mesh/vehicle_mesh.dart';
import 'package:kovalink/src/gpu_scene/vehicle_gpu_glb.dart';

void main() {
  test('front plate has depth separation from grille on SUV and sedan', () {
    for (final mesh in [BuiltinVehicles.suv, BuiltinVehicles.sedan]) {
      final plate = <double>[], grille = <double>[];
      final suv = identical(mesh, BuiltinVehicles.suv);
      for (var t = 0; t < mesh.triangleCount; t++) {
        final m = mesh.materials[mesh.triangleMaterials[t]];
        for (var k = 0; k < 3; k++) {
          final v = mesh.indices[t * 3 + k];
          final x = mesh.positions[v * 3];
          if (x < 4) continue;
          final y = mesh.positions[v * 3 + 1], z = mesh.positions[v * 3 + 2];
          // Compare local normal offsets from the same curved fascia, not x
          // coordinates at unrelated lateral/height positions. The reference
          // is the generator's own un-recessed skin (raked nose, swept ends).
          final skinX = SculptedVehicles.frontSkinX(suv: suv, y: y, z: z);
          if (m.role == MeshRole.plate) plate.add(x - skinX);
          if (m.name == 'KL_Intake') grille.add(x - skinX);
        }
      }
      expect(plate, isNotEmpty);
      expect(grille, isNotEmpty);
      expect(plate.every((p) => p > .0229), isTrue);
      expect(grille.every((g) => g < .00001), isTrue);
      expect(grille.reduce((a, b) => a < b ? a : b), lessThan(-.09));
      expect(
        plate.reduce((a, b) => a < b ? a : b) -
            grille.reduce((a, b) => a > b ? a : b),
        greaterThan(.0229),
      );
      expect(mesh.triangleCount, lessThan(VehicleMeshSet.renderTriangleBudget));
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
