# Cluster lane-change display contract

Display-only `RoadScene.clusterLaneChange` consumes the producer's top-level object:

```json
{"leftArrow":false,"rightArrow":false,"leftTargetLane":false,"rightTargetLane":false,"leftAvailable":true,"rightAvailable":false}
```

- Arrows are parsed metadata only. Existing `leftBlinker`/`rightBlinker` HUD and vehicle signals are unchanged.
- `leftAvailable`/`rightAvailable` are independent upstream eligibility observations. `true` is not a safe-to-enter guarantee; upstream may not yet have evaluated every adjacent-lane source. `false` does not identify obstacles: MAIN, mode, speed and occupancy can all cause it.
- Each present availability field must be a JSON boolean; malformed present fields neutralize the whole cluster object. Genuinely absent optional keys remain unknown. Four-field producers remain supported for progress. Invalid progress fields or two simultaneous targets neutralize the whole cluster object.
- Target means the confirmed starting phase, not pre/finishing or eligibility. The active target gets stronger translucent green; eligible adjacent floor gets pale green; explicit false and unknown both leave the baseline road untouched, with no added floor. The readable HUD differentiates 가능 / 변경 중 / 미충족 / — and states 안전 보장 아님. Tooltip explains colors and unknown/blocker limitations.
- Producer omits the object when carControl is not valid/alive/fresh (500 ms). Every new frame owns metadata; smoothing geometry never owns it. The existing app telemetry timeout (1 s) and disconnect clear all display truth. No new control/timing behavior is introduced.
- Only an actual adjacent corridor with two usable lane boundaries is shaded: model slots 0/1 left, 2/3 right. Unindexed legacy/demo geometry uses two boundaries on the matching side. No floor is invented from path or blinkers when geometry is missing/ambiguous. Ego floor and boundary colors stay unchanged.
- CPU and GPU share `TargetLaneFloor`. GPU cache key includes metadata and all lane selection inputs. Persistent GPU parts/materials use per-side names and descriptor keys, so state-only changes replace or remove the affected material/part.
- Demo scene's existing scripted lane-change stage explicitly supplies synthetic eligibility/progress. Capture names and headers distinguish synthetic/demo, never live evidence.

## Gates

`test/cluster_lane_change_test.dart`: parser compatibility, independent combinations, malformed sides, progression precedence, coordinate convention, geometry-cache changes, repeated model-frame freshness, live missing/timeout/disconnect.

`test/cluster_lane_change_hud_test.dart`: readable status, caveat and unchanged blinkers at two widths/scales.

`tool/screenshots/cluster_lane_change_capture_test.dart`: real CPU + persistent Filament GPU day/night captures, left/right/independent combos/demo and cleared state on the same renderer; residual-green regression check. Invoke with `KOVA_SHOT_DIR`, installed native library via `KOVA_THERMION_LIB` if required.

Producer-function fixtures from kovapilot `3951f503bd1f8b6265ecd4b0719bcf356dca3890` are preserved byte-for-byte under `test/fixtures/cluster_lane_change/`; see its README for hashes and provenance. `test/cluster_lane_change_producer_test.dart` checks exact files, HUD labels, and local WebSocket transitions/expiry/disconnect. Their lane geometry is empty and is not augmented: this is producer-output/app contract verification, not a live gateway, physical device or vehicle test. Geometric rendering evidence remains separately synthetic. The lane display does not change CAN/control/safety, vendor or any device. Release candidate versioning is separate packaging metadata.

## Producer compatibility

kovapilot `master-jh` commit `3951f503bd1f8b6265ecd4b0719bcf356dca3890` or a later build containing that producer supplies these fields. Older builds without `clusterLaneChange` retain the existing unhighlighted screen. Merely running a branch named master or release does not guarantee this producer is included.

kovapilot master-jh `3951f503b` 이후 해당 producer를 포함한 판에서 표시합니다. 옛 판은 `clusterLaneChange` 키가 없어 기존 화면을 유지합니다.
