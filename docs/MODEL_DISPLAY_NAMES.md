# Gateway model display names

KovaLink consumes the additive model-name contract documented by kovapilot
`9083f3907` in `docs/kovapilot/KOVALINK_GATEWAY.md`.

- Vehicle-info model rows retain their technical `name` and state. A nonempty
  `displayName` is prepended only for `nameStatus: verified`, fresh modelV2,
  consistent running-slot evidence, and a loaded/running model with a technical
  identity. Filenames, settings, provenance titles and model IDs never generate
  human names. Unknown/legacy labels stay absent.
- The running summary label must agree with the eligible active slot. Unknown
  labels can retain valid provenance for an unmapped hash. Bounded plain-text
  provenance (including full loaded/source hashes and evidence) is expandable
  in the existing vehicle/model details sheet; links are not executed.
- The existing support cache stores accepted labels and provenance with the
  original observation timestamp. Details remain explicitly historical even
  while connected. Cache format versions and legacy records remain readable.
- Telemetry `drivingModel` is a per-frame observation, separately stored in
  `RoadScene`, and survives display-geometry copies. Missing, null, malformed,
  unknown or non-running metadata never reuses a preceding name. Invalid
  optional metadata does not discard speed or assistance state. The existing
  telemetry watchdog/disconnect resets the complete scene.
- A fresh, connected, non-demo telemetry name appears in the existing park
  vehicle/model information area. It is never populated from the support cache.
  No new driving-HUD overlay or control behavior is added.

Validation: `test/model_display_name_test.dart` and existing vehicle-info,
cache/transport and telemetry suites. Synthetic server fixtures are recorded
under `test/fixtures/model_names_server/`; they are not vehicle observations.

Release 1.0.32 integration preserves the current Material/InkWell card, live
feature details and all model-selector navigation/history/warning behavior.
The runtime name also requires telemetryUnavailable to be false. Tests use
synthetic verified Fairy Tale Model and Cheddar Model labels without changing
legacy filename@hash identities; offroad empty names remain normal.
