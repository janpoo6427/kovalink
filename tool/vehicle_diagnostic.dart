// ignore_for_file: avoid_print
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';
import 'package:kovalink/src/vehicle_mesh/mesh_builder.dart';

void main() {
  final b = BuiltinVehicles.builderFor(BuiltinBody.suv);
  final m = b.build();
  final bad = <String, int>{};
  for (var t = 0; t < m.triangleCount; t++) {
    P3 at(int k) {
      final i = m.indices[t * 3 + k] * 3;
      return P3(m.positions[i], m.positions[i + 1], m.positions[i + 2]);
    }

    final face = (at(1) - at(0)).cross(at(2) - at(0));
    final i = m.indices[t * 3] * 3;
    final n = P3(m.normals[i], m.normals[i + 1], m.normals[i + 2]);
    if (face.dot(n) <= 0) {
      final p = at(0);
      final key =
          '${b.parts[b.triangleParts[t]]} ${m.materials[m.triangleMaterials[t]].name} x=${(p.x * 10).round() / 10}';
      bad[key] = (bad[key] ?? 0) + 1;
    }
  }
  print(bad);
}
