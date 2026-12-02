# KovaLink model selection (API draft v3)

User approval 2026-12-02 18:41: develop + worker tests, recommended eight choices; keep successfully applied model until explicit driver change. No device deployment.

Settings > kovapilot > version card memory-icon action (tooltip 주행 모델 목록·다운로드) opens the gateway-session-scoped page. All initial reads, refreshes, app resume and polling are GET-only. Device owns selected model and persistence; the app never POSTs to initialize or repair `current.state=none`. Existing vehicle-info API remains unchanged. Current, previous, next, download phase, apply verdict and fallback are shown separately. No client-side hash-success inference.

A driver confirms each mutation. Server allowed flags gate buttons; unknown responses disable writes. Stored files respect `schedule:false`; later schedule gets a new UUID. Timeout retries retain the exact ID/body while this page/controller lives. 409 refreshes GET only and requires a new explicit action. Closing the page does not replay a write; reopening queries state. Download cancel and unschedule are separate. Revert unschedule is guarded even if malformed server flags say allowed. Integrity failures use a fresh request, never `/retry`.

No direct URL downloader, no model file handling, no reboot operation. Authenticated transport is obtained from the same pinned GatewaySession as settings. Missing session has no insecure fallback. Unknown sizes render indeterminate progress; only unixSynced timestamps are shown. Paused is not failed. Unknown verdict is not success.

Contract question for server owner: `metered_network` currently sets selectable/request.allowed=false, but allowMetered=true can override it in the draft. This app follows request.allowed and never bypasses a false flag. A metered-only consent capability needs an explicit server contract before enabling that button. Unmetered operation is supported; no silently granted metered permission.

Limits: API contract fixtures/mocked transport tests are not backend/device verification. Current baseline 1489f198 does not include earlier isolated model-name commit c0504b9; this page independently reads new /v1/models names, and does not merge unrelated prior work. No APK/release/version bump/push. Backend persistence, actual model switching and rollback remain server-owned verification.
