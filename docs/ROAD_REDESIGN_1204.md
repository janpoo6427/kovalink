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
