# Fresh road Canvas painter

Default bundled-model chase renderer. Production integration reuses existing scene3d warning/director interfaces. Camera/overlay, showroom, custom packs and non-chase retain their original paths.

```dart
CustomPaint(painter: FreshRoadPainter(scene: rawRoadScene, night: night))
```

Pass the original producer RoadScene. Production rendering consumes scene.renderedObjects, display headings and explicit hold deadlines. Raw IDs/positions/speeds and producer continuity remain unchanged. Raw warnings use the existing director policy separately from held display objects. Synthetic styles are a separate preview API, not live classification.

## Geometry and cost

- Meter-space elevated perspective camera, 24m behind ego front bumper / 10m high, 0.28rad downward pitch. Ego occupies x=-4.6..0; object rear is reported distance, rotating about its measured center if heading exists.
- Near-plane segment and polygon clipping precedes perspective divide. Canvas clips to viewport. Objects wholly outside the camera/viewport naturally cannot be seen; no arbitrary object count or range cap.
- Road surface only between observed boundary pair over their overlap, preserving the union of breakpoints. No path extrapolation, steering-derived road, invented scenery, or hidden source smoothing.
- Source polyline batching is exact: each path <=96 segments; every adjacent input pair retained. Test covers 10,003 alternating sharp source points including elevations. Total work necessarily scales with input size; there is no dishonest fixed overall vertex bound that drops valid geometry.
- Planned path is a narrow 1.30m blue plan ribbon, not a drivable-width assertion. Per-source-segment quads, no triangle mesh or per-triangle sorting.
- One stable far-to-near object sort (O(N log N)); each object has fixed bounded face count. Fixed face ordering/backface rejection, no shadow blur, saveLayer, textures or imported assets. Four nested low-alpha contact footprints soften grounding; one viewport distance-fade gradient reduces distant contrast without dropping source geometry.
- Dashed lanes subdivide in 8m periods (3m painted). A source segment over 384m uses a subdued continuous line, preserving its geometry with a documented style LOD instead of unbounded dash work. All normal segments use at most 49 dash fragments. Other lane styles preserve their original centerline; double-solid offsets are +/-0.1m.

## Limits

CPU recording benchmarks are not low-end device raster/FPS certification. Extremely large input lists still cost proportionally to input and object sorting. Convex procedural face ordering is intentionally lightweight; arbitrary cross-heading overlap/interpenetration and unusual dimensions can show ordering imperfections. No occlusion engine or photorealistic materials. Missing sizes use kind-specific nominal dimensions, not inferred subtype. Front/rear lamps currently draw as detail lines independent of face visibility. Malformed/nonmonotonic boundaries are not filled but valid line segments remain visible. No fallback road is manufactured when geometry is absent.

## Checks

`flutter analyze --no-pub lib/src/features/road_view/fresh_road test/fresh_road_painter_test.dart`

`flutter test --no-pub test/fresh_road_painter_test.dart`

Optional `FRESH_INSPECT_OUT=/absolute/path/prefix` produces day/night PNGs from the owned test. Parent replay test handles full independent 300-frame/day+night captures and benchmark.

## Historical design iterations

Camera details below describe earlier iterations. Current production uses a responsive viewport shared by road, warning and ego bounds; FreshProjection is authoritative. Actual home tests cover phone/tablet, scale 1/2, day/night and measured rear ground-contact visibility.

### Reference-led revision (2026-12-11)

Direct visual inspection via gpt-6.2-astra of https://driveteslacanada.ca/wp-content/uploads/2024/10/fsd-1.jpg informed pale ground, quiet monochrome traffic, blue plan ribbon, raised chase viewpoint and lower-center ego. No image assets copied. Passenger shell now has 12-vertex tapered belt/lower rings, tires, inclined glass, roof reflection, body rails, mirrors, hood seams and rear lamps. Dimensions/positions/headings and raw object/flag semantics remain source-driven. HUD is separate. Camera center y changes from .27 to .46 of viewport; physical meter projection and clipping unchanged. This is a design iteration, not Tesla production equivalence or low-end-device performance certification.

Run with supplied worker toolchain: `. /home/ec2-user/kova/toolchain/kl_env.sh` before `flutter test`/`flutter analyze`. `FRESH_DESIGN_OUT=/absolute/still.png flutter test --no-pub test/fresh_road_design_test.dart` captures one 960x640 synthetic day still; design assertions cover pale canvas and lower ego, not aesthetic approval.

Strict first-still vision review did NOT approve commercial equivalence: ego/traffic still appear icon-like, road terminates at first observed boundary (demo starts at ego-front), truck lacks sculpting. Road is deliberately not extended beyond observed source data to cosmetically hide this. Wider shoulders/narrower cabin, separate trunk/hood facets and opaque blue ribbon address part of the critique; final composed review remains necessary. The requested six-style catalog is now implemented separately; raw scene types are never reclassified.

## Shared metric preview geometry (current)

`FreshProjectedAsset(style).paint(canvas, project, body:)` is the common bounded metric geometry for sedan/SUV/truck/motorcycle-with-rider/bus/pedestrian. `FreshPresentationAsset` now uses that same geometry with an explicit catalogue camera; the prior detached illustration implementation has been replaced, not claimed as road integration.

`FreshRoadPainter.syntheticPreview(scene: scene, night: false, styles: {objectListIndex: FreshPresentationStyle.suv})` opts into these styles. Mapping is explicit by current list index, never inferred from raw kind/ID/dimensions. Production constructor is unchanged and defaults to raw-kind rendering. Synthetic geometry scales into reported/nominal object dimensions and uses existing distance, yaw, clipping projection, object sorting, flags and brake/blinker overlays. Scene is immutable. No six-class live classifier is claimed. Preview defaults its ego to the shared sedan geometry; `syntheticEgoStyle: null` retains prior ego.

`test/fresh_projected_preview_test.dart` creates explicitly synthetic positions/dimensions/headings, captures an UNLABELED actual road-camera scene, and verifies all raw source kinds remain unknown before/after preview and production pixels remain identical. `FRESH_PROJECTED_OUT=/absolute/scene.png` selects capture. `test/fresh_presentation_catalog_test.dart` provides labeled synthetic/nonlive evidence with the identical metric geometry via another camera.

Direct 6.2-astra vision compared road scene with real Tesla screen: all six visually identifiable after opaque cargo/cab ordering fix and explicit synthetic bus/motorcycle yaw; sedan/SUV remains the weakest distinction. Weak ground contact and absent adjacent observed lanes remain visual limits. Renderer does not invent road data to address those. Observed surface begins with an 8m opacity ramp; lane/path positions are untouched. These results do not establish Tesla commercial equivalence or low-end FPS.

Shared assets have fixed per-class topology: loops max 16 wheel vertices, 12 shell vertices, 8 bus windows per side; no scene-dependent tessellation, external meshes, textures, offscreen blur or per-triangle sort. Preview assets now use stable per-object mean-camera-depth command ordering; fixed topology keeps command count bounded. This is not a full z-buffer: intersecting/concave objects can still have ordering limits. Catalogue font loading is test-only.

## Four-heading inspection and synthetic API cost

`fresh_heading_cost_test.dart` inspects 0,+90,-90,180 degrees via the actual shared projection. Each cell uses an explicit inspection zoom (not a road-scale evidence claim). Final 6.2-astra review found no clear face bleed/open geometry, cargo/cab occlusion correct at four headings, motorcycle rider contacts saddle, tires attached; SUV roof rails/upright tail and sedan slope remain distinguishable. Profile bus driver glazing is visible but not strongly differentiated from passenger glazing.

Mean-depth sort applies only to each fixed-topology presentation object, not scene triangles. It includes windows/lines/head sphere so surfaces and detail follow the same depth convention. Contact footprints draw first. The supplied project callback is accompanied by actual camera depth in both road and catalog APIs.

Final measured explicit synthetic API: 960x640, six styles plus ego, yaw sweep, 20 warmup + 200 sampled frames per theme: day p50 2.394ms p95 3.829ms mean 2.417ms; night p50 1.523ms p95 2.952ms mean 1.876ms. Worker JIT Canvas recording ONLY, excludes raster/compositor/device FPS. Concurrent regression tests may affect samples. No low-end certification.
