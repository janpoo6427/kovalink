package kr.geniu.id4bev;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/**
 * 한 시점의 BEV 입력(protocol v1). 좌표는 openpilot 모델 좌표: x 전방, y 오른쪽 +.
 * 형식은 README.md 참고.
 */
public final class Frame {

  /** 레이더(앞 범퍼)가 카메라보다 앞선 거리[m]. 레이더 거리 dRel + 이 값 = 모델 x. openpilot RADAR_TO_CAMERA. */
  public static final float RADAR_TO_CAMERA = 1.52f;
  /** 자차 뒤 범퍼의 모델 x (앞 범퍼 1.52 m - ID.4 길이 4.59 m). 후측방 레이더 거리의 기준점(추정). */
  public static final float REAR_BUMPER = RADAR_TO_CAMERA - 4.59f;
  /** 주변 승용차 길이[m]. 차 그리기 기준점은 뒤 끝이라 앞 끝 = 뒤 끝 + 이 값. */
  public static final float CAR_LEN = 4.6f;

  public static final class Line {
    public float conf;          // 확률(차선) 또는 표준편차(도로 경계)
    public float[] x, y;
  }

  /** 화면에 그릴 차량 하나(레이더·비전 융합 후). */
  public static final class Vehicle {
    public float x, y, vRel, accel;
    public int id = -1;
    public boolean lead, radar, vision;
    public int kind;            // 2 트럭 3 승용 4 이륜 5 자전거, 0 모름
    /** 후측방 레이더 물체(옆 차로, side = -1 왼쪽 / +1 오른쪽). y 는 화면에서 차로 중앙으로 맞춘다. */
    public int lane;
    public boolean side;
    /** 사각지대 경고만 있고 물체 위치가 없어서 추정 위치에 둔 차. */
    public boolean estimated;
    /** radard 가 나눈 차로(rl 키): -1 왼쪽, 0 내 차로, 1 오른쪽, 9 모름. */
    public int rlane = 9;
    /** radard 가 끼어들기로 확정한 차(leadsCutIn). */
    public boolean cutin;
  }

  /**
   * 콤마가 차로별 선행차(rl)를 한 번이라도 채워 보냈나. 그 뒤로는 rl 이 비어 있어도 liveTracks 를 그리지 않는다
   * (radard 가 가려진 물체·오탐을 걸러서 비운 것). 차로별 목록을 안 채우는 radard 면 계속 liveTracks 로 그린다.
   */
  static volatile boolean laneLeadsSeen;

  public boolean gatewayFrame, engagementKnown = true;
  /** Gateway availability is independent per field; false/zero are observations. */
  public boolean latActiveKnown, longActiveKnown, accelKnown, gasKnown;
  public String missing = "";
  public int gatewayDoor = -1;
  public double t;
  /** 이 모델 출력이 본 카메라 프레임 번호(리얼리티뷰에서 영상과 맞춘다). 예전 bev_udp 는 안 보내서 -1. */
  public long id = -1;
  /** 경로 점마다 노면 높낮이[m](자차 자리 0, 아래 +). 없으면 null. */
  public float[] groundDown;
  /** 깊이 재기(Depth)용 움직임: {촬영 시각, 자이로 시각 [s], 자이로 x y z [rad/s, 기기 축], 속도 [m/s]}. 콤마가 안 보내면 null. */
  public double[] motion;
  /** 영상 인식 결과(리얼리티뷰): 땅 좌표의 자차 {x, y, 방향}, 본 물체, 서 있는 것의 격자 {x, y, 종류, 높이, r, g, b}. 없으면 null·빈 목록. */
  float[] pose;
  final List<Surround.Seen> seen = new ArrayList<>();
  float[][] cells;
  /** 영상에서 본 노란 차선(차선 4개 순서, 1 이면 노랑). 없으면 null. */
  float[] yellow;
  public float speed, accel, steer, yaw;
  /** 콤마가 요레이트를 보냈나(예전 bev_udp 는 안 보낸다). yaw 는 rad/s, 오른쪽으로 돌면 +(livePose 장치 좌표 z). */
  public boolean hasYaw;
  public String gear = "U";
  public boolean brake, gas, blinkL, blinkR, bsdL, bsdR, engaged, latActive, longActive;
  public int setSpeed;
  /** 가속 페달[%], 구동 전력[kW](음수 = 회생), 보조 부하[kW], 배터리 잔량[%]. 콤마가 안 보내면 NaN. */
  public float pedal = Float.NaN, power = Float.NaN, aux = Float.NaN, soc = Float.NaN;
  public int laneTypeL, laneTypeR;
  /** openpilot 차선변경(lc 키): 상태 0 없음 1 준비 2 진행 3 마무리, 방향 0 없음 1 왼쪽 2 오른쪽. */
  public int lcState, lcDir;
  public int stockLeadKind;
  public float stockLeadDist;

  public final List<Line> lanes = new ArrayList<>();
  public final List<Line> edges = new ArrayList<>();
  public Line path;
  public final List<Vehicle> vehicles = new ArrayList<>();
  /** 선행차(radarState leadOne). 없으면 null. */
  public Vehicle lead;
  /** 폰 내비(naviData) 정보. 내비가 안 붙어 있으면 null. */
  public Nav nav;
  /** CarrotNavi 턴 안내(같은 폰에서 직접 받음, LiveOrReplay 가 붙인다). 없으면 null. */
  public Guide.Tbt tbt;
  /** CarrotNavi 의 속도·단속·신호·도로명. 콤마 naviData(nav)가 없을 때 대신 쓴다. */
  public Nav navPhone;

  /** 차마다 찾아낸 CAN 신호(bev_udp can 키, 콤마 can_learn.py). 안 오면 null. */
  public Can can;

  /** door·light: 0 닫힘/꺼짐, 1 열림/켜짐, -1 모름. bsdLearned: 사각지대 경고를 주행 통계로 추정한 쪽(0 왼쪽, 1 오른쪽). */
  public static final class Can {
    public int door = -1, light = -1, count;
    public boolean set;
    public final boolean[] bsdLearned = new boolean[2];
  }

  private static Can can(JSONObject o) {
    if (o == null) return null;
    Can c = new Can();
    c.door = o.optInt("door", -1);
    c.light = o.optInt("light", -1);
    c.count = o.optInt("n", 0);
    c.set = o.optInt("set", 0) != 0;
    JSONArray e = o.optJSONArray("est");
    for (int i = 0; e != null && i < e.length(); i++) {
      if ("bsdL".equals(e.optString(i))) c.bsdLearned[0] = true;
      if ("bsdR".equals(e.optString(i))) c.bsdLearned[1] = true;
    }
    return c;
  }

  /** 주행 모델이 계획·예측한 것(bev_udp mdl 키). 예전 bev_udp 는 안 보내서 null. */
  public Model model;

  /**
   * 주행 모델(modelV2·longitudinalPlan)의 차선·경로 말고 나머지. 모델에는 신호등·정지 표지 종류가 없다.
   * 신호에 서야 하면 속도 계획을 0 까지 낮춰서 그 앞에 멈추므로, 계획 속도가 끝나는 곳이 모델의 정지 지점이다.
   */
  public static final class Model {
    /** 경로 점(path 와 같은 자리)마다 계획 속도[m/s]. 없으면 null. */
    public float[] pv;
    /** 원하는 가속도[m/s²], 없으면 NaN. */
    public float accel = Float.NaN;
    public boolean shouldStop, hardBrake, big;
    /** 종방향 계획 출처: 0 크루즈, 1~3 앞차, 4 모델(e2e), -1 모름. 확신도: 0 빨강, 1 노랑, 2 초록, -1 모름. */
    public int src = -1, conf = -1;
    /** 차선 변경 상태(0 없음 1 준비 2 시작 3 마무리)와 방향(-1 왼쪽, 1 오른쪽). */
    public int laneChange, laneChangeDir;
    /** 앞차가 0·2·4 초 뒤에 있을 확률. 없으면 null. */
    public float[] leadProb;
    /** 모델이 본 앞차가 0~10 초(2 초 간격)에 있을 곳(x 앞, y 오른쪽 +)과 속도. 없으면 null. */
    public float[] leadX, leadY, leadV;
    /** 지금 3 m/s² 넘게 제동할 확률, 없으면 NaN. 모델 실행 시간[ms]. */
    public float brakeProb = Float.NaN, execMs;
  }

  /** 그릴 내비 정보: 콤마 naviData 가 있으면 그것, 없으면 CarrotNavi. */
  public Nav navShown() { return nav != null ? nav : navPhone; }

  /**
   * 폰 내비(nMirror 등 → 콤마 road_speed_limiter → naviData). 거리는 m, 속도는 km/h. 없는 항목은 0.
   * 턴 안내는 이 경로로 오지 않는다.
   */
  public static final class Nav {
    public GatewayNav gateway;
    public int limit;            // 도로 제한속도
    public boolean highway;
    public String road = "";
    public int camType, camLimit, camDist;   // 단속 카메라
    public int bumpDist;                     // 과속방지턱
    public int secLimit, secDist, secAvg, secTime;   // 구간단속(평균속도, 남은 시간 s)
    public String light = "";                // 신호: red / left / green, 없으면 ""
    public int lightRemain, lightDist;
  }

  private static Surround.Seen seen(JSONObject o) {
    Surround.Seen s = new Surround.Seen();
    s.id = o.optInt("i"); s.kind = o.optString("k", "car");
    s.x = (float) o.optDouble("x", 0); s.y = (float) o.optDouble("y", 0);
    s.heading = (float) o.optDouble("hd", 0); s.height = (float) o.optDouble("h", 0);
    s.speed = (float) o.optDouble("v", 0);
    if (!(Math.abs(s.speed) >= 0.8f)) s.speed = 0f;
    s.alpha = (float) o.optDouble("a", 1); s.oncoming = o.optInt("o", 0) != 0;
    s.signal = o.optString("s", "");
    s.color = floats(o.optJSONArray("c"));
    return s;
  }

  /**
   * 비동기 영상 인식 결과(UDP 5772 V1 패킷 또는 폰 내부 추론기)를 읽는다.
   * 형식은 프레임 JSON 의 seen/env/yl/pose 와 같다.
   */
  static Surround.Overlay parseOverlay(String json, long nowMs) throws Exception {
    JSONObject o = new JSONObject(json);
    Surround.Overlay ov = new Surround.Overlay();
    ov.receivedMs = nowMs;
    ov.id = o.optLong("fid", -1);
    ov.pose = floats(o.optJSONArray("pose"));
    if (ov.pose != null) for (float v : ov.pose) if (Float.isNaN(v) || Float.isInfinite(v)) throw new IllegalArgumentException("pose");
    JSONArray sn = o.optJSONArray("seen");
    for (int i = 0; sn != null && i < sn.length(); i++) ov.seen.add(seen(sn.getJSONObject(i)));
    ov.yellow = floats(o.optJSONArray("yl"));
    JSONArray en = o.optJSONArray("env");
    if (en != null) {
      List<float[]> cells = new ArrayList<>();
      for (int i = 0; i < en.length(); i++) {
        float[] c = floats(en.optJSONArray(i));
        if (c == null || c.length < 7) continue;   // 덜 온 칸은 버린다
        for (int j = 4; j < 7; j++) c[j] = (float) Math.pow(c[j] / 255f, 2.2);
        cells.add(c);
      }
      ov.cells = cells.toArray(new float[0][]);
    }
    return ov;
  }

  public static Frame parse(String json) throws Exception {
    JSONObject o = new JSONObject(json);
    Frame f = new Frame();
    f.gatewayFrame = o.optBoolean("gateway", false);
    if (f.gatewayFrame) f.accel = Float.NaN;
    f.missing = o.optString("missing", "");
    f.gatewayDoor = o.optInt("gatewayDoor", -1);
    f.t = o.optDouble("t", 0);
    f.id = o.optLong("fid", -1);
    f.groundDown = floats(o.optJSONArray("pz"));
    JSONArray mo = o.optJSONArray("mo");
    if (mo != null && mo.length() >= 6) {
      f.motion = new double[6];
      for (int i = 0; i < 6; i++) f.motion[i] = mo.optDouble(i, 0);
    }
    f.pose = floats(o.optJSONArray("pose"));
    JSONArray sn = o.optJSONArray("seen");
    for (int i = 0; sn != null && i < sn.length(); i++) {
      Surround.Seen object = seen(sn.getJSONObject(i));
      if (f.gatewayFrame) object.x += RADAR_TO_CAMERA;
      f.seen.add(object);
    }
    f.yellow = floats(o.optJSONArray("yl"));
    JSONArray en = o.optJSONArray("env");
    if (en != null) {
      f.cells = new float[en.length()][];
      for (int i = 0; i < en.length(); i++) {
        f.cells[i] = floats(en.getJSONArray(i));
        for (int j = 4; j < 7; j++) f.cells[i][j] = (float) Math.pow(f.cells[i][j] / 255f, 2.2);
      }
    }
    JSONObject e = o.optJSONObject("ego");
    if (e != null) {
      f.speed = (float) e.optDouble("spd", 0);
      if (f.gatewayFrame) {
        f.accel = finiteFloat(e, "acc");
        f.accelKnown = Float.isFinite(f.accel);
        f.gasKnown = e.opt("gas") instanceof Boolean;
        f.gas = Boolean.TRUE.equals(e.opt("gas"));
      } else {
        f.accel = (float) e.optDouble("acc", 0);
        f.gas = e.optInt("gas", 0) != 0;
      }
      f.steer = (float) e.optDouble("str", 0);
      f.hasYaw = e.has("yaw");
      f.yaw = (float) e.optDouble("yaw", 0);
      f.gear = e.optString("gear", "U");
      f.brake = e.optInt("brk", 0) != 0;
      f.blinkL = e.optInt("bl", 0) != 0;
      f.blinkR = e.optInt("br", 0) != 0;
      f.bsdL = e.optInt("bsdL", 0) != 0;
      f.bsdR = e.optInt("bsdR", 0) != 0;
      f.setSpeed = e.optInt("set", 0);
      if (e.has("pdl")) f.pedal = (float) e.optDouble("pdl", Double.NaN);
      if (e.has("pwr")) f.power = (float) e.optDouble("pwr", Double.NaN);
      if (e.has("aux")) f.aux = (float) e.optDouble("aux", Double.NaN) / 1000f;
      if (e.has("soc")) f.soc = (float) e.optDouble("soc", Double.NaN);
      f.engagementKnown = e.has("eng");
      f.engaged = e.optInt("eng", 0) != 0;
      if (f.gatewayFrame) {
        // Neither engaged, aol nor the other axis can fill an unknown flag.
        f.latActiveKnown = e.opt("lat") instanceof Boolean;
        f.longActiveKnown = e.opt("lon") instanceof Boolean;
        f.latActive = Boolean.TRUE.equals(e.opt("lat"));
        f.longActive = Boolean.TRUE.equals(e.opt("lon"));
      } else {
        // Preserve legacy PR integer/aol/eng fallbacks outside the gateway.
        f.latActive = e.optInt("lat", 0) != 0 || e.optInt("aol", 0) != 0;
        f.longActive = e.has("lon") ? e.optInt("lon", 0) != 0 : f.engaged;
      }
    }
    readLines(o.optJSONArray("lanes"), "c", f.lanes, f.gatewayFrame);
    readLines(o.optJSONArray("edges"), "s", f.edges, f.gatewayFrame);
    JSONArray p = o.optJSONArray("path");
    if (p != null) f.path = line(p, 1f);
    JSONArray lt = o.optJSONArray("laneT");
    if (lt != null && lt.length() >= 2) {
      f.laneTypeL = lt.optInt(0);
      f.laneTypeR = lt.optInt(1);
    }
    JSONArray lk = o.optJSONArray("leadK");
    if (lk != null && lk.length() >= 2) {
      f.stockLeadKind = lk.optInt(0);
      f.stockLeadDist = (float) lk.optDouble(1);
    }
    JSONArray lc = o.optJSONArray("lc");
    if (lc != null && lc.length() >= 2) {
      f.lcState = lc.optInt(0);
      f.lcDir = lc.optInt(1);
    }
    if (f.gatewayFrame) {
      JSONArray objects = o.optJSONArray("gatewayObjects");
      for (int i = 0; objects != null && i < objects.length(); i++) {
        JSONObject item = objects.getJSONObject(i);
        Vehicle v = new Vehicle();
        v.x = (float)item.optDouble("x") + RADAR_TO_CAMERA; v.y = (float)item.optDouble("y");
        v.vRel = (float)item.optDouble("v"); v.id = item.optInt("id", -1);
        v.kind = item.optInt("kind", 0);
        v.lead = item.optBoolean("lead"); v.estimated = item.optBoolean("approximate");
        f.vehicles.add(v); if (v.lead) f.lead = v;
      }
    } else fuse(f, o);
    if (!f.gatewayFrame) sideObjects(f, o.optJSONArray("side"));
    f.nav = nav(o.optJSONObject("nav"));
    f.model = model(o.optJSONObject("mdl"));
    f.can = can(o.optJSONObject("can"));
    // kovapilot bev_udp 는 차선변경을 mdl.lc/ld(-1 왼쪽, 1 오른쪽)로 보낸다. carrot bev_udp 의 lc 키와 같은 뜻으로 맞춘다.
    if (f.lcState == 0 && f.model != null && f.model.laneChange > 0 && f.model.laneChange <= 3) {
      f.lcState = f.model.laneChange;
      f.lcDir = f.model.laneChangeDir < 0 ? 1 : (f.model.laneChangeDir > 0 ? 2 : 0);
    }
    return f;
  }

  /** Gateway numbers must be real finite numbers, including negative and zero.
   * Reject float overflow instead of passing infinity to the renderer. */
  private static float finiteFloat(JSONObject object, String key) {
    Object raw = object.opt(key);
    if (!(raw instanceof Number)) return Float.NaN;
    double value = ((Number) raw).doubleValue();
    float narrowed = (float) value;
    return Double.isFinite(value) && Float.isFinite(narrowed) ? narrowed : Float.NaN;
  }

  boolean lateralShown() { return gatewayFrame ? latActiveKnown && latActive : latActive || longActive; }
  boolean longitudinalShown() { return gatewayFrame ? longActiveKnown && longActive : longActive; }

  /** Compact HUD rows; unknown is not a confirmed off/zero observation. */
  String gatewayControlText() {
    return "횡 " + activeText(latActiveKnown, latActive) + " · 종 " + activeText(longActiveKnown, longActive);
  }
  private static String activeText(boolean known, boolean active) {
    return !known ? "미수신" : active ? "켜짐" : "꺼짐";
  }
  String gatewayAccelerationText() {
    return "차륜 가속 " + (accelKnown
        ? String.format(java.util.Locale.US, "%+.1f m/s²", accel) : "미수신");
  }
  String gatewayGasText() {
    return "가속페달 " + (!gasKnown ? "미수신" : gas ? "밟음" : "안 밟음");
  }

  private static Model model(JSONObject o) {
    if (o == null) return null;
    Model m = new Model();
    m.pv = floats(o.optJSONArray("pv"));
    m.accel = (float) o.optDouble("a", Double.NaN);
    m.shouldStop = o.optInt("ss", 0) != 0;
    m.src = o.optInt("src", -1);
    m.conf = o.optInt("conf", -1);
    m.leadProb = floats(o.optJSONArray("lp"));
    JSONArray lt = o.optJSONArray("lt");
    if (lt != null && lt.length() > 0) {
      int n = lt.length();
      m.leadX = new float[n]; m.leadY = new float[n]; m.leadV = new float[n];
      for (int i = 0; i < n; i++) {
        JSONArray q = lt.optJSONArray(i);
        if (q == null) continue;
        m.leadX[i] = (float) q.optDouble(0); m.leadY[i] = (float) q.optDouble(1); m.leadV[i] = (float) q.optDouble(2);
      }
    }
    m.laneChange = o.optInt("lc", 0);
    m.laneChangeDir = o.optInt("ld", 0);
    m.hardBrake = o.optInt("hb", 0) != 0;
    m.brakeProb = (float) o.optDouble("bp", Double.NaN);
    m.big = o.optInt("big", 0) != 0;
    m.execMs = (float) o.optDouble("et", 0);
    return m;
  }

  private static float[] floats(JSONArray a) {
    if (a == null || a.length() == 0) return null;
    float[] out = new float[a.length()];
    for (int i = 0; i < out.length; i++) out[i] = (float) a.optDouble(i);
    return out;
  }

  private static Nav nav(JSONObject n) {
    if (n == null) return null;
    Nav v = new Nav();
    v.limit = n.optInt("lim", 0);
    v.highway = n.optInt("hw", 0) != 0;
    v.road = n.optString("road", "");
    JSONArray c = n.optJSONArray("cam");
    if (c != null && c.length() >= 3) { v.camType = c.optInt(0); v.camLimit = c.optInt(1); v.camDist = c.optInt(2); }
    v.bumpDist = n.optInt("bump", 0);
    JSONArray s = n.optJSONArray("sec");
    if (s != null && s.length() >= 4) { v.secLimit = s.optInt(0); v.secDist = s.optInt(1); v.secAvg = s.optInt(2); v.secTime = s.optInt(3); }
    JSONArray t = n.optJSONArray("ts");
    if (t != null && t.length() >= 3) { v.light = t.optString(0); v.lightRemain = t.optInt(1); v.lightDist = t.optInt(2); }
    if (n.has("gatewaySection") || n.has("gatewaySignal") || n.has("gatewayAlerts")) {
      v.gateway = new GatewayNav();
      JSONObject section = n.optJSONObject("gatewaySection");
      if (section != null) {
        GatewayNav.Section q = new GatewayNav.Section();
        q.limit = known(section, "limitKph"); q.average = known(section, "averageKph");
        q.targetAverage = known(section, "targetAverageKph"); q.target = known(section, "targetKph");
        q.remaining = known(section, "remainingM"); q.elapsed = known(section, "elapsedS");
        q.traveled = known(section, "traveledM"); q.source = section.optString("averageSource", "");
        q.state = section.optString("state", "unknown"); q.applied = section.optBoolean("applied");
        if (q.limit != null && q.limit > 0) v.gateway.section = q;
      }
      JSONObject signal = n.optJSONObject("gatewaySignal");
      if (signal != null) {
        GatewayNav.Signal q = new GatewayNav.Signal();
        q.state = signal.optString("state", "unknown"); q.leftArrow = signal.optBoolean("leftArrow");
        q.remaining = known(signal, "remainingS"); q.distance = known(signal, "distanceM");
        v.gateway.signal = q;
      }
      JSONArray alerts = n.optJSONArray("gatewayAlerts");
      for (int i = 0; alerts != null && i < alerts.length(); i++) {
        JSONObject alert = alerts.optJSONObject(i);
        if (alert == null) continue;
        String kind = alert.optString("kind", "unknown");
        if (!"speedCamera".equals(kind) && !"sectionCamera".equals(kind)) continue;
        GatewayNav.Alert q = new GatewayNav.Alert(); q.kind = kind;
        q.limit = known(alert, "limitKph"); q.distance = known(alert, "distanceM");
        v.gateway.alerts.add(q);
      }
    }
    return v;
  }

  /** Numeric availability: never let optDouble(null, 0) invent an observation. */
  private static Double known(JSONObject object, String key) {
    Object raw = object.opt(key);
    if (!(raw instanceof Number)) return null;
    double value = ((Number) raw).doubleValue();
    return Double.isFinite(value) && value >= 0 ? value : null;
  }

  /** 후측방 레이더 앞뒤 위치 원값에서 대상 차 뒤 끝이 자차 뒤 범퍼와 나란한 값, 그리고 1 m 당 원값. */
  static final int SIDE_ZERO = 418;
  static final float SIDE_PER_M = 4f;
  /** 이보다 멀리 뒤에 있는 후측방 물체는 버린다[m]. 화면에는 어차피 안 보인다. */
  private static final float SIDE_MAX_BEHIND = 50f;

  /**
   * 후측방 레이더 물체 목록(MEB_Side_Assist_02). 항목 [차로 "L"/"E"/"R", b2(의미 모름), 좌우(128 기준 원값),
   * 존재 확률(최대 약 201), 앞뒤 위치 원값]. 앞뒤 위치는 0.25 m 단위이고 418 이 "대상 차 뒤 끝 = 자차 뒤 범퍼"다
   * (앞 레이더와 주고받는 장면 75건으로 맞춤). 옆 차로만 쓴다(자차로 칸은 값이 고정이라 해석 불확실).
   * 사각지대 경고가 켜졌는데 그쪽 차로 물체가 하나도 없으면 자차 바로 뒤 옆 차로에 추정 차를 둔다.
   */
  /**
   * 앞 레이더 위치 - 후측방 레이더 위치[m]가 이 안이면 같은 차를 넘겨받는 중이다(World.handover 설명).
   * 두 레이더가 같은 프레임에 함께 잡을 때(both)는 후측방 위치가 지금 값이라 좁게 본다(바로 앞뒤의 다른 차를 지우지 않게).
   */
  static boolean handoverGap(float ahead, boolean both) { return ahead > -3f && ahead < (both ? 6.5f : 9f); }

  private static void sideObjects(Frame f, JSONArray arr) {
    boolean seenL = false, seenR = false;
    if (arr != null) {
      for (int i = 0; i < arr.length(); i++) {
        JSONArray s = arr.optJSONArray(i);
        if (s == null || s.length() < 5) continue;
        String ln = s.optString(0);
        int lane = "L".equals(ln) ? -1 : ("R".equals(ln) ? 1 : 0);
        if (lane == 0 || s.optInt(3) < 100) continue;
        float rel = (s.optInt(4) - SIDE_ZERO) / SIDE_PER_M;   // 대상 뒤 끝 - 자차 뒤 범퍼[m]
        if (rel < -SIDE_MAX_BEHIND || rel > 4f) continue;
        if (lane < 0) seenL = true; else seenR = true;
        // 앞 레이더가 같은 쪽 옆 차로에서 넘겨받을 자리에 차를 잡고 있으면 그 차다(앞 레이더 위치가 더 정확하다).
        boolean front = false;
        for (Vehicle o : f.vehicles) {
          if (!o.side && Math.signum(o.y) == lane && Math.abs(o.y) > 1.5f && Math.abs(o.y) < 5.8f
              && handoverGap(o.x - (REAR_BUMPER + rel), true)) { front = true; break; }
        }
        if (front) continue;
        Vehicle v = new Vehicle();
        v.side = true;
        v.lane = lane;
        v.radar = true;
        v.x = REAR_BUMPER + rel;
        v.y = lane * 3.5f;
        // 같은 차로 두 칸이 한 차(긴 차의 앞뒤)를 잡은 경우는 하나로
        boolean dup = false;
        for (Vehicle o : f.vehicles) if (o.side && o.lane == lane && Math.abs(o.x - v.x) < 3f) { dup = true; break; }
        if (!dup) f.vehicles.add(v);
      }
    }
    if (f.bsdL && !seenL) f.vehicles.add(estimated(-1));
    if (f.bsdR && !seenR) f.vehicles.add(estimated(1));
  }

  private static Vehicle estimated(int lane) {
    Vehicle v = new Vehicle();
    v.side = true;
    v.estimated = true;
    v.lane = lane;
    v.x = REAR_BUMPER - 2f - CAR_LEN;   // 앞 끝이 뒤 범퍼 2 m 뒤(사각지대 한가운데)
    v.y = lane * 3.5f;
    return v;
  }

  private static void readLines(JSONArray arr, String confKey, List<Line> out, boolean preserveSlots) {
    if (arr == null) return;
    for (int i = 0; i < arr.length(); i++) {
      JSONObject l = arr.optJSONObject(i);
      if (l == null) { if (preserveSlots) out.add(null); continue; }
      Line line = line(l.optJSONArray("p"), (float) l.optDouble(confKey, 0));
      if (line != null || preserveSlots) out.add(line);
    }
  }

  private static Line line(JSONArray pts, float conf) {
    if (pts == null || pts.length() < 2) return null;
    Line l = new Line();
    l.conf = conf;
    l.x = new float[pts.length()];
    l.y = new float[pts.length()];
    for (int i = 0; i < pts.length(); i++) {
      JSONArray q = pts.optJSONArray(i);
      l.x[i] = (float) q.optDouble(0);
      l.y[i] = (float) q.optDouble(1);
    }
    return l;
  }

  /**
   * 레이더 선행차, liveTracks, 비전 선행차를 한 목록으로 합친다.
   * 한 차가 여러 소스에 나오므로 차 크기(전후 4m, 좌우 1.6m) 안에 있으면 같은 차로 본다.
   * 우선순위는 radarState 선행차 → 트랙 → 비전.
   */
  private static void fuse(Frame f, JSONObject o) {
    JSONArray leads = o.optJSONArray("leads");
    if (leads != null) {
      for (int i = 0; i < leads.length(); i++) {
        JSONObject l = leads.optJSONObject(i);
        Vehicle v = new Vehicle();
        v.x = (float) l.optDouble("d") + RADAR_TO_CAMERA;
        v.y = (float) l.optDouble("y");
        v.vRel = (float) l.optDouble("v");
        v.accel = (float) l.optDouble("a", 0);
        v.radar = l.optInt("r", 1) != 0;
        v.id = l.optInt("i", -1);
        v.lead = i == 0;
        if (v.lead) {
          f.lead = v;
          if (f.stockLeadKind != 0 && Math.abs(f.stockLeadDist + RADAR_TO_CAMERA - v.x) < Math.max(6f, 0.2f * v.x)) v.kind = f.stockLeadKind;
        }
        add(f, v);
      }
    }
    // radard 차로별 목록이 있으면 liveTracks 대신 쓴다(가려진 물체·경로 겹침을 radard 가 걸러 둠).
    JSONArray rl = o.optJSONArray("rl");
    if (rl != null && rl.length() > 0) laneLeadsSeen = true;
    if (rl != null && laneLeadsSeen) {
      for (int i = 0; i < rl.length(); i++) {
        JSONArray t = rl.optJSONArray(i);
        if (t == null || t.length() < 6) continue;
        Vehicle v = new Vehicle();
        v.rlane = t.optInt(0, 9);
        v.id = t.optInt(1, -1);
        v.x = (float) t.optDouble(2) + RADAR_TO_CAMERA;
        v.y = (float) t.optDouble(3);
        v.vRel = (float) t.optDouble(4);
        v.cutin = t.optInt(5, 0) != 0;
        v.radar = true;
        add(f, v);
      }
    }
    JSONArray tr = rl != null && laneLeadsSeen ? null : o.optJSONArray("tracks");
    if (tr != null) {
      for (int i = 0; i < tr.length(); i++) {
        JSONArray t = tr.optJSONArray(i);
        Vehicle v = new Vehicle();
        v.id = t.optInt(0);
        v.x = (float) t.optDouble(1) + RADAR_TO_CAMERA;
        v.y = (float) t.optDouble(2);
        v.vRel = (float) t.optDouble(3);
        v.radar = true;
        add(f, v);
      }
    }
    JSONArray vis = o.optJSONArray("vis");
    if (vis != null) {
      for (int i = 0; i < vis.length(); i++) {
        JSONArray t = vis.optJSONArray(i);
        Vehicle v = new Vehicle();
        v.x = (float) t.optDouble(0);
        v.y = (float) t.optDouble(1);
        v.vRel = (float) t.optDouble(2) - f.speed;
        v.vision = true;
        add(f, v);
      }
    }
  }

  private static void add(Frame f, Vehicle v) {
    if (!(v.x > 0.5f && v.x < 160f) || Math.abs(v.y) > 25f) return;
    if (v.id >= 0) {
      // 레이더 트랙 번호가 같으면 거리와 상관없이 같은 차(선행차 ↔ 차로별 목록).
      for (Vehicle o : f.vehicles) {
        if (o.id == v.id && o.radar) { merge(o, v); return; }
      }
    }
    for (Vehicle o : f.vehicles) {
      // 먼 거리일수록 비전 거리 오차가 커서 같은 차가 두 대로 보이지 않게 거리 비례로 넓힌다.
      if (Math.abs(o.x - v.x) < Math.max(4.5f, 0.15f * v.x) && Math.abs(o.y - v.y) < 1.8f) {
        merge(o, v);
        return;
      }
    }
    f.vehicles.add(v);
  }

  /** 먼저 들어온(우선순위 높은) o 에 v 의 출처·번호·차로 정보를 더한다. 위치는 o 를 쓴다. */
  private static void merge(Vehicle o, Vehicle v) {
    o.radar |= v.radar;
    o.vision |= v.vision;
    if (o.id < 0) o.id = v.id;
    if (o.rlane == 9) o.rlane = v.rlane;
    o.cutin |= v.cutin;
  }
}
