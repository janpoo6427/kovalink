# Vehicle information client — FINAL09:25 (2026-12-01)

Integrated against kovapilot master-jh d8fad444b. Five captured worker Gateway responses
exercise app reception, connection binding, supported-only counting, atomic file cache,
restart and offline detail rendering. Captures use controlled test inputs, not real vehicle
telemetry. Pinned authenticated TLS replay is tested separately. No vehicle validation
or device installation is claimed.

`GET /v1/vehicle-info` reuses the existing settings transport, certificate pin and
authorization. Exact FINAL09:25 response shape (feature `name` is NOT required):

```json
{"schemaVersion":1,"selectedVehicleName":"HYUNDAI IONIQ 9","vehicleSource":"auto_fingerprint","supportedFeatures":[{"id":"cruise.openpilot_longitudinal","state":"supported","reason":null}],"models":{"running":"big","modelV2Fresh":true,"local":{"name":"local-runtime","state":"loaded"},"big":{"name":"big-runtime","state":"running"}}}
```

- `selectedVehicleName` contains server carFingerprint or null. `vehicleSource`
  is `auto_fingerprint`, `last_route`, or `unknown`; public `vehicleSourceLabel`
  provides Korean text. Do not infer a car/VIN from its certificate pin.
- Feature entries retain `supported|unsupported|unknown` and nullable `reason`.
  Only supported entries are in `VehicleSupportSnapshot.features` (and count).
  `fullyKnown` is false for a null list or ANY unknown entry; supported entries
  must still be shown in a partial result. `[]` is a confirmed empty list.
- Missing optional feature names are hydrated by the SAME connection's current
  kova-params `setting(id).title.resolve(defaultLocale: ...)` before persistence.
  No invented feature-id mappings. Unmatched IDs use a human-readable spelling
  (separator/camel-case spacing), without claiming a catalog translation.
  Optional server `name` is accepted for forward compatibility only; its server
  addition remains unconfirmed. Hydrated names are cached for offline display.
- `models.running`: `big|local|none|unknown`; `modelV2Fresh`: boolean.
  Local states: `running|loaded|not_loaded|unknown`.
  Big states: `running|loading|failed|not_detected|not_built|not_loaded|unknown`.
- Running requires fresh=true, top-level running matching the slot, and slot
  state=running. Cross-field conflicts make both runtime slots unknown. Stale
  running becomes unknown and loses its name; selected filenames never fill it.
  A nonconflicting local `loaded` name can remain, explicitly labeled
  `로드됨 · 실행 아님`. Failure/loading/not-detected/not-built remain distinct.
  Offroad `running:none,modelV2Fresh:false,not_loaded` means `미실행`, NOT unknown.
- Unknown/missing/future states fail closed. Runtime normalization is idempotent
  through cache serialization, including stale big + loaded local observations.
  HTTP 200 JSON `null` becomes a valid all-unknown snapshot, clearing earlier
  vehicle/support/runtime data. Unknown field values never revive previous data.
- Only 404/501 select settings-derived legacy support. Auth/network/parse/schema
  errors keep the timestamped prior observation without a fabricated new read.
- One API attempt per HTTP/telemetry connection epoch, not settings polls.
  Reconnect waits for a settings read begun after the connection edge. Pin and
  connection revisions, demo mode and disposal reject late callbacks.
- Public UI access is preserved: `snapshot.vehicleInfo`, `info.localModel.displayText`,
  `info.bigModel.displayText`; `info.vehicleSourceLabel` is added.
- Persisted v1 support cache remains readable without inventing vehicle/models.
  API snapshots write cache v2 retaining all feature states and diagnostics, and
  replace v1 IDs even for unknown API responses. The previous proposed API schema
  was not deployed and is NOT treated as proof of support/running state.
- Sanitization: at most 64 features, 80-character restricted IDs, 160-character
  names, 1024-character reasons; remove control/bidi-control characters. Catalog
  titles are bounded before caching. Only recognized fields persist; no tokens.
  File cache reads and writes are limited to 1 MiB; writes are serialized and atomic.

Contract fixture scenarios: big live/local loaded; local fallback/big failed;
offroad last_route/none/not_loaded; supported/unsupported/unknown count; actual
catalog title hydration + offline reload; missing/future/conflicting/stale runtime;
all diagnostic states; HTTP 200 null clearing; v1 read and API replacement;
reconnect/poll counts; late responses/pin switches/demo/disposal; loopback pinned
TLS routing/authentication. These verify client behavior, not server truthfulness.

## Server integration evidence

`test/fixtures/vehicle_info_server/` contains unchanged worker HTTP JSON captures from
`reports/vehinfo_1201/e2e/` at server d8fad444b. Tests: vehicle_info_server_integration_test.dart
(5 response scenarios through binding/cache/file restart/UI), vehicle_info_server_tls_test.dart
(all 5 through pinned authenticated TLS). These are response replay integration, not a
phone live-connected to a vehicle or a simultaneously running production gateway.

Independent review fixes cover Unicode-heavy cache round-trip, demo-entry/exit stale
responses, and truthful partial-support storage subtitles.

The 5 source captures were compared byte-for-byte with the original worker response
files before landing. Standalone integration: 5/5 passed; pinned TLS replay: 1/1
passed (all five responses); independent-review regression: 9/9 passed, with all
9 failing on the pre-fix implementation. Final whole-app gates are recorded in
`reports/vehicle-info-merged-{analyze,tests,build}.log` on the worker.

This change does not bump the app version or publish a new APK Release. The build
is a verification artifact; source landing and distributed-app availability are
separate. No safety/CAN/driving-control or original telemetry fields are changed.
