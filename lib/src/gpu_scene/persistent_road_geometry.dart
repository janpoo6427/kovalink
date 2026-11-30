import "dart:convert";
import "package:flutter/foundation.dart" show listEquals;
import "package:thermion_dart/thermion_dart.dart";
// ignore: implementation_imports
import "package:thermion_dart/src/filament/src/implementation/ffi_surface_orientation.dart";
// ignore: implementation_imports
import "package:thermion_dart/src/filament/src/interface/surface_orientation.dart";
import "gltf_scene_builder.dart";
import "road_world_glb.dart";

/// Owns geometry before its borrowed glTF materials. All operations are awaited
/// by the renderer: a borrowed vertex buffer never outlives its owning asset.
class PersistentRoadGeometry {
  PersistentRoadGeometry(this.viewer);
  final ThermionViewer viewer;
  final Map<String, _Part> _parts = {};
  final Map<String, _MaterialOwner> _materials = {};
  int uploads = 0;
  int creates = 0;
  int materialLoads = 0;

  Future<void> update(RoadWorldMesh world, {required bool shadows}) async {
    final pending = <Future>[];
    final wanted = <String>{};
    final materialKeys = <String>{};
    final descriptors = world.geometry.materials;
    try {
      for (final mesh in world.geometry.meshes) {
        for (var i = 0; i < mesh.primitives.length; i++) {
          final p = mesh.primitives[i];
          final key = "${mesh.name}/$i";
          wanted.add(key);
          // Include vertex-color shader variant: the seed primitive must have
          // the same COLOR_0 presence as the eventual geometry.
          final materialKey =
              "${jsonEncode(descriptors[p.material])}/${p.colors != null}/${p.uvs != null}";
          materialKeys.add(materialKey);
          var material = _materials[materialKey];
          if (material == null) {
            final seed = GltfSceneBuilder();
            final m = seed.material(descriptors[p.material]);
            final index = seed.mesh("MaterialSeed", [
              GltfPrimitive(
                positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 0, 1]),
                normals: Float32List.fromList([0, 1, 0, 0, 1, 0, 0, 1, 0]),
                indices: Uint32List.fromList([0, 1, 2]),
                uvs: p.uvs == null
                    ? null
                    : Float32List.fromList([0, 0, 1, 0, 0, 1]),
                material: m,
                colors: p.colors == null
                    ? null
                    : (Float32List(12)..fillRange(0, 12, 1)),
              ),
            ]);
            seed.node("MaterialSeed", mesh: index);
            final asset = await viewer.loadGltfFromBuffer(
              seed.toGlb(),
              addToScene: false,
            );
            final entity = await asset.getChildEntity("MaterialSeed");
            if (entity == null) {
              await viewer.destroyAsset(asset);
              throw StateError("Missing material seed entity");
            }
            material = _MaterialOwner(
              asset,
              await asset.getMaterialInstanceAt(entity: entity),
            );
            _materials[materialKey] = material;
            materialLoads++;
          }
          final old = _parts[key];
          final topologySame =
              old != null &&
              old.materialKey == materialKey &&
              old.previous.positions.length == p.positions.length &&
              listEquals(old.previous.indices, p.indices);
          if (!topologySame) {
            final asset = await viewer.createGeometry(
              Geometry(
                p.positions,
                p.indices,
                normals: p.normals,
                colors: p.colors,
                uvs: p.uvs,
              ),
              materialInstances: [material.instance],
            );
            try {
              final vb = asset.getVertexBuffer();
              if (vb == null || !vb.supportsSetBufferAt) {
                throw UnsupportedError(
                  "Road geometry needs directly writable vertex buffers",
                );
              }
              await asset.setCastShadows(shadows);
              await asset.setReceiveShadows(true);
              _parts[key] = _Part(asset, vb, p, materialKey, shadows);
              creates++;
            } catch (_) {
              await viewer.destroyAsset(asset);
              rethrow;
            }
            if (old != null) await viewer.destroyAsset(old.asset);
          } else {
            final changedPositions = !listEquals(
              old.previous.positions,
              p.positions,
            );
            final changedNormals = !listEquals(old.previous.normals, p.normals);
            final changedUvs = !listEquals(old.previous.uvs, p.uvs);
            if (changedPositions) {
              pending.add(old.vertices.setBufferAt(0, p.positions));
              uploads++;
            }
            // createGeometry always includes normals here: FLOAT4 tangent
            // quaternions at stream 1 (not glTF editable SHORT4 format).
            if (changedNormals ||
                changedUvs ||
                (changedPositions && p.uvs != null)) {
              final builder = FFISurfaceOrientationBuilder()
                ..vertexCount(p.vertexCount)
                ..positions(p.positions)
                ..normals(p.normals)
                ..triangleCount(p.indices.length ~/ 3)
                ..trianglesUint32(p.indices);
              // No road material has a tangent-space texture. With absent UVs,
              // the normal alone determines the tangent frame, so unchanged
              // normals keep the valid frame even when the vertices translate.
              builder.uvs(p.uvs ?? Float32List(p.vertexCount * 2));
              final orientation = await builder.build();
              try {
                final tangents = await orientation.getQuats(
                  QuaternionFormat.FLOAT4,
                  p.vertexCount,
                );
                pending.add(old.vertices.setBufferAt(1, tangents));
                uploads++;
              } finally {
                await orientation.destroy();
              }
            }
            if (changedUvs) {
              final uv = p.uvs ?? Float32List(p.vertexCount * 2);
              pending.add(old.vertices.setBufferAt(2, uv));
              pending.add(old.vertices.setBufferAt(3, uv));
              uploads += 2;
            }
            if (!listEquals(old.previous.colors, p.colors)) {
              final colors =
                  p.colors ??
                  (Float32List(p.vertexCount * 4)
                    ..fillRange(0, p.vertexCount * 4, 1));
              pending.add(old.vertices.setBufferAt(4, colors));
              uploads++;
            }
            if (old.shadows != shadows) {
              await old.asset.setCastShadows(shadows);
              old.shadows = shadows;
            }
            // Geometry assets disable culling, but keep their renderable AABB
            // current for shadows and any later culling enabled by the caller.
            if (changedPositions) {
              final bounds = Aabb3();
              final first = Vector3(
                p.positions[0],
                p.positions[1],
                p.positions[2],
              );
              bounds.min.setFrom(first);
              bounds.max.setFrom(first);
              for (var j = 3; j < p.positions.length; j += 3) {
                bounds.hullPoint(
                  Vector3(
                    p.positions[j],
                    p.positions[j + 1],
                    p.positions[j + 2],
                  ),
                );
              }
              pending.add(
                viewer.app.renderableManager.setAxisAlignedBoundingBox(
                  old.asset.entity,
                  bounds,
                ),
              );
            }
            old.previous = p;
          }
        }
      }
    } finally {
      // Even an exception must settle accepted uploads before owner disposal.
      await Future.wait(pending);
    }
    for (final key
        in _parts.keys.where((key) => !wanted.contains(key)).toList()) {
      await viewer.destroyAsset(_parts.remove(key)!.asset);
    }
    // Materials cannot be destroyed before every dependent geometry is gone.
    for (final key
        in _materials.keys
            .where((key) => !materialKeys.contains(key))
            .toList()) {
      await viewer.destroyAsset(_materials.remove(key)!.asset);
    }
  }

  bool _visible = true;
  Future<void> setVisible(bool visible) async {
    if (_visible == visible) return;
    await Future.wait([
      for (final part in _parts.values)
        viewer.app.renderableManager.setLayerMask(
          part.asset.entity,
          255,
          visible ? 1 : 0,
        ),
    ]);
    _visible = visible;
  }

  Future<void> dispose() async {
    for (final part in _parts.values) {
      await viewer.destroyAsset(part.asset);
    }
    _parts.clear();
    for (final material in _materials.values) {
      await viewer.destroyAsset(material.asset);
    }
    _materials.clear();
  }
}

class _MaterialOwner {
  _MaterialOwner(this.asset, this.instance);
  final ThermionAsset asset;
  final MaterialInstance instance;
}

class _Part {
  _Part(
    this.asset,
    this.vertices,
    this.previous,
    this.materialKey,
    this.shadows,
  );
  final ThermionAsset asset;
  final VertexBuffer vertices;
  GltfPrimitive previous;
  final String materialKey;
  bool shadows;
}
