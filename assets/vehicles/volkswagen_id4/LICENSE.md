# Volkswagen ID.4 vehicle model

- Original model: "Volkswagen ID.4 Pro (2025)" by geyges
  (https://sketchfab.com/geyges),
  https://sketchfab.com/3d-models/volkswagen-id4-pro-2025-20d27c97c31043e8a3d1baa279597253
- Original license: Sketchfab Standard License (https://sketchfab.com/licenses).
  This is not an open-source license. Check that this redistribution is allowed
  before publishing builds or repositories that contain this file.
- Source of this copy: carrot-ha `vehicle.glb`
  (https://github.com/helico717/carrot-ha), as embedded in the MyID4 app
  (`app/src/main/assets/vehicle3d/vehicle-model.js`).
- KovaLink conversion (`tool/vehicle_packs/convert_id4.mjs`): interior,
  brakes, door/tailgate mechanisms, animations and transparent lamp covers
  removed; meshopt/quantization decoded; WebP base
  color textures converted to PNG (max 512 px), other texture maps dropped;
  geometry simplified to about 18.3k triangles; re-oriented to
  RH_Y_UP_Z_FORWARD with the origin at the rear axle on the ground; materials
  renamed to KovaLink roles (KL_BodyPaint, KL_Glass, KL_Tail, KL_Brake, ...).
- Manufacturer marks removed: the front and rear VW emblems, the rear "ID.4"
  lettering and both licence plate holder marks are deleted from the geometry
  (the front emblem opening is closed with a plain dark panel); the wheel
  centre cap is painted plain dark and the tyre sidewall lettering is
  repainted in the wheel and tyre textures.
