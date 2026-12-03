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
