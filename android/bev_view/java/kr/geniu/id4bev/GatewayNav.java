package kr.geniu.id4bev;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/** Existing gateway navigation only. Null is unknown; zero is a real value. */
final class GatewayNav {
  Section section;
  Signal signal;
  final List<Alert> alerts = new ArrayList<>();
  static final class Section {
    Double limit, average, targetAverage, target, remaining, elapsed, traveled;
    String source = "", state = "unknown";
    boolean applied;
    String title() { return "구간단속 " + number(limit) + " km/h"; }
    String detail() {
      String status = "cannotMeet".equals(state) ? " · 목표 달성 불가"
          : "startUnknown".equals(state) ? " · 시작점 미확인" : "";
      return "평균 " + number(average) + " km/h · 남음 " + distance(remaining)
          + " · 목표 " + number(target) + " km/h" + status
          + (applied ? " · 적용" : " · 표시만");
    }
    boolean over() { return average != null && limit != null && average > limit; }
  }
  static final class Signal {
    String state = "unknown";
    boolean leftArrow;
    Double remaining, distance;
    String title() {
      String name = "red".equals(state) ? "적색" : "yellow".equals(state) ? "황색"
          : "green".equals(state) ? "녹색" : "신호 미확인";
      return name + (leftArrow ? " · 좌회전 화살표" : "");
    }
    String detail() { return "남음 " + number(remaining) + "초 · " + distance(distance); }
  }
  static final class Alert {
    String kind;
    Double limit, distance;
    String title() { return ("sectionCamera".equals(kind) ? "구간단속 지점 " : "속도단속 ") + number(limit) + " km/h"; }
    String detail() { return distance(distance); }
  }
  static String number(Double v) {
    return v == null ? "미수신" : v == Math.rint(v)
        ? String.format(Locale.US, "%.0f", v) : String.format(Locale.US, "%.1f", v);
  }
  static String distance(Double v) { return v == null ? "거리 미수신" : v >= 1000
      ? String.format(Locale.US, "%.1f km", v / 1000) : number(v) + " m"; }
}
