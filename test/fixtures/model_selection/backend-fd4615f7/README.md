# Backend fd4615f7 contract captures

Captured from kovapilot **fd4615f7d307a7ceee03b14b8277350459487440** actual `gateway/models_api.py` aiohttp routes and `models/model_service.py` serializers, with upstream fake Rig/catalog/params/clock/modeld records/frame inputs. Each JSON contains HTTP status, actual response body, path and request (null = GET).

25 captures: 9 status GETs, 2 job GETs, 14 mutations. This is **not a real-device integration fixture**. Route authorization was replaced with a test-header decision; full gateway auth/TLS was not run. No service/downloader threads or downloads; stored state used locally generated upstream test BLOB after SHA validation. Slow-frame failure came from the actual Judge with 32 synthetic seconds of frames. The test model replaces Light speed 2 in the upstream fake catalog.

Source extraction/hash manifest, generator and logs are retained on the worker:
`/home/ec2-user/kova/reports/checker-modelsel-ui-1202/backend-contract/`

`model_selection_backend_contract_test.dart` exercises these captured responses through real Dart parser/client/controller/UI. Tests with manually overridden error bodies are explicitly synthetic malformed-input regressions, not additional captured server responses. The reader-not-owner capability inconsistency remains a backend characterization: POST is denied, while model request flags are still offered. The app must not infer authority from disabled unrelated actions.
