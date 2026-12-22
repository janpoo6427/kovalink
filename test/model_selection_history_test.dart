import "dart:async";
import "dart:convert";
import "dart:io";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/kova_params/kova_params_client.dart";
import "package:kovalink/src/model_selection/models.dart";
import "package:kovalink/src/model_selection/screen.dart";
import "model_selection_test.dart" as harness;

const root = "test/fixtures/model_selection/backend-b83fa18e2";
Map<String, dynamic> examples() =>
    object(jsonDecode(File("$root/examples.json").readAsStringSync()));
// Actual new projections in a legacy full GET envelope, not a full new capture.
Map<String, dynamic> exampleState([String name = "2b_after_revert_owner"]) {
  final s = object(
    object(
      jsonDecode(
        File(
          "test/fixtures/model_selection/backend-fd4615f7/offroad-none.json",
        ).readAsStringSync(),
      ),
    )["body"],
  );
  final e = object(examples()[name]);
  s["models"] = [e["model"]];
  if (e["actions"] != null) s["actions"] = e["actions"];
  if (e["apply"] != null) s["apply"] = e["apply"];
  s["next"] = e["next"];
  if (e["hardware"] != null) s["hardware"] = e["hardware"];
  return s;
}

Map<String, dynamic> model(Map<String, dynamic> s) =>
    object((s["models"] as List).single);
void paid(Map<String, dynamic> s) {
  final m = model(s);
  m["stored"] = "none";
  m["selectable"] = false;
  m["unselectableReasons"] = ["metered_network"];
  m["request"] = {
    "allowed": false,
    "reason": "metered_network",
    "meteredConsentAllowed": true,
  };
}

Future<void> open(WidgetTester t, harness.Fake f, dynamic c) async {
  await t.pumpWidget(MaterialApp(home: ModelSelectionScreen(controller: c)));
  await t.pumpAndSettle();
  await t.drag(find.byType(ListView), const Offset(0, -2400));
  await t.pumpAndSettle();
}

Future<void> answer(WidgetTester t, [bool yes = true]) async {
  await t.tap(find.text(yes ? "확인" : "취소"));
  await t.pumpAndSettle();
}

void main() {
  test("actual b83 projections parse, preserve order and warning", () {
    final e = examples();
    expect(
      e["3_reader_not_owner"]["revision_owner"],
      e["3_reader_not_owner"]["revision_reader"],
    );
    expect(e["2c_choose_again_owner"]["status"], 200);
    expect(
      e["2d_checked_again_from_start"]["apply"]["trial"]["passedSeconds"],
      0,
    );
    final m = ModelSnapshot(exampleState()).models.single;
    expect(m.allowed, true);
    expect(m.needsTrialConfirmation, true);
    expect(m.trialHistory.failureCount, 1);
    final display = trialHistoryText(m.trialHistory);
    expect(display, contains("프레임 손실: 1.929%"));
    expect(display, contains("50ms 초과 실행: 0.000%"));
    expect(display, contains("최대 실행 시간: 38.0ms"));
    expect(display, contains("검사한 시간: 30초"));
    expect(display, contains("시각 미확인"));
    expect(display, isNot(contains("첫 주행에서 모델이 느림")));
  });
  test("actual just-failed model stays already-current blocked", () {
    final m = ModelSnapshot(exampleState("2a_just_failed_owner")).models.single;
    expect(m.allowed, false);
    expect(m.blockedReasons, contains("already_current"));
  });
  test("synthetic load failure null metrics never become zero percent", () {
    final h = ModelTrialHistory({
      "failedBefore": true,
      "failureCount": 1,
      "failures": [
        {
          "code": "load_failed",
          "frameDropPerc": null,
          "slowFramePerc": null,
          "maxExecutionMs": null,
          "passedSeconds": null,
        },
      ],
    });
    final display = trialHistoryText(h);
    expect(display, contains(reasonText("load_failed")));
    expect(display, contains("프레임 손실: 미확인"));
    expect(display, contains("50ms 초과 실행: 미확인"));
    expect(display, isNot(contains("0.000%")));
  });
  test("synthetic seven total failures keeps five in server order", () {
    final h = ModelTrialHistory({
      "failedBefore": true,
      "failureCount": 7,
      "failures": [
        for (int i = 2; i < 7; i++) {"code": "frame_drop", "passedSeconds": i},
      ],
    });
    expect(h.failureCount, 7);
    expect(h.failures.map((f) => f["passedSeconds"]), [2, 3, 4, 5, 6]);
    expect(trialHistoryText(h), contains("누적 실패 7회 · 최근 5건 (오래된 순)"));
    final over = ModelTrialHistory({
      "failureCount": 7,
      "failures": [
        for (int i = 0; i < 7; i++) {"passedSeconds": i},
      ],
    });
    expect(over.failures.map((f) => f["passedSeconds"]), [2, 3, 4, 5, 6]);
  });
  test(
    "synthetic old history with no records still warns without warning field",
    () {
      final s = exampleState();
      model(s).remove("warning");
      model(s)["trialHistory"] = {
        "failedBefore": true,
        "failureCount": 1,
        "failures": [],
      };
      final m = ModelSnapshot(s).models.single;
      expect(m.allowed, true);
      expect(m.needsTrialConfirmation, true);
      expect(trialHistoryText(m.trialHistory), contains("상세 실패 기록 없음"));
    },
  );
  test(
    "actual never-failed and synthetic legacy missing fields remain usable",
    () {
      final never = ModelSnapshot(
        exampleState("1_before_egpuSeen_owner"),
      ).models.single;
      expect(never.needsTrialConfirmation, false);
      expect(never.trialHistory.failureCount, 0);
      final s = exampleState();
      model(s).remove("warning");
      model(s).remove("trialHistory");
      final old = ModelSnapshot(s).models.single;
      expect(old.allowed, true);
      expect(old.needsTrialConfirmation, false);
      expect(old.trialHistory.failures, isEmpty);
    },
  );
  test("synthetic warning alone still requires confirmation", () {
    final s = exampleState();
    model(s).remove("trialHistory");
    expect(ModelSnapshot(s).models.single.needsTrialConfirmation, true);
  });
  test("history displays only known code local text and trusted time", () {
    for (final code in [
      "future_code",
      "https://secret",
      "frame_drop\n",
      "\u202eframe_drop",
    ]) {
      final h = ModelTrialHistory({
        "failureCount": 1,
        "failures": [
          {
            "code": code,
            "detail": "SECRET",
            "thisIgnition": "SECRET",
            "at": {"unixSynced": false, "unixMs": 0},
          },
        ],
      });
      final display = trialHistoryText(h);
      expect(display, contains("실패 원인 미확인"));
      expect(display, isNot(contains(code)));
      expect(display, isNot(contains("SECRET")));
      expect(display, contains("시각 미확인"));
    }
    expect(modelTime({"unixSynced": true, "unixMs": 0}), isNot("시각 미확인"));
    expect(
      modelTime({"unixSynced": true, "unixMs": 999999999999999999}),
      "시각 미확인",
    );
  });
  test("history percent validation uses finite bounded diagnostic helper", () {
    for (final value in [double.nan, double.infinity, -1, 101, "12", null]) {
      final h = ModelTrialHistory({
        "failureCount": 1,
        "failures": [
          {
            "code": "frame_drop",
            "frameDropPerc": value,
            "slowFramePerc": value,
          },
        ],
      });
      final display = trialHistoryText(h);
      expect(display, contains("프레임 손실: 미확인"));
      expect(display, contains("50ms 초과 실행: 미확인"));
    }
    for (final value in [0, 100]) {
      final display = trialHistoryText(
        ModelTrialHistory({
          "failures": [
            {"frameDropPerc": value},
          ],
        }),
      );
      expect(display, contains("${value.toStringAsFixed(3)}%"));
    }
  });
  test(
    "controller requires confirmation and rechecks newly arrived history",
    () async {
      final f = harness.Fake()..value = exampleState();
      final c = harness.controller(f);
      addTearDown(c.dispose);
      await c.refresh();
      final m = c.snapshot!.models.single;
      await c.request(m, schedule: true);
      expect(f.posts, isEmpty);
      await c.request(m, schedule: true, confirmFailedTrial: true);
      expect(f.posts.length, 1);
      expect(f.posts.single.body["allowMetered"], false);
      final legacy = exampleState();
      model(legacy).remove("warning");
      model(legacy).remove("trialHistory");
      f.value = legacy;
      await c.refresh();
      final old = c.snapshot!.models.single;
      f.value = exampleState();
      await c.refresh();
      await c.request(old, schedule: true);
      expect(f.posts.length, 1);
    },
  );
  for (final yes in [false, true]) {
    testWidgets("actual warning confirmation cancel/submit $yes", (t) async {
      final f = harness.Fake()..value = exampleState();
      final c = harness.controller(f);
      addTearDown(c.dispose);
      await open(t, f, c);
      expect(find.text(failedTrialWarning), findsOneWidget);
      await t.tap(find.text("다음 시동에 적용"));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      await answer(t);
      expect(find.text("실패한 모델을 다시 선택할까요?"), findsOneWidget);
      expect(f.posts, isEmpty);
      await answer(t, yes);
      expect(f.posts.length, yes ? 1 : 0);
      if (yes) {
        expect(f.posts.single.body["schedule"], true);
        expect(f.posts.single.body["allowMetered"], false);
      }
      await t.pump(const Duration(seconds: 35));
      expect(f.posts.length, yes ? 1 : 0);
    });
  }
  for (final stage in [0, 1, 2, 3]) {
    testWidgets(
      "synthetic dual warning and metered consent stop stage $stage",
      (t) async {
        final f = harness.Fake()..value = exampleState();
        paid(f.value);
        final c = harness.controller(f);
        addTearDown(c.dispose);
        await open(t, f, c);
        await t.tap(find.text("다운로드만"));
        await t.pumpAndSettle();
        await answer(t, stage > 0);
        if (stage > 0) {
          expect(find.text("실패한 모델을 다시 선택할까요?"), findsOneWidget);
          expect(f.posts, isEmpty);
          await answer(t, stage > 1);
        }
        if (stage > 1) {
          expect(find.text("데이터를 사용해 다운로드할까요?"), findsOneWidget);
          expect(f.posts, isEmpty);
          await answer(t, stage > 2);
        }
        expect(f.posts.length, stage == 3 ? 1 : 0);
        if (stage == 3) {
          expect(f.posts.single.body["allowMetered"], true);
          expect(f.posts.single.body["schedule"], false);
        }
      },
    );
  }
  for (final name in ["3_reader_not_owner", "1_before_egpuSeen_owner"]) {
    testWidgets("actual $name controls disabled and controller rejects", (
      t,
    ) async {
      final f = harness.Fake()..value = exampleState(name);
      final c = harness.controller(f);
      addTearDown(c.dispose);
      await open(t, f, c);
      final m = c.snapshot!.models.single;
      expect(m.allowed, false);
      expect(m.meteredConsentAllowed, false);
      expect(
        t
            .widget<TextButton>(find.widgetWithText(TextButton, "다운로드만"))
            .onPressed,
        isNull,
      );
      expect(
        t.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
        isNull,
      );
      await c.request(m, schedule: true, confirmFailedTrial: true);
      await c.request(
        m,
        schedule: true,
        allowMetered: true,
        confirmFailedTrial: true,
      );
      expect(f.posts, isEmpty);
      if (name == "3_reader_not_owner") {
        for (final a in ["retry", "cancel", "unschedule"]) {
          expect(c.snapshot!.permits(a), false);
        }
      } else {
        expect(find.text(reasonText("egpu_not_seen")), findsOneWidget);
        expect(reasonText("egpu_not_seen"), contains("현재 버전"));
        expect(reasonText("egpu_not_seen"), contains("다른 제한 가능"));
      }
    });
  }
  testWidgets(
    "synthetic missing warning empty old history still opens warning",
    (t) async {
      final f = harness.Fake()..value = exampleState();
      model(f.value).remove("warning");
      model(f.value)["trialHistory"]["failures"] = [];
      final c = harness.controller(f);
      addTearDown(c.dispose);
      await open(t, f, c);
      expect(find.textContaining("상세 실패 기록 없음"), findsOneWidget);
      await t.tap(find.text("다운로드만"));
      await t.pumpAndSettle();
      await answer(t);
      expect(find.text("실패한 모델을 다시 선택할까요?"), findsOneWidget);
      await answer(t, false);
      expect(f.posts, isEmpty);
    },
  );
  testWidgets("confirmed ambiguous POST stays single until explicit resend", (
    t,
  ) async {
    final f = harness.Fake()..value = exampleState();
    f.writer = () async =>
        throw TimeoutException("synthetic transport timeout");
    final c = harness.controller(f);
    addTearDown(c.dispose);
    await open(t, f, c);
    await t.tap(find.text("다운로드만"));
    await t.pumpAndSettle();
    await answer(t);
    await answer(t);
    expect(f.posts.length, 1);
    expect(c.pending, isNotNull);
    await t.pump(const Duration(seconds: 35));
    await c.refresh();
    await t.pumpAndSettle();
    expect(f.posts.length, 1);
  });
  test("concurrent confirmed submit cannot send duplicate POST", () async {
    final f = harness.Fake()..value = exampleState();
    final gate = Completer<KovaHttpResponse>();
    f.writer = () => gate.future;
    final c = harness.controller(f);
    addTearDown(c.dispose);
    await c.refresh();
    final m = c.snapshot!.models.single;
    final first = c.request(m, schedule: true, confirmFailedTrial: true);
    await c.request(m, schedule: true, confirmFailedTrial: true);
    expect(f.posts.length, 1);
    gate.complete(const KovaHttpResponse(200, "{}"));
    await first;
    expect(f.posts.length, 1);
  });
}
