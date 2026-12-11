# Fresh road Canvas painter

Production fixed-rear road renderer for every selected model. Existing warning/director and mesh-only interfaces are shared; no old road/background is invoked. Camera video/calibrated overlay and parked showroom are separate parent-owned surfaces. Historical sections below describe superseded routing before the all-model migration.

```dart
CustomPaint(painter: FreshRoadPainter(scene: rawRoadScene, night: night))
```

Pass the original producer RoadScene. Production rendering consumes scene.renderedObjects, display headings and explicit hold deadlines. Raw IDs/positions/speeds and producer continuity remain unchanged. Raw warnings use the existing director policy separately from held display objects. Synthetic styles are a separate preview API, not live classification.

## Geometry and cost

- Meter-space elevated perspective camera, 16m behind ego front bumper / 10m high, 0.28rad downward pitch. Ego occupies x=-4.6..0; object rear is reported distance, rotating about its measured center if heading exists.
- Near-plane segment and polygon clipping precedes perspective divide. Canvas clips to viewport. Objects wholly outside the camera/viewport naturally cannot be seen; no arbitrary object count or range cap.
- Road surface only between observed boundary pair over their overlap, preserving the union of breakpoints. No path extrapolation, steering-derived road, invented scenery, or hidden source smoothing.
- Source polyline batching is exact: each path <=96 segments; every adjacent input pair retained. Test covers 10,003 alternating sharp source points including elevations. Total work necessarily scales with input size; there is no dishonest fixed overall vertex bound that drops valid geometry.
- Planned path is a narrow 1.30m blue plan ribbon, not a drivable-width assertion. Per-source-segment quads, no triangle mesh or per-triangle sorting.
- One stable far-to-near object sort (O(N log N)); each object has fixed bounded face count. Shared fixed-topology assets use per-object mean-camera-depth command ordering; no per-triangle sort, textures or imported assets. Four nested low-alpha contact footprints soften grounding; one viewport distance-fade gradient reduces distant contrast without dropping source geometry.
- Dashed lanes subdivide in 8m periods (3m painted). A source segment over 384m uses a subdued continuous line, preserving its geometry with a documented style LOD instead of unbounded dash work. All normal segments use at most 49 dash fragments. Other lane styles preserve their original centerline; double-solid offsets are +/-0.1m.

## Limits

CPU recording benchmarks are not low-end device raster/FPS certification. Extremely large input lists still cost proportionally to input and object sorting. Convex procedural face ordering is intentionally lightweight; arbitrary cross-heading overlap/interpenetration and unusual dimensions can show ordering imperfections. No occlusion engine or photorealistic materials. Missing sizes use kind-specific nominal dimensions, not inferred subtype. Front/rear lamps currently draw as detail lines independent of face visibility. Malformed/nonmonotonic boundaries are not filled but valid line segments remain visible. No fallback road is manufactured when geometry is absent.

## Checks

`flutter analyze --no-pub lib/src/features/road_view/fresh_road test/fresh_road_painter_test.dart`

`flutter test --no-pub test/fresh_road_painter_test.dart`

Optional `FRESH_INSPECT_OUT=/absolute/path/prefix` produces day/night PNGs from the owned test. Parent replay test handles full independent 300-frame/day+night captures and benchmark.

## Historical design iterations

Camera details below describe earlier iterations. Current production uses a responsive viewport shared by road, warning and ego bounds; FreshProjection is authoritative. Actual home tests cover phone/tablet, scale 1/2, day/night and continuous measured rear projection, including natural offscreen crossings.

### Reference-led revision (2026-12-11)

Direct visual inspection via gpt-6.2-astra of https://driveteslacanada.ca/wp-content/uploads/2024/10/fsd-1.jpg informed pale ground, quiet monochrome traffic, blue plan ribbon, raised chase viewpoint and lower-center ego. No image assets copied. Passenger shell now has 12-vertex tapered belt/lower rings, tires, inclined glass, roof reflection, body rails, mirrors, hood seams and rear lamps. Dimensions/positions/headings and raw object/flag semantics remain source-driven. HUD is separate. Camera center y changes from .27 to .46 of viewport; physical meter projection and clipping unchanged. This is a design iteration, not Tesla production equivalence or low-end-device performance certification.

Run with supplied worker toolchain: `. /home/ec2-user/kova/toolchain/kl_env.sh` before `flutter test`/`flutter analyze`. `FRESH_DESIGN_OUT=/absolute/still.png flutter test --no-pub test/fresh_road_design_test.dart` captures one 960x640 synthetic day still; design assertions cover pale canvas and lower ego, not aesthetic approval.

Strict first-still vision review did NOT approve commercial equivalence: ego/traffic still appear icon-like, road terminates at first observed boundary (demo starts at ego-front), truck lacks sculpting. Road is deliberately not extended beyond observed source data to cosmetically hide this. Wider shoulders/narrower cabin, separate trunk/hood facets and opaque blue ribbon address part of the critique; final composed review remains necessary. The requested six-style catalog is now implemented separately; raw scene types are never reclassified.

## Shared metric preview geometry (current)

`FreshProjectedAsset(style).paint(canvas, project, body:)` is the common bounded metric geometry for sedan/SUV/truck/motorcycle-with-rider/bus/pedestrian. `FreshPresentationAsset` now uses that same geometry with an explicit catalogue camera; the prior detached illustration implementation has been replaced, not claimed as road integration.

`FreshRoadPainter.syntheticPreview(scene: scene, night: false, styles: {objectListIndex: FreshPresentationStyle.suv})` opts into these styles. Mapping is explicit by current list index, never inferred from raw kind/ID/dimensions. Production now uses this exact shared geometry for raw vehicle (neutral car), truck and pedestrian kinds, and for ego. Cyclist remains bicycle; unknown remains an uncertainty box. No SUV/bus/motorcycle subclass is inferred from ID/index/dimensions. Synthetic geometry scales into reported/nominal object dimensions and uses existing distance, yaw, clipping projection, object sorting, flags and brake/blinker overlays. Scene is immutable. No six-class live classifier is claimed. Both live and preview default ego to the shared sedan geometry; `syntheticEgoStyle: null` retains prior ego.

`test/fresh_projected_preview_test.dart` creates explicitly synthetic positions/dimensions/headings, captures an UNLABELED actual road-camera scene, and verifies all raw source kinds remain unknown before/after preview and production pixels remain identical. `FRESH_PROJECTED_OUT=/absolute/scene.png` selects capture. `test/fresh_presentation_catalog_test.dart` provides labeled synthetic/nonlive evidence with the identical metric geometry via another camera.

Direct 6.2-astra vision compared road scene with real Tesla screen: all six visually identifiable after opaque cargo/cab ordering fix and explicit synthetic bus/motorcycle yaw; sedan/SUV remains the weakest distinction. Weak ground contact and absent adjacent observed lanes remain visual limits. Renderer does not invent road data to address those. Observed surface begins with an 8m opacity ramp; lane/path positions are untouched. These results do not establish Tesla commercial equivalence or low-end FPS.

Shared assets have fixed per-class topology: loops max 16 wheel vertices, 12 shell vertices, 8 bus windows per side; no scene-dependent tessellation, external meshes, textures, offscreen blur or per-triangle sort. Preview assets now use stable per-object mean-camera-depth command ordering; fixed topology keeps command count bounded. This is not a full z-buffer: intersecting/concave objects can still have ordering limits. Catalogue font loading is test-only.

## Four-heading inspection and synthetic API cost

`fresh_heading_cost_test.dart` inspects 0,+90,-90,180 degrees via the actual shared projection. Each cell uses an explicit inspection zoom (not a road-scale evidence claim). Final 6.2-astra review found no clear face bleed/open geometry, cargo/cab occlusion correct at four headings, motorcycle rider contacts saddle, tires attached; SUV roof rails/upright tail and sedan slope remain distinguishable. Profile bus driver glazing is visible but not strongly differentiated from passenger glazing.

Mean-depth sort applies only to each fixed-topology presentation object, not scene triangles. It includes windows/lines/head sphere so surfaces and detail follow the same depth convention. Contact footprints draw first. The supplied project callback is accompanied by actual camera depth in both road and catalog APIs.

Final measured explicit synthetic API: 960x640, six styles plus ego, yaw sweep, 20 warmup + 200 sampled frames per theme: day p50 2.394ms p95 3.829ms mean 2.417ms; night p50 1.523ms p95 2.952ms mean 1.876ms. Worker JIT Canvas recording ONLY, excludes raster/compositor/device FPS. Concurrent regression tests may affect samples. No low-end certification.

## Approved-view production parity correction

The full-width chase camera and minimal live HUD replace the former small right-side viewport/dense instrument bank only when the fresh renderer is eligible. Default and persisted bundled/chase settings share this path. Camera, native overlay, custom model, driver and showroom branches remain unchanged. The shell still owns controls and safe-area clearance; therefore a 960x640 whole-app capture has a shorter road viewport than the 960x640 design-only reference. No tracked positions or dimensions are moved to compensate. Rear vehicles can naturally be larger than ego and cross the screen edge because they are nearer the camera.

Live road geometry remains authoritative: reported extra lanes, lane colors, planned path, lead distance, BSM and lane navigation are not removed to imitate the sparse synthetic image. The fresh distance badge uses the same lead/tone policy with compact typography; night navigation applies a luminance transform only within the fresh HUD subtree. Synthetic SUV/bus/motorcycle appearances do not represent live classification support.

`FRESH_PARITY_SHOTS=1 KOVA_SHOT_DIR=build/approved-parity flutter test --no-pub test/fresh_approved_parity_test.dart` generates 80 paired PNGs: 960x640, 412x915, 915x412, 320x640, 640x336; day/night; text scale 1/2; quiet/navigation. Each pair uses the exact same frozen Gateway-produced RoadScene (static demo-mode controller for screenshot lifetime; live-WebSocket tests cover watchdog expiry) in FreshRoadFrame and actual KovaLinkHome after persisted AppSettings loading. Reference only maps explicit known fixture kinds to corresponding assets; actual painter has no synthetic styles. Separate real-Gateway tests retain freshness/hold/continuity coverage.

Final original-PNG calibration restores focal=min(width*.92,height*1.05), rear anchor .953H. Exact original six-demo reference taillights x440..518/y583..586 match approved x440..518/y584..586. Actual Home x444..515/y532..534 matches 584/640 shell viewport scaling. Fresh narrow navigation bounds its UI above lead/ego, pins maneuver and lanes on overflow and retains all detail in an explicitly indicated scroll area; no object coordinates are changed. test/fresh_original_and_long_nav_test.dart covers exact original scene and populated Korean navigation at320x640 night textscale2/3 including scroll access.


## Selected vehicle meshes (2026-12-11)

Pass `egoModel: VehicleModelLoadResult` to `FreshRoadPainter`,
`FreshWarningPainter` and `FreshLiveAdapter.egoBounds` together. All three use
`FreshEgoModel` dimensions and the same fixed FreshProjection. The trusted
bundled basic asset retains the approved 4.6×1.85×1.45 procedural ego exactly,
before and after asynchronous loading. An uploaded pack sharing its manifest ID
is NOT treated as the bundled default: its file URI and real mesh are respected.

Other selections render their actual loader LOD0 geometry (loader budget 20,000
triangles) using existing VehicleMeshPainter materials, baked vertex textures,
lighting, culling and decal depth ordering, but never RoadWorldPainter or old
road geometry. Null mesh follows the existing loader contract (built-in SUV
with selected profile); loader warnings remain untouched for UI display.
The front bumper stays at x=0, rear at minus selected length. Object/ego ordering
uses selected center depth, BSM anchors use selected body dimensions, navigation
bounds conservatively include actual mesh extents such as mirrors.

A four-entry LRU Picture cache keys mesh identity, profile, viewport/size,
night and brake/blink state. Repeated telemetry frames replay one cached picture,
rather than transforming and sorting a mesh each frame. Evicted pictures are
disposed. Supersampling/shadow are disabled; uploaded texture/material colors
are preserved. Cold model/lamp/size changes still incur the existing full mesh
renderer cost and triangle/decal painter-order limitations. Very long/tall
valid uploads may naturally cross the fixed camera viewport; geometry is not
artificially shrunk or moved. No low-end-device FPS claim is made.

`FRESH_VEHICLE_OUT=build/fresh-vehicle-evidence flutter test --no-pub test/fresh_vehicle_model_test.dart`
checks real bundled sedan/toy GLBs and an actual file:// custom GLB round-trip,
rear orientation, all-vertex projected containment, exact basic pixel parity,
loader failure behavior, cache bounds and absence of old-road constructors.
Day/night captures directly inspected: silhouettes/materials retained and no
old scenery; small localized sedan dark triangle remains asset/painter detail
of uncertain cause, no severe face bleed observed. Tests do not certify full
vehicle UI or actual uploaded user packs beyond the loader contract.
