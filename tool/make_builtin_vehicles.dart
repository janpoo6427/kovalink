// Deterministically regenerate both original KovaLink passenger-car packs.
// dart run tool/make_builtin_vehicles.dart [optional-suv-output.glb]
import 'dart:io';
import 'package:kovalink/src/vehicle_mesh/builtin_vehicles.dart';
import 'package:kovalink/src/vehicle_mesh/glb_writer.dart';

void main(List<String> args) {
  for (final (body, path) in [
    (
      BuiltinBody.suv,
      args.isEmpty ? 'assets/vehicles/kovalink_basic/vehicle.glb' : args.first,
    ),
    if (args.isEmpty)
      (BuiltinBody.sedan, 'assets/vehicles/kovalink_sedan/vehicle.glb'),
  ]) {
    final builder = BuiltinVehicles.builderFor(body);
    final bytes = GlbWriter.write(
      builder,
      rearAxleX: BuiltinVehicles.suvRearAxleX,
    );
    File(path).writeAsBytesSync(bytes);
    stdout.writeln(
      'wrote $path (${bytes.length} bytes, ${builder.triangleCount} triangles)',
    );
  }
}
