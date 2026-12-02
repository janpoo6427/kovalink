# Backend b83fa18e2 captures

Source: /home/ec2-user/kova/reports/modelsel_fix_1202/examples.json and examples.py, copied byte-for-byte.
Backend commit: b83fa18e2fea85e247a1d510ea6316026b766b38 (backend RESULT.md sections 5/6).
Producer: ModelService using fake Rig and FakeServer; not vehicle evidence. examples.py preserved for provenance only; no backend executed or modified by this app increment.
Examples are partial document projections, NOT complete HTTP GET captures. Tests insert the actual model/actions/apply projections into the previously captured fd4615f7 offroad envelope, explicitly composed in exampleState().
Only frame_drop history, never-failed, owner/nonowner, egpu-unseen, reselection and trial-reset are captured here. Null load failure, seven-count/five-record, old-history empty-record, malformed, missing-warning, paid-network combinations and legacy scenarios are explicitly synthetic derivatives in tests, not claimed as backend captures.
examples.json SHA-256: 0ce231b128e979cd0a7361ae64740b6a82c1bffc91b4933870fd72975730430f
