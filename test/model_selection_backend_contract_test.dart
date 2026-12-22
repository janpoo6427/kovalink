import "dart:convert";
import "dart:io";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/kova_params/kova_params_client.dart";
import "package:kovalink/src/model_selection/client.dart";
import "package:kovalink/src/model_selection/controller.dart";
import "package:kovalink/src/model_selection/models.dart";
import "package:kovalink/src/model_selection/screen.dart";

const fixtureRoot = "test/fixtures/model_selection/backend-fd4615f7";
Map<String, dynamic> fixture(String name) =>
    jsonDecode(File("$fixtureRoot/$name.json").readAsStringSync())
        as Map<String, dynamic>;
Map<String, dynamic> body(String name) => object(fixture(name)["body"]);

class CapturedTransport extends KovaParamsTransport {
  CapturedTransport(this.getName, {this.postName = "metered-accepted"});
  String getName, postName;
  KovaHttpResponse? overrideResponse;
  final posts = <Map<String, dynamic>>[];
  KovaHttpResponse response(String name) {
    if (overrideResponse != null) return overrideResponse!;
    final r = fixture(name);
    return KovaHttpResponse(r["status"] as int, jsonEncode(r["body"]));
  }

  @override
  Future<KovaHttpResponse> get(Uri uri, Duration timeout) async =>
      response(getName);
  @override
  Future<KovaHttpResponse> postJson(
    Uri uri,
    String data,
    Duration timeout,
  ) async {
    posts.add(jsonDecode(data) as Map<String, dynamic>);
    return response(postName);
  }

  @override
  void close() {}
}

ModelsClient client(CapturedTransport t) =>
    ModelsClient("http://127.0.0.1:8082", t);
void main() {
  test(
    "nested error reason retained independently from outer error code",
    () async {
      final t = CapturedTransport("mixed-denied", postName: "mixed-denied");
      await expectLater(
        client(t).call("/request", {}),
        throwsA(
          isA<ModelApiException>()
              .having((e) => e.code, "outer code", "not_selectable")
              .having((e) => e.reason, "reason", "license_unknown")
              .having((e) => e.uncertain, "definite", false),
        ),
      );
    },
  );
  test(
    "unsafe nested identifiers and server prose never enter diagnostic text",
    () async {
      for (final reason in [
        "license_unknown\n",
        "\u202elicense_unknown",
        "https://private/?token=x",
        "a" * 65,
        42,
        {},
      ]) {
        final t = CapturedTransport("mixed-denied", postName: "mixed-denied");
        t.overrideResponse = KovaHttpResponse(
          409,
          jsonEncode({
            "error": {
              "code": "not_selectable",
              "reason": reason,
              "message": "private server prose",
            },
          }),
        );
        await expectLater(
          client(t).call("/request", {}),
          throwsA(
            isA<ModelApiException>()
                .having((e) => e.reason, "invalid reason discarded", isNull)
                .having(
                  (e) => e.toString(),
                  "safe display",
                  reasonText("not_selectable"),
                ),
          ),
        );
      }
    },
  );
  test(
    "unknown well-formed nested reason stays explicit without changing outer semantics",
    () async {
      final t = CapturedTransport("mixed-denied", postName: "mixed-denied");
      t.overrideResponse = const KovaHttpResponse(
        409,
        '{"error":{"code":"not_selectable","reason":"future_blocker"}}',
      );
      await expectLater(
        client(t).call("/request", {}),
        throwsA(
          isA<ModelApiException>()
              .having((e) => e.code, "outer", "not_selectable")
              .having(
                (e) => e.toString(),
                "explicit unknown",
                contains("(future_blocker)"),
              )
              .having((e) => e.uncertain, "no automatic retry", false),
        ),
      );
    },
  );
  test(
    "route-absent 404 and 405 remain unsupported without recognized domain code",
    () async {
      for (final response in [
        const KovaHttpResponse(404, "not found"),
        const KovaHttpResponse(404, '{"error":{"code":"not_found"}}'),
        const KovaHttpResponse(405, '{"error":{"code":"unknown_model"}}'),
      ]) {
        final t = CapturedTransport("offroad-none")
          ..overrideResponse = response;
        await expectLater(
          client(t).call(""),
          throwsA(
            isA<ModelApiException>().having(
              (e) => e.code,
              "route support",
              "unsupported",
            ),
          ),
        );
      }
    },
  );
  test(
    "failure diagnostics handle absent invalid nonfinite and unknown evidence safely",
    () {
      expect(
        failureDiagnosticText({"code": "load_timeout"}),
        "${reasonText('load_timeout')} (load_timeout)",
      );
      expect(
        failureDiagnosticText({"code": "future_failure"}),
        contains("(future_failure)"),
      );
      expect(
        failureDiagnosticText({"code": "bad\ncode", "detail": "private prose"}),
        "실패 원인 미확인",
      );
      for (final value in [null, "1.0", -1, 101, double.nan, double.infinity]) {
        final shown = failureDiagnosticText({
          "frameDropPerc": value,
          "slowFramePerc": value,
        });
        expect(shown, contains("프레임 손실: 미확인"));
        expect(shown, contains("50ms 초과 실행: 미확인"));
      }
      final s = ModelSnapshot(body("slow-frame-failure"));
      failureDiagnosticText({
        "code": "frame_drop",
        "frameDropPerc": 0,
        "slowFramePerc": 0,
      });
      expect(s.apply["verdict"], "failed");
    },
  );

  for (final name in [
    "offroad-none",
    "metered",
    "mixed-blockers",
    "reader-not-owner",
    "queued",
    "pending",
    "slow-frame-failure",
    "clock-invalid",
    "clock-valid-unsynced",
  ]) {
    test("actual GET $name parses through status client", () async {
      final s = await client(CapturedTransport(name)).status();
      expect(s.models.length, 3);
      expect(s.revision, body(name)["revision"]);
    });
  }
  test("offroad none preserves chosen identity without running evidence", () {
    final s = ModelSnapshot(body("offroad-none"));
    expect(s.current["state"], "none");
    expect(s.current["evidence"], "unknown");
    expect(s.current["loaded"], isNull);
    expect(s.current["modelId"], "fairy-tale-e62c2ae9");
    expect(s.models.first.data["isCurrent"], true);
    expect(verdictText(s.apply["verdict"]), "예약 없음");
  });
  test(
    "metered-only permits explicit consent, mixed blockers cannot write",
    () async {
      final t = CapturedTransport("metered");
      final c = ModelsController(client(t), poll: false);
      addTearDown(c.dispose);
      await c.refresh();
      final candidate = c.snapshot!.models[1];
      expect(candidate.allowed, false);
      expect(candidate.meteredConsentAllowed, true);
      await c.request(candidate, schedule: true);
      expect(t.posts, isEmpty);
      await c.request(
        c.snapshot!.models.last,
        schedule: true,
        allowMetered: true,
      );
      expect(t.posts, isEmpty);
      await c.request(candidate, schedule: true, allowMetered: true);
      expect(t.posts.single["allowMetered"], true);
      expect(t.posts.single["expectedRevision"], body("metered")["revision"]);
      expect(c.pending, isNull);
    },
  );
  for (final name in [
    "metered-accepted",
    "cancel-queued",
    "stored-no-schedule",
    "stored-schedule",
    "unschedule-success",
  ]) {
    test("actual mutation success $name is accepted", () async {
      final r = fixture(name);
      final result =
          await client(CapturedTransport("offroad-none", postName: name)).call(
            (r["path"] as String).replaceFirst("/v1/models", ""),
            object(r["request"]),
          );
      expect(result, r["body"]);
    });
  }
  for (final name in [
    "unschedule-none",
    "retry-nonfailed",
    "retry-cancelled",
    "metered-denied",
    "mixed-denied",
    "job-running",
    "write-not-owner",
  ]) {
    test(
      "actual mutation error $name is definite and does not auto retry",
      () async {
        final r = fixture(name);
        await expectLater(
          client(CapturedTransport("offroad-none", postName: name)).call(
            (r["path"] as String).replaceFirst("/v1/models", ""),
            object(r["request"]),
          ),
          throwsA(
            isA<ModelApiException>()
                .having(
                  (e) => e.code,
                  "code",
                  object(r["body"])["error"]["code"],
                )
                .having((e) => e.uncertain, "uncertain", false),
          ),
        );
      },
    );
  }
  test("actual not_selectable preserves and displays nested reason", () async {
    final t = CapturedTransport("metered", postName: "mixed-denied");
    final c = ModelsController(client(t), poll: false);
    addTearDown(c.dispose);
    await c.refresh();
    await c.request(c.snapshot!.models[1], schedule: true, allowMetered: true);
    expect(body("mixed-denied")["error"]["reason"], "license_unknown");
    expect(c.error, contains(reasonText("not_selectable")));
    expect(c.error, contains(reasonText("license_unknown")));
    expect(t.posts.length, 1);
    expect(c.pending, isNull);
  });
  test(
    "actual job_running nested and top-level IDs agree; client keeps code only",
    () {
      final r = body("job-running");
      expect(r["jobId"], r["error"]["jobId"]);
      expect(r["jobId"], body("queued")["job"]["jobId"]);
    },
  );
  test("none/nonfailed actions stay disabled with localized labels", () {
    final none = ModelSnapshot(body("offroad-none"));
    final queued = ModelSnapshot(body("queued"));
    expect(none.permits("unschedule"), false);
    expect(queued.permits("retry"), false);
    for (final code in [
      "nothing_scheduled",
      "nothing_to_retry",
      "no_active_download",
      "not_retryable",
    ]) {
      expect(reasonText(code), isNot(contains("($code)")));
      expect(reasonText(code), isNot(contains("현재 조작할 수 없음")));
    }
  });
  test("clock validity alone never produces a trusted absolute time", () {
    for (final name in ["clock-invalid", "clock-valid-unsynced"]) {
      final s = ModelSnapshot(body(name));
      expect(s.data["clock"]["synced"], false);
      expect(modelTime(s.data["updatedAt"]), "시각 미확인");
      expect(modelTime(s.apply["loadedAt"]), "시각 미확인");
    }
    expect(body("clock-invalid")["updatedAt"]["unixMs"], isNull);
    expect(body("clock-valid-unsynced")["updatedAt"]["unixMs"], isA<int>());
  });
  test(
    "slowFramePerc failure displays separate metrics and server verdict",
    () {
      final s = ModelSnapshot(body("slow-frame-failure"));
      final f = object(s.apply["failure"]);
      expect(f["code"], "frame_drop");
      expect(f["frameDropPerc"], 0.0);
      expect(f["slowFramePerc"], greaterThan(1));
      final diagnostic = failureDiagnosticText(f);
      expect(diagnostic, contains("(frame_drop)"));
      expect(diagnostic, contains("프레임 손실: 0.000%"));
      expect(
        diagnostic,
        contains("50ms 초과 실행: ${f["slowFramePerc"].toStringAsFixed(3)}%"),
      );
      expect(s.next!["kind"], "revert");
      expect(s.permits("unschedule"), false);
      expect(verdictText(s.apply["verdict"]), "적용 실패");
      expect(
        failureText(f, s.apply["verdict"]),
        "이번 시동: 현재 모델 유지 / 다음 시동: 이전 모델로 복구 예정",
      );
    },
  );
  for (final name in ["unknown-model", "unknown-job"]) {
    test("$name 404 preserves the domain error", () async {
      final r = fixture(name);
      expect(object(r["body"])["error"]["code"], name.replaceAll("-", "_"));
      final t = CapturedTransport(name, postName: name);
      await expectLater(
        client(t).call(
          (r["path"] as String).replaceFirst("/v1/models", ""),
          r["request"] as Map<String, dynamic>?,
        ),
        throwsA(
          isA<ModelApiException>().having(
            (e) => e.code,
            "code",
            name.replaceAll("-", "_"),
          ),
        ),
      );
    });
  }
  test(
    "non-owner GET action flags deny, but per-model selection flags still allow (backend characterization)",
    () {
      final s = ModelSnapshot(body("reader-not-owner"));
      expect(s.permits("cancel"), false);
      expect(s.models[1].allowed, true);
      expect(body("write-not-owner")["error"]["code"], "not_authorized");
    },
  );
  testWidgets(
    "actual offroad screen does not claim running; actual failure screen does not crash",
    (tester) async {
      final t = CapturedTransport("offroad-none");
      final c = ModelsController(client(t), poll: false);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(home: ModelSelectionScreen(controller: c)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining("실행 중 아님 ·"), findsOneWidget);
      expect(tester.takeException(), isNull);
      t.getName = "slow-frame-failure";
      await c.refresh();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text("적용 실패"), findsOneWidget);
      expect(
        find.text(
          failureDiagnosticText(
            object(body("slow-frame-failure")["apply"]["failure"]),
          ),
        ),
        findsOneWidget,
      );
    },
  );
}
