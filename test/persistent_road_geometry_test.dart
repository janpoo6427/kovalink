import "dart:convert";
import "dart:typed_data";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/gpu_scene/gltf_scene_builder.dart";
import "package:kovalink/src/gpu_scene/road_world_glb.dart";
import "package:kovalink/src/gpu_scene/scene_look.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_theme.dart";
import "package:kovalink/src/services/demo_drive_scenario.dart";

void main() {
  test(
    "lazy descriptors preserve all GLB attributes and repeated serialization",
    () {
      final scene = DemoDriveScenario(
        route: DemoRoute.city,
      ).sceneAt(const Duration(seconds: 30));
      final road = RoadWorldGlb.build(
        scene,
        SceneLook.resolve(SceneTheme.night, scene.roadType),
      );
      final bytes = road.glb;
      final header = ByteData.sublistView(bytes);
      final json =
          jsonDecode(
                utf8.decode(
                  bytes.sublist(20, 20 + header.getUint32(12, Endian.little)),
                ),
              )
              as Map;
      final meshes = json["meshes"] as List;
      expect(meshes.length, road.geometry.meshes.length);
      var triangles = 0;
      for (var m = 0; m < meshes.length; m++) {
        final descriptors = road.geometry.meshes[m].primitives;
        expect((meshes[m]["primitives"] as List).length, descriptors.length);
        for (final p in descriptors) {
          expect(p.normals.length, p.positions.length);
          expect(
            p.colors == null || p.colors!.length == p.vertexCount * 4,
            isTrue,
          );
          triangles += p.indices.length ~/ 3;
        }
      }
      expect(triangles, road.triangles);
      expect(road.geometry.toGlb(generator: "KovaLink road world"), bytes);
    },
  );
  test("empty mesh does not shift retained mesh or material indices", () {
    final builder = GltfSceneBuilder();
    expect(builder.mesh("empty", []), -1);
    final material = builder.material({"name": "white"});
    final index = builder.mesh("triangle", [
      GltfPrimitive(
        positions: Float32List(9),
        normals: Float32List(9),
        indices: Uint32List.fromList([0, 1, 2]),
        material: material,
      ),
    ]);
    expect(index, 0);
    builder.node("triangle", mesh: index);
    expect(builder.toGlb(), isNotEmpty);
  });
}
