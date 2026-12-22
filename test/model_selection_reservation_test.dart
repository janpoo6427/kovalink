import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/model_selection/models.dart";
import "package:kovalink/src/model_selection/screen.dart";
import "model_selection_test.dart" as support;

Map<String, dynamic> reservation({
  String phase = "queued",
  bool schedule = true,
  String verdict = "none",
}) {
  final raw = support.state(verdict: verdict);
  raw["device"] = {"parked": true, "offroad": false};
  raw["job"] = {
    "jobId": "job",
    "modelId": "candidate",
    "phase": phase,
    "scheduleOnComplete": schedule,
    "receivedBytes": 0,
    "totalBytes": 100,
    "progressKnown": true,
    if (phase == "paused") "pause": {"reason": "onroad", "autoResume": true},
  };
  return raw;
}

void main() {
  for (final state in ['loading', 'trial', 'reverting']) {
    test('stopped download still waits during $state', () {
      final raw = reservation(phase: 'paused');
      raw['apply']['state'] = state;
      final snapshot = ModelSnapshot(raw);
      expect(snapshot.reservationText, contains('새 모델 검사 중'));
      expect(
        snapshot.reservationText,
        isNot(contains('정차하고 주행보조를 해제하면 자동 재개')),
      );
      expect(snapshot.applicationVerdictText, isNot('적용됨'));
    });
  }
  test('download on stop and deferred swap are separate', () {
    final snapshot = ModelSnapshot(reservation(phase: 'downloading'));
    expect(snapshot.reservationText, contains('다운로드 중 · 출발하면 일시정지'));
    expect(snapshot.reservationText, contains('시동을 껐다 켜면 적용'));
    expect(snapshot.applicationVerdictText, isNot('적용됨'));
  });

  for (final phase in ["queued", "paused", "downloading", "verifying"]) {
    test("scheduled $phase before next is reserved, not applied", () {
      final s = ModelSnapshot(reservation(phase: phase));
      expect(s.next, isNull);
      expect(s.reservationText, contains("Candidate · 예약됨"));
      expect(s.reservationText, contains("시동을 껐다 켜면 적용"));
      expect(s.applicationVerdictText, "예약됨 · 아직 적용 완료 아님");
      if (phase == "paused") {
        expect(s.reservationText, contains("완전히 정차하고 주행보조를 해제하면 자동 재개"));
      }
    });
  }

  for (final phase in [
    "queued",
    "paused",
    "downloading",
    "verifying",
    "downloaded",
  ]) {
    test("download-only $phase does not manufacture reservation", () {
      final s = ModelSnapshot(reservation(phase: phase, schedule: false));
      expect(s.reservationText, "예약 없음");
      expect(s.applicationVerdictText, "예약 없음");
      expect(phaseText(phase), isNot(contains("예약됨")));
    });
  }

  for (final phase in [
    "cancelled",
    "failed",
    "downloaded",
    "pending_apply",
    "future",
  ]) {
    test("job $phase alone is not proof of outstanding reservation", () {
      final s = ModelSnapshot(reservation(phase: phase));
      expect(s.reservationText, "예약 없음");
      expect(s.applicationVerdictText, "예약 없음");
    });
  }

  test(
    "stored selection with no job is reserved and old current stays separate",
    () {
      final raw = support.state(verdict: "pending");
      raw["next"] = {
        "modelId": "candidate",
        "kind": "switch",
        "appliesAt": "next_ignition",
      };
      final s = ModelSnapshot(raw);
      expect(s.current["displayName"], "Current");
      expect(s.reservationText, "Candidate · 예약됨 · 다음 시동 적용 대기");
      expect(s.applicationVerdictText, isNot("적용됨"));
    },
  );

  test(
    "cancelled download does not erase independently existing reservation",
    () {
      final raw = reservation(phase: "cancelled", verdict: "pending");
      raw["next"] = {"modelId": "candidate", "kind": "switch"};
      final s = ModelSnapshot(raw);
      expect(s.reservationText, contains("예약됨"));
      expect(phaseText(s.job!["phase"]), "다운로드 취소");
    },
  );

  for (final state in ["loading", "trial"]) {
    test(
      "$state remains reserved with phase detail despite verified running",
      () {
        final raw = support.state(verdict: "pending_confirm");
        raw["apply"] = {
          "modelId": "candidate",
          "state": state,
          "verdict": "pending_confirm",
        };
        final s = ModelSnapshot(raw);
        expect(s.current["evidence"], "verified");
        expect(s.reservationText, contains("예약됨"));
        expect(
          s.reservationText,
          contains(state == "loading" ? "불러오는 중" : "첫 주행 검사 중"),
        );
        expect(s.applicationVerdictText, contains("아직 적용 완료 아님"));
      },
    );
  }

  for (final verdict in [
    "failed",
    "mismatch",
    "revert_pending_confirm",
    "reverted",
    "revert_failed",
    "unknown",
  ]) {
    test("$verdict retains its distinct verdict instead of reservation", () {
      final raw = support.state(verdict: verdict);
      final s = ModelSnapshot(raw);
      expect(s.reservationText, "예약 없음");
      expect(s.applicationVerdictText, verdictText(verdict));
      expect(s.applicationVerdictText, isNot("적용됨"));
    });
  }

  test(
    "failed verdict and automatic revert are not disguised as successful switch",
    () {
      final raw = reservation(phase: "failed", verdict: "failed");
      raw["next"] = {"modelId": "old", "kind": "revert"};
      final s = ModelSnapshot(raw);
      expect(s.reservationText, contains("이전 모델 복귀 예정"));
      expect(s.reservationText, isNot(contains("예약됨")));
      expect(s.applicationVerdictText, "적용 실패");
    },
  );

  test("old applied verdict is qualified while a new download is reserved", () {
    final s = ModelSnapshot(reservation(verdict: "applied"));
    expect(s.applicationVerdictText, "이전 모델 적용됨 · 새 예약 모델은 아직 적용 완료 아님");
  });

  test("state applied alone never upgrades unconfirmed verdict", () {
    final raw = support.state(verdict: "pending_confirm");
    raw["apply"]["state"] = "applied";
    expect(ModelSnapshot(raw).applicationVerdictText, contains("아직 적용 완료 아님"));
    raw["apply"]["verdict"] = "applied";
    expect(ModelSnapshot(raw).applicationVerdictText, "적용됨");
  });

  for (final phase in ["queued", "paused", "downloading", "verifying"]) {
    testWidgets(
      "screen scheduled $phase shows reservation without applied label",
      (t) async {
        final f = support.Fake()..value = reservation(phase: phase);
        final c = support.controller(f);
        addTearDown(c.dispose);
        await t.pumpWidget(
          MaterialApp(home: ModelSelectionScreen(controller: c)),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        expect(find.textContaining("Candidate · 예약됨"), findsOneWidget);
        expect(find.text("예약됨 · 아직 적용 완료 아님"), findsOneWidget);
        expect(find.text("적용됨"), findsNothing);
        expect(find.text("예약 없음"), findsNothing);
        if (phase == "paused") {
          expect(
            find.textContaining("완전히 정차하고 주행보조를 해제하면 자동 재개"),
            findsOneWidget,
          );
        }
        expect(f.posts, isEmpty);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
