"""kova_modelsel_fix_1202: real GET /v1/models documents from ModelService (fake rig of the tests, no network, no comma).
Prints the per-model fields the app must read: failure history + warning, egpu_not_seen before egpuSeen, reader without owner."""
import json
import sys
import tempfile
from pathlib import Path

from openpilot.kovapilot.tests.test_model_download import FakeServer
from openpilot.kovapilot.tests.test_model_service import TEST_ID, Rig, _choose, _model, _seen_egpu

out = {}
server = FakeServer()
try:
  # 1. before egpuSeen (metered too)
  with tempfile.TemporaryDirectory() as d:
    rig = Rig(Path(d), server.url)
    svc = rig.service()
    rig.device["networkMetered"] = True
    doc = svc.document(True)
    out["1_before_egpuSeen_owner"] = {"hardware": doc["hardware"], "model": _model(doc, TEST_ID)}
    out["1b_request_before_egpuSeen"] = dict(zip(("status", "body"), _choose(svc, allowMetered=True)))
  # 2. failed once (frame_drop), reverted, offered again with the warning; 3. reader without owner authority
  with tempfile.TemporaryDirectory() as d:
    rig = Rig(Path(d), server.url)
    svc = rig.service()
    _seen_egpu(rig, svc)
    assert _choose(svc)[0] == 202
    svc.download_once()
    rig.park(svc)
    rig.ignition(svc)
    rig.drive(svc, 60, drop_every=50)
    doc = svc.document(True)
    out["2a_just_failed_owner"] = {"apply": doc["apply"], "next": doc["next"], "model": _model(doc, TEST_ID)}
    rig.park(svc)
    rig.ignition(svc)
    rig.drive(svc, 2)
    doc = svc.document(True)
    out["2b_after_revert_owner"] = {"apply": {k: doc["apply"][k] for k in ("state", "verdict")}, "model": _model(doc, TEST_ID)}
    reader = svc.document(False)
    out["3_reader_not_owner"] = {"revision_owner": doc["revision"], "revision_reader": reader["revision"],
                                 "actions": reader["actions"], "model": _model(reader, TEST_ID),
                                 "fairy": {k: _model(reader, "fairy-tale-e62c2ae9")[k] for k in ("selectable", "unselectableReasons", "request")}}
    status, body = _choose(svc)
    out["2c_choose_again_owner"] = {"status": status, "body": body}
    rig.park(svc)
    rig.ignition(svc)
    rig.drive(svc, 1)
    out["2d_checked_again_from_start"] = {"apply": svc.document(True)["apply"]}
finally:
  server.close()
json.dump(out, sys.stdout, ensure_ascii=False, indent=1)
print()
