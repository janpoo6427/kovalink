# Lightweight driving renderer — review candidate

Base: bdf7db8. No release, APK installation, vehicle connection or phone testing.

Driving uses the existing Flutter Canvas perspective renderer independently of
quality settings. The native Filament road and native vehicle overlay are not
mounted while the road target is active, including the transition from showroom.
Showroom keeps the existing quality policy and model pack. On target transitions
GPU verification is cleared so a newly mounted surface retains its CPU underlay.

Driving keeps selected model shape at LOD1, dimensions and paint, while nearby
objects use LOD2. Per-mesh intended budgets are 1600/360 triangles. Scenery,
extra vehicle supersampling, smooth normals, horizon reflections, night light
pools and rain overlays are disabled for this driving path. The perspective
camera, lane/path geometry, HUD, object headings and existing telemetry smoothing
remain shared with the original implementation. This is not a new interpolation
engine, an FPS measurement system, or proof that all crash causes are fixed.

The renderer selects at most 16 in-range finite objects, prioritizing the selected
lead, explicit blind-spot objects and then absolute longitudinal distance. This
caps mesh rendering work, not upstream input parsing or sorting complexity.
Vehicle geometry and warnings are presentation-only; no control behavior changes.

Run tests:
- flutter test test/light_road_test.dart
- existing road/world/showroom/object/covered-drive tests
- flutter analyze
- KOVA_SHOT_DIR=<directory> flutter test tool/screenshots/light_road_capture_test.dart

Captures execute KovaLinkHome and the modified production RoadViewScreen under
Flutter headless widget tests with deterministic fixture data. They are actual
widget-rendered images, not phone screenshots, design mockups, or performance
benchmarks. Showroom still uses Filament and its real-device stability remains
unverified. End-to-end native disposal race investigation and actual presented
frame/long-run memory measurements remain necessary before a stability claim.

## Observations

- Same synthetic highway scene at 1080x2400: submitted vehicle triangles
  10947 (original Canvas) vs 3293 (light Canvas). At 412x915 both were 3293;
  do not generalize the reduction to every resolution or translate it into FPS.
- Captures passed at 412x915, 915x412, 320x640, 1200x900 and 640x336.
- Visual review: lane lines, ego/lead/side vehicle and Korean HUD render.
  Portrait navigation card still occludes part of the lead vehicle and its
  distance label. Faint road seams and landscape control shadows remain.
  These are review captures, not a claim that all visual layout issues are fixed.
- New driving-policy tests passed (5), analyzer clean. Full regression result
  is collected separately after updating old GPU-driving test assumptions.

## Final server verification

Full Flutter suite: 1162 passed, 45 skipped, 0 failed (exit 0).
Flutter analyze: no issues found (exit 0). git diff --check: clean.
Old driving-GPU tests were moved to actual Canvas assertions; retained showroom
GPU pause/resume and delayed-fit/stale-metadata protections remain tested.
Logs: /home/ec2-user/kova/reports/checker-light-road-full-final.log and
checker-light-road-analyze-final.log. No APK release or device validation.
