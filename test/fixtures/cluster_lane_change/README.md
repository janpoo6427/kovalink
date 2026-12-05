# Producer fixture provenance

- Producer kovapilot master-jh: `3951f503bd1f8b6265ecd4b0719bcf356dca3890`
- opendbc: `0b996e2b4eed85e5dd6524bbb3964c6bae3629ac`
- Producer owner handoff: Discord channel `1574673264288993280`, message `1578692877524009132` (2026-12-05 17:41 KST). Additional attachments: `1578692881487757392` (right), `1578692892896133120` (absent).
- Source bytes copied unchanged from worker `/home/ec2-user/kova/tmp/lcdisplay_1205/fixtures/`. The staged left attachment's hash equals the source file. CDN downloads returned HTTP 403; the right/absent originals were therefore taken directly from the preserved producer output directory (not reconstructed from message text).
- Generation script inspected read-only: `/home/ec2-user/kova/tmp/lcdisplay_1205/gen_fixtures_lcd.py`. It calls gateway `road_scene` with controlled test inputs and real cereal carControl/modelV2 messages. These are **producer-function-generated fixtures**, NOT live vehicle recordings, physical-device checks, or a live gateway network connection.
- App tests replay exact file text over a local loopback WebSocket, through GatewayController parsing/smoothing, then check omission, timeout and disconnect. Each original file retains `monotonicTimeNanos=1000000000000`; repeated time is intentional to preserve bytes, not to simulate real-time streaming cadence.
- All fixtures contain empty `plannedPath` and `laneLines`. They must produce no lane-floor mesh. Existing synthetic geometry/capture tests separately verify where/color the lane floors render; do not call those geometry-augmented producer evidence.

## SHA-256 (unchanged bytes)
- left_lane_change.json (751 B): `7f1dea2e38955dade84cb6f74c47c8d7964d81de4be54c4a2f2ec0b71a0b4ca0`
- right_arrow_only.json (749 B): `19b8d209432aa95a1987b51d9de90ce2288a5c1d53cdafacaf3bea84653e4b45`
- no_field.json (546 B): `7c6bc602ed49366912ad690b048cd8eb18f883fca3d97011e949d7a36b6af944`

## Contract
Top-level `clusterLaneChange`: leftArrow/rightArrow/leftTargetLane/rightTargetLane/leftAvailable/rightAvailable, all bool in current producer. Target = selected laneChangeStarting; Available = latActive AND existing HUD availability, not an independently guaranteed safe gap. False mixes ineligible and blocked conditions, so no obstacle cause is inferred. Existing raw blinkers continue to drive arrows.

Pinned producer source checked using git show: `openpilot/kovapilot/gateway/navigation_status.py` (`cluster_lane_change_fields`) and `openpilot/kovapilot/gateway/telemetry.py` (`road_scene`, `CAR_CONTROL_FRESH_NS=500000000`, valid/alive check). Pinned `openpilot/kovapilot/gateway/app.py` publish loop confirms WS `/v1/telemetry` interval 0.05s, maximum 20Hz with fresh carState. A stale/invalid/dead carControl omits the key, not null. Fixture `no_field` uses CAR_CONTROL_FRESH_NS+100ms.

No producer branch edits, device access, app version changes or publication in this integration.
