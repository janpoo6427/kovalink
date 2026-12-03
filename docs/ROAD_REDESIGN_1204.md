# Road view visual redesign — draft

Builds on isolated lightweight-renderer commit 5b9bffd; no release or device
installation. This is a real Flutter widget implementation, not a mockup.

- Driving background: continuous neutral field, slate road, low-chroma shoulders,
  teal lead/accent, no pavement seams or rainbow/glow path. Warning path tone and
  semantic yellow/blue lane colors retained. Night scene remains lower luminance.
- HUD: flat instrument grouping, consistent surface/border/radius vocabulary,
  bottom navigation dock in portrait and right route rail in landscape.
- Reported lane guidance is grouped with route details, rather than floating
  under the vehicle. Camera/overlay/showroom exclusions and stale-data states
  retained; camera-fit envelope still derives from the actual scene camera.
- Portrait perspective fit uses 80% focal scale and measured route-dock height
  to reserve a 24px vehicle-envelope gap. Same adjusted camera feeds HUD.
- View-mode toggle sits above portrait dock; connect/settings use flat surfaces.
  Other pages retain their existing GlassNavButton default appearance.

Captures are real KovaLinkHome renders with synthetic data at 412x915, 915x412,
320x640, 1200x900 and 640x336. The capture test asserts the mode button does not
cover the route card. Visual inspection of final portrait/landscape confirms
lead-distance, lead/ego vehicles, lane row and route text are visible in this
fixture. This does not prove all distances/objects/device sizes never overlap.
Remaining design polish: instrument plate whitespace, consistent signal grouping
across orientations, and side-lane visibility behind the landscape route rail.

No FPS, memory or S25 stability claim. No phone/vehicle connection. Showroom GPU
and existing telemetry/control behavior remain outside this visual rewrite.

Final server verification: 1166 passed, 45 skipped, 0 failed; flutter analyze
clean. Logs: /home/ec2-user/kova/reports/checker-road-redesign-full-final.log,
checker-road-redesign-analyze-final.log. Five capture sizes also passed.

## Follow-up layout polish

- Compact instrument whitespace trimmed; signal row and 48px support targets
  no longer collide. Missing-object notice preserved in its own portrait row.
- Short landscape signals relocated above the scene, retaining identical
  stopped/driving positions. Mode key moved off the normal landscape road.
- Chase camera uses measured route/instrument bounds: portrait fits the visible
  horizon-to-ego band, landscape centers the scene between instruments and rail.
  Actual camera still supplies HUD bounds. No vehicle coordinates/data changed.
- Capture coverage expanded to 5 sizes x 3 text scales (1, 1.5, 2). Assertions
  check ego vs cockpit/nav, adjacent fixture vehicle center vs route rail, and
  mode button vs route. This is not proof of all vehicle-envelope visibility.
- Final portrait/normal-landscape capture review found no car/badge/card overlap
  in the fixture. Compact640 still has route cards covering near road surface;
  a closer adjacent vehicle could be obscured. 320px portrait at 2x text has a
  very small scene: preserved text and no overlap do not imply road readability.
  These remain explicit design limitations, not a device-ready guarantee.
- No release, device connection, FPS claim, or crash-resolution claim.

Follow-up verification: full suite 1169 passed, 45 skipped; final camera branch
focused suite 25 passed, 15 capture combinations passed; final analyze clean.
Logs: checker-road-polish-full.log, checker-road-polish-focused.log,
checker-road-polish-capture.log, checker-road-polish-analyze-final.log in
/home/ec2-user/kova/reports/. Full suite preceded the final short-landscape
left-bound refinement; focused suite and capture matrix cover that refinement.

## Compact viewport continuation

The 320px/2x cockpit cannot safely be compacted further: actual Korean support
text requires 177–256px plus 196px minimum signal width, exceeding the 288px
inner width; its 48px support target and text scaler are preserved. Regression
coverage now includes engaged/standby/preparing/unknown/stale support states.

Short portrait uses a lower, re-positioned perspective camera instead of scaling
the tall scene to thumbnail size. World coordinates, vehicle dimensions and
reported objects remain unchanged. Large-font ego projected width is asserted
at least28px. Visual review confirms the lead is separate but still very small;
this is improved visibility, NOT a claim of satisfactory driving readability.

Landscape framing additionally fits reported nearby vehicle lateral envelopes
within the instrument/navigation corridor. No object is removed or invented.
This may change zoom when nearby objects change; temporal smoothness, curves,
roll, arbitrary models and real-device behavior are not yet established.

Capture matrix:5 sizes x3 text scales x2 adjacent distances (10m and1m),30 passed.
Vehicle corner assertions cover nav/cockpit exclusion in these fixtures only.
Shoulder/background geometry may still extend beneath panels; all-road-polygon
visibility is not claimed. Captures remain synthetic, not device screenshots.

Verification: full suite1170 passed/45 skipped; final portrait camera adjustment
then passed30 captures and25 targeted regression tests; final analyze clean.
Full suite started before the final portrait eye-height adjustment. Logs are
checker-road-compact-{full,capture,focused,analyze-final}.log under reports.
No deployment/device access. Saved as a design-development increment.

## Release hardening (1.0.37 candidate)

Independent review found the prior screenshot corner checks used a centered
object-distance convention rather than the renderer rear anchor/yaw/roll. Those
checks alone were insufficient evidence for full rendered-envelope clearance.
Release validation replaces these assumptions with renderer-aligned bounds.

Obsolete saved native-overlay flags no longer disable Canvas lane guidance or
camera fit. Camera notices reuse measured navigation layout. No-navigation
stopped-D mode controls move away from missing-object/status text. Landscape
fit holds the widest required view until layout/model/mode reset, preventing
object dropout/reappearance from repeatedly zooming in and out; widening stays
immediate to avoid temporarily clipping a known nearby object. A small lead
selection bracket improves identification without changing world dimensions.

Settings: removed ineffective scenery/native-overlay toggles, retained legacy
JSON values for migration compatibility, renamed quality to showroom quality.
The last settings tab persists by enum name across closing/reopening and app
restart. Explicit named routes override and update the remembered tab; missing,
invalid and legacy values default to app. Existing endpoint migrations retained.
Settings-specific57 tests passed before integrated release verification.

Final visual review of narrow portrait/large font and landscape found no major
vehicle/card collision; narrow portrait distance badge remains close to the
header and lead remains small. Brackets identify the reported lead without
altering physical dimensions. On-road legibility and S25 crash/FPS unverified.

Integrated1.0.37 verification:1187 passed,45 skipped,0 failed; analyzer clean.
Thirty synthetic capture combinations passed renderer-aligned bounds checks.
APK build/signature/download checks recorded separately with release artifact.
