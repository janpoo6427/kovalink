package kr.geniu.id4bev;

import java.util.ArrayList;
import java.util.List;

/**
 * 화면에 그릴 상태. 20Hz로 들어오는 프레임을 60fps 렌더링 사이사이에 부드럽게 따라간다.
 *
 * 프레임을 그대로 그리면 차량·차선이 20Hz로 툭툭 끊기고, 차가 트랙에 들어오고 나갈 때
 * 순간적으로 생기거나 사라진다. 그래서 위치는 지수 평활로 목표값을 따라가게 하고,
 * 차량은 나타날 때·사라질 때 투명도를 서서히 바꾼다.
 */
final class World {

  static final class Obj {
    float x, y, vRel, heading, alpha, brake;
    /** 끼어들기 표시 정도(0~1, radard leadsCutIn). */
    float cut;
    /** radard 가 나눈 차로(-1 왼쪽, 0 내 차로, 1 오른쪽, 9 모름). */
    int rlane = 9;
    /** 앞뒤 상대속도 추정[m/s], 마지막 목표 x, 놓친 뒤 관성으로 움직인 시간[s]. */
    float vx, tx, coast;
    int id = -1, kind, lane;
    /** 관측이 이어진 새 프레임 수. 앞 레이더 트랙(선행차 아님)은 CONFIRM 번 넘게 이어져야 보인다(잠깐 튀는 트랙). */
    int hits;
    /** 이번 프레임에 이어진 관측이 앞 레이더 트랙뿐인가(선행차·비전·후측방이 아님). */
    boolean trackOnly;
    boolean lead, matched;
    /** 후측방 레이더 물체(옆 차로), 그중 경고만 있어 추정 위치에 둔 차. */
    boolean side, estimated;
    /** 마주 오는 차(지면 속도가 자차와 반대 방향). 그릴 때 180° 돌린다. */
    boolean oncoming;
    /** 사각지대 경고 강조(0~1, 테슬라처럼 빨갛게 칠한다). */
    float danger;
    /** 카메라 영상에서 알아낸 도장색(선형)과 모양(sedan, car, bus, truck). 모르면 null. 뒤로 지나가도 그대로 남는다. */
    float[] paint;
    String shape;
    /** 모양을 모를 때 모형을 고르는 번호(차마다 다르고 사라질 때까지 같다). */
    final int look = ++looks;
    private static int looks;
    /** 영상으로 보아 마주 선 차(반대 차로에 멈췄거나 천천히 지나가 속도로는 알 수 없는 차). */
    boolean facing;
  }

  /** 차선 4개(0 바깥좌, 1 자차좌, 2 자차우, 3 바깥우), 경계 2개, 경로. y 오른쪽 +. */
  final float[][] laneX = new float[4][], laneY = new float[4][];
  final float[] laneConf = new float[4];
  final float[][] edgeX = new float[2][], edgeY = new float[2][];
  final float[] edgeStd = new float[2];
  float[] pathX, pathY;
  /** 경로 띠가 끝나는 앞 거리[m]. 선행차가 있으면 그 차 뒤에서 끝난다(테슬라처럼). */
  float pathEnd = 999f;

  final List<Obj> objs = new ArrayList<>();
  Frame last;
  float speed, steer;
  float pathAlpha;
  /** 화면 밝기(0 밤 ~ 1 낮). 렌더러가 날씨·시간대로 정하고 HUD 가 글자색을 맞춘다. */
  volatile float daylight;
  /** 리얼리티뷰(3D 장면)가 지금 보이는가. HUD 가 카드·상태 줄을 감춘다. */
  volatile boolean reality;
  /** 실제 그리기 속도[fps](상태 줄 표시용). */
  volatile float fps;
  /** 경로 색 모드(0~1 로 서서히): rainbow 롱컨까지 작동, green 상시조향만. */
  float rainbow, green;
  // ---- 깜빡이 뜻(차선 변경·회전·유턴) ----
  // 차는 깜빡이가 켜졌다는 것만 알려 준다. 그래서 내비 회전 안내·차로 안내, 옆이 중앙선인지,
  // 깜빡이를 켠 뒤 실제로 돈 각도로 짐작한다(classifyBlinker).
  static final int LANE = 0, TURN = 1, UTURN = 2;
  /** 쪽별(0 왼쪽, 1 오른쪽) 지금 깜빡이 뜻. 한 번 회전·유턴으로 보면 깜빡이를 끌 때까지 내려가지 않는다. */
  final int[] blinkIntent = new int[2];
  /** 쪽별·모양별(LANE, TURN, UTURN) 화살표 투명도. 뜻이 바뀌면 서서히 바뀐다. */
  final float[][] blinkShape = new float[2][3];
  /** 회전 화살표가 꺾이기 시작하는 앞 거리[m](모델 x). */
  final float[] turnAt = {20f, 20f};
  /** 깜빡이를 켠 뒤 그쪽으로 돈 각도[rad]. 화살표는 남은 각도만큼만 꺾는다. */
  final float[] turned = new float[2];
  private final float[] blinkOff = {99f, 99f};
  /** 왜 그렇게 봤는지(상태 줄 디버그용). */
  final String[] intentWhy = {"", ""};
  // ---- openpilot 차선변경(modelV2.meta) ----
  /** 마지막으로 받은 상태(Frame.lcState: 0 없음 1 준비 2 진행 3 마무리)와 쪽(0 왼쪽, 1 오른쪽, -1 없음). */
  volatile int lcState, lcSide = -1;
  /** 끼어드는 차 가운데 가장 가까운 차의 거리[m](앞 범퍼 기준), 없으면 -1. HUD(다른 스레드)가 읽는다. */
  volatile float cutinDist = -1f;
  /** 쪽별 "준비"(운전자 확인·사각지대 대기) 정도, "진행·마무리"(openpilot 이 핸들을 돌리는 중) 정도. 0~1. */
  final float[] lcWait = new float[2], lcRun = new float[2];

  /** 주차(P) 정도 0~1. 카메라를 자차 가까이로 돌리고 주차 칸을 그린다. */
  float park;
  private final float[] bsd = new float[2];

  // ---- 주행 모델 계획(Frame.Model) ----
  /** 모델 정지 지점의 까닭: 앞차 뒤, 내비 신호(적색·좌회전 대기) 근처, 그 밖(신호·정지선·횡단보도로 본 것). */
  static final int STOP_LEAD = 1, STOP_LIGHT = 2, STOP_MODEL = 3;
  /** 계획 속도가 이 아래로 내려가는 곳을 정지 지점으로 본다[m/s]. */
  static final float STOP_V = 0.5f;
  /** 모델 정지 지점 앞 거리[m](평활), 보이는 정도(0~1), 까닭. */
  float stopX = -1f, stopAlpha;
  int stopWhy;
  /** 정지 지점을 처음 본 뒤 지난 시간[s](깜빡이듯 한 프레임만 나오는 것은 그리지 않는다). */
  private float stopSeen;
  /** 경로 점(pathX 자리)마다 계획 속도[m/s](평활). 모델 정보가 없으면 null. */
  float[] planV;
  /** 모델이 예측한 앞차 위치(0~10 초, 2 초 간격)와 보이는 정도. */
  float[] leadPredX, leadPredY;
  float leadPredAlpha;

  float bsdL() { return bsd[0]; }
  float bsdR() { return bsd[1]; }

  /**
   * 앞 레이더와 후측방 레이더 사이 사각(자차 옆 몇 m)을 지나는 차는 1~2초 동안 어느 쪽에도 안 잡힌다.
   * 그 구간에서 놓친 옆 차로 차는 마지막 상대속도로 이 시간까지 계속 움직여 반대쪽 레이더에 이어지게 한다.
   */
  private static final float COAST_MAX = 3f;
  /** 앞 레이더 트랙이 보이기 시작하는 관측 수(20 Hz 4 프레임 = 0.2 초). */
  private static final int CONFIRM = 4;

  /** dt 동안 목표 프레임 쪽으로 움직인다. */
  void update(Frame f, float dt) {
    if (f == null) return;
    Frame prev = last;
    last = f;
    // 새 20Hz 프레임이면 이전 프레임과의 시간 간격(상대속도 추정용). 같은 프레임을 다시 그리는 중이면 0.
    float fdt = prev != null && prev != f ? (float) (f.t - prev.t) : 0f;
    float k = 1f - (float) Math.exp(-dt / 0.10f);     // 위치 평활 시정수 0.1 s
    float kf = 1f - (float) Math.exp(-dt / 0.25f);    // 투명도 시정수 0.25 s

    speed = f.speed;
    steer += (f.steer - steer) * k;

    // 차선 변경: 선을 넘는 1~2초 동안 모델의 차선 확률이 0.9 → 0.01~0.3 으로 떨어진다(출근 주행 12구간 확인).
    // 확률은 오를 때 0.25 s, 내릴 때 2 s 로 따라가 잠깐 떨어져도 선을 유지한다. 넘은 뒤 차선 번호는 모델이
    // 0.4 s 동안 보간하며 한 칸 밀어서(모든 선이 옆으로 2 m 남짓 미끄러짐) 프레임 비교로는 잡히지 않는다.
    float kRise = kf, kFall = 1f - (float) Math.exp(-dt / 2.0f);
    for (int i = 0; i < 4; i++) {
      Frame.Line l = i < f.lanes.size() ? f.lanes.get(i) : null;
      if (f.gatewayFrame && l == null) { laneX[i] = null; laneY[i] = null; laneConf[i] = 0; }
      float target = l == null ? 0 : l.conf;
      laneConf[i] += (target - laneConf[i]) * (target > laneConf[i] ? kRise : kFall);
      if (l != null) {
        laneX[i] = follow(laneX[i], l.x, k);
        laneY[i] = follow(laneY[i], l.y, k);
      }
    }
    for (int i = 0; i < 2; i++) {
      Frame.Line l = i < f.edges.size() ? f.edges.get(i) : null;
      if (f.gatewayFrame && l == null) { edgeX[i] = null; edgeY[i] = null; edgeStd[i] = Float.POSITIVE_INFINITY; }
      if (l != null) {
        edgeStd[i] = l.conf;
        edgeX[i] = follow(edgeX[i], l.x, k);
        edgeY[i] = follow(edgeY[i], l.y, k);
      }
    }
    if (f.gatewayFrame && f.path == null) { pathX = null; pathY = null; }
    if (f.path != null) {
      pathX = follow(pathX, f.path.x, k);
      pathY = follow(pathY, f.path.y, k);
    }
    updateModel(f, k, kf, dt);
    boolean lon = f.longitudinalShown(), lat = f.lateralShown();
    // Unknown gateway control loses its emphasis immediately, not after a fade.
    // Longitudinal-only control must never imply lateral path activation.
    if (f.gatewayFrame && !f.latActiveKnown) pathAlpha = 0f;
    else pathAlpha += ((lat ? 1f : 0f) - pathAlpha) * kf;
    if (f.gatewayFrame && !f.longActiveKnown) rainbow = 0f;
    else rainbow += ((lon ? 1f : 0f) - rainbow) * kf;
    if (f.gatewayFrame && !f.latActiveKnown) green = 0f;
    else green += ((lat && !lon ? 1f : 0f) - green) * kf;
    lcState = f.lcState;
    lcSide = f.lcState > 0 && (f.lcDir == 1 || f.lcDir == 2) ? f.lcDir - 1 : -1;
    for (int s = 0; s < 2; s++) {
      lcWait[s] += ((lcSide == s && lcState == 1 ? 1f : 0f) - lcWait[s]) * kf;
      lcRun[s] += ((lcSide == s && lcState >= 2 ? 1f : 0f) - lcRun[s]) * kf;
    }
    updateBlinkIntent(f, dt, fdt, kf);
    park += (("P".equals(f.gear) ? 1f : 0f) - park) * (1f - (float) Math.exp(-dt / 0.6f));
    bsd[0] += ((f.bsdL ? 1f : 0f) - bsd[0]) * kf;
    bsd[1] += ((f.bsdR ? 1f : 0f) - bsd[1]) * kf;

    for (Obj o : objs) o.matched = false;
    for (Frame.Vehicle v : f.vehicles) {
      // 후측방 물체는 좌우를 옆 차로 중앙에 맞춘다(레이더 좌우 값은 차로 구분 정도로만 믿는다).
      float vy = f.gatewayFrame ? v.y : v.side ? laneCenter(v.lane, v.x) : keepInLane(v);
      // 경고만 있어 둔 추정 차: 그쪽 옆에 실제로 잡힌 차(사각을 지나 관성으로 움직이는 차 포함)가 있으면 두지 않는다.
      if (v.estimated && realBeside(v.lane)) continue;
      Obj best = match(v, vy);
      if (best == null) {
        best = new Obj();
        best.x = v.x; best.y = vy;
        best.alpha = 0;
        best.side = v.side;
        best.tx = v.x;
        best.vx = v.side ? 0f : v.vRel;
        objs.add(best);
      }
      if (best.side != v.side) best.tx = v.x;   // 다른 레이더로 넘어온 첫 프레임
      if (fdt > 0f && fdt < 0.5f) {
        // 앞 레이더·비전은 상대속도가 있고, 후측방 물체는 위치 변화로 구한다.
        if (!v.side) best.vx = v.vRel;
        else if (!v.estimated) best.vx += (Math.max(-15f, Math.min(15f, (v.x - best.tx) / fdt)) - best.vx) * 0.2f;
        best.tx = v.x;
      }
      best.side = v.side;
      best.coast = 0f;
      best.matched = true;
      if (fdt > 0f) best.hits++;
      best.trackOnly = v.id >= 0 && !v.lead && !v.vision && !v.side;
      if (v.id >= 0) best.id = v.id;
      best.x += (v.x - best.x) * k;
      best.y += (vy - best.y) * k;
      best.lane = v.lane;
      best.estimated = v.estimated;
      best.vRel = v.vRel;
      best.lead = v.lead;
      // 지면 속도 = 자차 속도 + 상대속도. 반대 방향으로 4 m/s 넘게 오면 마주 오는 차, -1 m/s 위로 오면 풀린다.
      if (v.side || f.speed < 3f) best.oncoming = false;
      else {
        float ground = f.speed + v.vRel;
        if (ground < -4f) best.oncoming = true;
        else if (ground > -1f) best.oncoming = false;
      }
      // 앞차가 세게 감속하면 브레이크등(레이더 선행차만 가속도가 있다)
      best.brake += ((v.lead && v.accel < -1.2f ? 1f : 0f) - best.brake) * kf;
      best.cut += ((v.cutin ? 1f : 0f) - best.cut) * kf;
      best.rlane = v.rlane;
      if (v.kind != 0) best.kind = v.kind;
    }
    dropOverlaps();
    for (int i = objs.size() - 1; i >= 0; i--) {
      Obj o = objs.get(i);
      boolean coasting = !o.matched && !o.estimated && o.coast < COAST_MAX && Math.abs(o.vx) > 0.5f
          && Math.abs(o.y) > 2f && o.x > Frame.REAR_BUMPER - 8f && o.x < 10f;
      if (coasting) {
        o.coast += dt;
        o.x += o.vx * dt;
      } else {
        boolean shown = o.matched && (!o.trackOnly || o.hits >= CONFIRM || o.alpha > 0.5f);
        o.alpha += ((shown ? (o.estimated ? 0.5f : 1f) : 0f) - o.alpha) * kf;
      }
      if (!o.matched) { o.lead = false; o.cut += (0f - o.cut) * kf; }
      if (!o.matched && o.alpha < 0.02f) { objs.remove(i); continue; }
      float target = laneHeading(o.x);
      o.heading += (target - o.heading) * k;
      // 사각지대 경고가 켜진 쪽 옆 차로의 자차 옆~뒤 차는 빨갛게
      int sd = o.side ? (o.lane < 0 ? 0 : 1) : (o.y < 0 ? 0 : 1);
      boolean inZone = o.x < 3f && o.x > Frame.REAR_BUMPER - 14f
          && (o.side || (Math.abs(o.y) > 1.8f && Math.abs(o.y) < 5.5f));
      o.danger += ((inZone && bsd[sd] > 0.3f ? 1f : 0f) - o.danger) * kf;
    }
    float cd = -1f;
    for (Obj o : objs) {
      if (o.cut > 0.5f && o.alpha > 0.5f && !o.side) {
        float d = o.x - Frame.RADAR_TO_CAMERA;
        if (cd < 0f || d < cd) cd = d;
      }
    }
    cutinDist = cd;
    // 경로는 선행차(마주 오는 차 제외) 뒤 1 m 에서 끝난다. 멀어질 땐 빨리, 가까워질 땐 위치 평활대로.
    float endTarget = 999f;
    for (Obj o : objs) if (o.lead && !o.oncoming && o.alpha > 0.3f && o.x > 4f) endTarget = Math.min(endTarget, o.x - 1f);
    if (endTarget > 900f) pathEnd += (endTarget - pathEnd) * kf;
    else if (pathEnd > 900f || Math.abs(endTarget - pathEnd) > 20f) pathEnd = endTarget;
    else pathEnd += (endTarget - pathEnd) * k;
  }

  /**
   * 이 관측을 이을 물체. 같은 레이더 트랙 id → 가까운 것(앞뒤 5 m·좌우 1.8 m 를 합쳐 1 안) →
   * 앞·후측방 레이더 넘김(handover) → 레이더 트랙 id 가 바뀐 같은 차(앞뒤 5.5 m 또는 거리 15%, 좌우 1.6 m 안).
   */
  private Obj match(Frame.Vehicle v, float vy) {
    Obj best = null;
    float bestD = 1e9f;
    for (Obj o : objs) {
      if (o.matched) continue;
      if (v.id >= 0 && o.id == v.id && o.side == v.side) return o;
      float d;
      if (o.side == v.side) d = Math.abs(o.x - v.x) / 5f + Math.abs(o.y - vy) / 1.8f;
      else if (handover(o, v, vy)) d = 0.5f + Math.abs(o.y - vy) / 4.4f;
      else continue;
      if (d < 1f && d < bestD) { best = o; bestD = d; }
    }
    if (best != null) return best;
    float gx = Math.max(5.5f, 0.15f * Math.abs(v.x));
    for (Obj o : objs) {
      if (o.matched || o.side != v.side || o.estimated != v.estimated || o.alpha < 0.1f) continue;
      float dx = Math.abs(o.x - v.x), dy = Math.abs(o.y - vy);
      if (dx < gx && dy < 1.6f && dx / gx + dy / 1.6f < bestD) { best = o; bestD = dx / gx + dy / 1.6f; }
    }
    return best;
  }

  /**
   * 앞 레이더와 후측방 레이더가 같은 차를 넘겨받는가. 앞 레이더는 옆 차를 자차 앞 6 m 쯤부터 잡고, 후측방 레이더 위치는
   * 넘겨줄 때 앞 레이더보다 4~8 m 뒤로 나온다(000001b8 주행에서 넘김 8건: 앞 - 후측방 4.4~7.8 m).
   * 그래서 같은 쪽 옆 차로에서 앞 레이더 위치가 후측방 위치보다 3 m 뒤 ~ 9 m 앞이면 같은 차로 본다. 뒤로 빠지는 차는 거꾸로.
   */
  private static boolean handover(Obj o, Frame.Vehicle v, float vy) {
    if (o.estimated || v.estimated || Math.abs(o.y - vy) > 2.4f) return false;
    float sx = o.side ? o.x : v.x, fx = o.side ? v.x : o.x, fy = o.side ? vy : o.y;
    int lane = o.side ? o.lane : v.lane;
    if (Math.abs(fy) < 1.5f || Math.abs(fy) > 5.8f || Math.signum(fy) != lane) return false;
    return Frame.handoverGap(fx - sx, false);
  }

  /** lane 쪽(-1 왼쪽, 1 오른쪽) 옆 차로에 실제로 잡힌 차(뒤 끝이 자차 뒤 16 m ~ 앞 3 m)가 있나(사라지는 중인 것은 빼고). */
  private boolean realBeside(int lane) {
    for (Obj o : objs) {
      if (o.estimated || o.alpha < 0.3f) continue;
      boolean beside = o.side ? o.lane == lane : (Math.signum(o.y) == lane && Math.abs(o.y) > 1.8f && Math.abs(o.y) < 5.8f);
      if (beside && o.x > Frame.REAR_BUMPER - 16f && o.x < 3f) return true;
    }
    return false;
  }

  /**
   * 겹친 두 물체는 같은 차다(앞뒤 4.4 m·좌우 1.5 m 안에는 차 두 대가 있을 수 없다). 이번에 관측이 이어진 것,
   * 앞 레이더 것, 더 진한 것을 남기고 다른 하나는 바로 지운다(사라지며 잠깐 두 대로 보이지 않게).
   */
  private void dropOverlaps() {
    for (int i = objs.size() - 1; i >= 0; i--) {
      Obj a = objs.get(i);
      for (int j = 0; j < objs.size(); j++) {
        Obj b = objs.get(j);
        if (b == a || b.alpha < 0.05f || a.alpha < 0.05f) continue;
        if (Math.abs(a.x - b.x) >= 4.4f || Math.abs(a.y - b.y) >= 1.5f) continue;
        float ra = rank(a), rb = rank(b);
        if (ra < rb || (ra == rb && i > j)) { objs.remove(i); break; }
      }
    }
  }

  private static float rank(Obj o) {
    return (o.matched ? 4f : 0f) + (o.estimated ? 0f : 2f) + (o.side ? 0f : 1f) + o.alpha * 0.5f;
  }

  /**
   * 모델 계획: 경로 점마다 계획 속도, 정지 지점과 그 까닭, 앞차 예측 위치.
   * 앞차 뒤에 서는 것은 경로가 그 차 뒤에서 끝나는 것으로 이미 보이므로 까닭만 적는다(그림은 렌더러가 고른다).
   */
  private void updateModel(Frame f, float k, float kf, float dt) {
    Frame.Model m = f.model;
    float target = -1f;
    if (m != null && m.pv != null && f.path != null && m.pv.length == f.path.x.length) {
      planV = follow(planV, m.pv, k);
      target = stopPoint(f.path.x, m.pv);
    } else {
      planV = null;
    }
    boolean show = target > 2f;
    stopSeen = show ? stopSeen + dt : 0f;
    if (show && stopSeen > 0.15f) {
      if (stopAlpha < 0.05f || Math.abs(target - stopX) > 25f) stopX = target;
      else stopX += (target - stopX) * k;
      stopWhy = stopReason(f, target);
    }
    stopAlpha += ((show && stopSeen > 0.15f ? 1f : 0f) - stopAlpha) * kf;
    boolean lead = m != null && m.leadX != null && (m.leadProb == null || m.leadProb[0] > 0.5f);
    if (lead) {
      leadPredX = follow(leadPredX, m.leadX, k);
      leadPredY = follow(leadPredY, m.leadY, k);
    }
    leadPredAlpha += ((lead ? 1f : 0f) - leadPredAlpha) * kf;
  }

  /** 계획 속도가 STOP_V 아래로 처음 내려가는 앞 거리[m](점 사이는 직선 보간). 없으면 -1, 이미 서 있으면 0. */
  static float stopPoint(float[] px, float[] pv) {
    int n = Math.min(px.length, pv.length);
    for (int i = 0; i < n; i++) {
      if (pv[i] >= STOP_V) continue;
      if (i == 0) return 0f;
      float t = (pv[i - 1] - STOP_V) / Math.max(1e-3f, pv[i - 1] - pv[i]);
      return px[i - 1] + (px[i] - px[i - 1]) * t;
    }
    return -1f;
  }

  private int stopReason(Frame f, float x) {
    for (Obj o : objs) {
      if (o.lead && !o.oncoming && o.alpha > 0.3f && o.x > x - 2f && o.x - x < 12f) return STOP_LEAD;
    }
    Frame.Nav n = f.navShown();
    if (n != null && !n.light.isEmpty() && !"green".equals(n.light) && n.lightDist > 0 && Math.abs(n.lightDist - x) < 30f) {
      return STOP_LIGHT;
    }
    return STOP_MODEL;
  }

  /**
   * 깜빡이 뜻을 정하고 모양별 투명도를 따라가게 한다.
   * 깜빡이가 2.5 초 넘게 꺼져 있으면 새로 판단한다(깜빡임 사이 꺼진 순간은 무시).
   */
  private void updateBlinkIntent(Frame f, float dt, float fdt, float kf) {
    for (int s = 0; s < 2; s++) {
      // openpilot 이 이쪽으로 차선을 바꾸는 중이면 깜빡이가 꺼진 순간에도 차선 변경 화살표를 둔다.
      boolean opLc = lcSide == s;
      boolean on = (s == 0 ? f.blinkL : f.blinkR) || opLc;
      blinkOff[s] = on ? 0f : blinkOff[s] + dt;
      if (blinkOff[s] > 2.5f) { blinkIntent[s] = LANE; turned[s] = 0f; intentWhy[s] = ""; }
      // livePose 요레이트는 오른쪽 + (녹화 로그에서 경로가 오른쪽으로 휠 때 +). 왼쪽 깜빡이는 왼쪽으로 돈 각도를 센다.
      // 교차로 회전·유턴은 느리게 돈다. 빠를 때(램프·굽은 길) 돈 각도는 세지 않는다.
      float kph = f.speed * 3.6f;
      if (kph > 50f) turned[s] = 0f;
      else if (blinkOff[s] < 2.5f && kph < 35f && fdt > 0f && fdt < 0.5f)
        turned[s] = Math.max(0f, turned[s] + (s == 0 ? -f.yaw : f.yaw) * fdt);
      turnAt[s] = Math.max(3f, turnAt[s] - f.speed * dt);   // 다가가는 만큼 꺾이는 곳이 가까워진다
      if (opLc) {
        // openpilot 차선변경은 속도가 있을 때만 걸리니 회전·유턴일 수 없다.
        blinkIntent[s] = LANE;
        intentWhy[s] = "오픈파일럿";
      } else if (on) {
        int k = classifyBlinker(f, s);
        if (k > blinkIntent[s]) blinkIntent[s] = k;
      }
      for (int k = 0; k < 3; k++) {
        float target = on && blinkIntent[s] == k ? 1f : 0f;
        // 깜빡임 사이(0.4 s 꺼짐)에도 화살표가 깜빡이지 않게, 꺼질 때는 0.8 s 기다린다
        if (!on && blinkOff[s] < 0.8f && blinkIntent[s] == k) target = 1f;
        blinkShape[s][k] += (target - blinkShape[s][k]) * kf;
      }
    }
  }

  /** 깜빡이 한쪽(s 0 왼쪽, 1 오른쪽)의 뜻: LANE, TURN, UTURN. turnAt 도 정한다. */
  private int classifyBlinker(Frame f, int s) {
    boolean left = s == 0;
    float kph = f.speed * 3.6f;
    Guide.Tbt t = f.tbt;
    // 내비 회전 안내가 이쪽인가(거리 m, 아니면 -1)
    int tbtDist = -1;
    boolean tbtU = false;
    if (t != null && t.type >= 0 && t.dist > 0) {
      Guide.Kind k = Guide.kind(t.type);
      boolean same = left ? (k == Guide.Kind.LEFT || k == Guide.Kind.SHARP_LEFT || k == Guide.Kind.UTURN)
                          : (k == Guide.Kind.RIGHT || k == Guide.Kind.SHARP_RIGHT);
      if (same) { tbtDist = t.dist; tbtU = k == Guide.Kind.UTURN; }
    }
    // 지금 차로의 Tmap 차로 안내 비트(1 유턴 2 좌 4 좌측 8 직진 16 우측 32 우), 모르면 -1
    int bits = -1, cur = -1, total = -1;
    if (t != null && t.laneTurn.length > 0) {
      int nl = t.laneTurn.length;
      cur = t.laneCurrent >= 1 && t.laneCurrent <= nl ? t.laneCurrent : -1;
      int[] est = estimateLane();
      if (cur < 0 && est != null && est[1] == nl) cur = est[0];
      if (cur >= 1) { bits = t.laneTurn[cur - 1]; total = nl; }
    }
    if (total < 0) { int[] est = estimateLane(); if (est != null) { cur = est[0]; total = est[1]; } }
    boolean edgeLane = cur >= 1 && (left ? cur == 1 : cur == total);   // 맨 왼쪽(오른쪽) 차로

    int kind = LANE;
    String why = "";
    float at = Float.NaN;
    // 1) 실제로 돈 각도: 차선 변경은 10° 남짓이라 35° 넘게 돌면 회전, 110° 넘으면 유턴
    if (turned[s] > 1.9f) { kind = UTURN; why = "돈 각도"; at = 3f; }
    else if (turned[s] > 0.6f) { kind = TURN; why = "돈 각도"; at = 3f; }
    // 2) 느린 속도에서 핸들을 크게 꺾음(왼쪽 +)
    else if (kph < 30f && (left ? f.steer : -f.steer) > 120f) { kind = TURN; why = "핸들"; at = 4f; }
    // 3) 지금 차로가 회전 전용(그쪽 회전 비트만, 직진 없음)
    else if (bits > 0 && (bits & 8) == 0 && (left ? (bits & 3) != 0 : (bits & 32) != 0)) {
      kind = left && ((bits & 2) == 0 || tbtU) ? UTURN : TURN; why = "회전 차로";
    }
    // 4) 왼쪽이 중앙선(황색 복선)이면 왼쪽으로 차선을 바꿀 수 없다
    else if (left && f.laneTypeL == 8 && laneConf[1] > 0.5f) { kind = tbtU || (bits > 0 && (bits & 1) != 0 && (bits & 2) == 0) ? UTURN : TURN; why = "중앙선"; }
    // 5) 이쪽 회전 안내가 가깝고, 맨 끝 차로이거나 아주 가까움
    else if (tbtDist > 0 && ((tbtDist < 150 && edgeLane) || (tbtDist < 50 && kph < 35f))) { kind = tbtU ? UTURN : TURN; why = "내비 " + tbtDist + "m"; }
    // 6) 오른쪽 끝 차로에서 느리게: 우회전(오른쪽 차로가 없고 연석이 가깝다)
    else if (!left && kph < 30f && laneConf[3] < 0.3f && edgeX[1] != null && edgeStd[1] < 1f && laneX[2] != null
        && sample(edgeX[1], edgeY[1], 8f) - sample(laneX[2], laneY[2], 8f) < 1.5f) { kind = TURN; why = "오른쪽 끝"; }

    if (kind != LANE) {
      // 꺾이는 곳: 내비 회전 지점 → 신호 정지선 너머 → 기본 18 m
      if (Float.isNaN(at) && tbtDist > 0 && tbtDist < 120) at = tbtDist + Frame.RADAR_TO_CAMERA;
      Frame.Nav n = f.navShown();
      if (Float.isNaN(at) && n != null && !n.light.isEmpty() && n.lightDist > 0 && n.lightDist < 80) at = n.lightDist + 10f;
      if (Float.isNaN(at)) at = 18f;
      turnAt[s] = Math.max(3f, Math.min(45f, at));
      if (kind > blinkIntent[s]) intentWhy[s] = why;
    }
    return kind;
  }

  /**
   * 왼쪽부터 몇 번째 차로인지와 전체 차로 수 추정 {현재, 전체}, 모르면 null.
   * 도로 경계에서 자차선까지 거리를 차로 폭으로 나눈다(출근 주행에서 순정 카메라 선 종류·옆 레이더와 맞았다).
   */
  int[] estimateLane() {
    if (laneX[1] == null || laneX[2] == null || laneConf[1] < 0.5f || laneConf[2] < 0.5f) return null;
    if (edgeX[0] == null || edgeX[1] == null || edgeStd[0] > 1.5f || edgeStd[1] > 1.5f) return null;
    float l1 = sample(laneX[1], laneY[1], 8f), l2 = sample(laneX[2], laneY[2], 8f), w = l2 - l1;
    if (w < 2.6f || w > 4.4f) return null;
    float eL = sample(edgeX[0], edgeY[0], 8f), eR = sample(edgeX[1], edgeY[1], 8f);
    int left = (int) Math.floor((l1 - eL) / w + 0.25f), right = (int) Math.floor((eR - l2) / w + 0.25f);
    if (left < 0 || right < 0 || left + right > 8) return null;
    return new int[]{left + 1, left + right + 1};
  }

  /** 옆 차로(lane -1 왼쪽, +1 오른쪽) 중앙의 y. 바깥 차선이 안 보이면 차로 폭 3.5 m 로 둔다. */
  /**
   * radard 가 나눈 차로가 있으면 앞차 좌우를 그 차로 안(중앙 ±1.3 m)에 둔다. 먼 거리에서 레이더 좌우가 흔들리거나
   * 굽은 길에서 직선 좌표 그대로 그려 옆 차로로 보이는 것을 막는다. 끼어드는 차는 선을 넘어오는 중이라 그대로 둔다.
   * 차선을 잘 못 볼 때(확률 0.5 미만)와 자차 차선변경 중에도 그대로.
   */
  private float keepInLane(Frame.Vehicle v) {
    // 자차가 차선을 바꾸는 동안엔 모델 차선 번호와 radard 경로 기준이 잠깐 어긋나서 맞추지 않는다.
    if (v.rlane == 9 || v.cutin || v.x < 3f || lcSide >= 0) return v.y;
    if (v.rlane < -1 || v.rlane > 1) return v.y;
    int a = v.rlane + 1, b = v.rlane + 2;   // 그 차로 왼쪽·오른쪽 선(0 바깥좌, 1 자차좌, 2 자차우, 3 바깥우)
    if (laneX[a] == null || laneX[b] == null || laneConf[a] < 0.5f || laneConf[b] < 0.5f) return v.y;
    float ya = sample(laneX[a], laneY[a], v.x), yb = sample(laneX[b], laneY[b], v.x);
    float w = yb - ya;
    if (!(w > 2.4f && w < 5f)) return v.y;
    float c = (ya + yb) / 2f;
    return Math.max(c - 1.3f, Math.min(c + 1.3f, v.y));
  }

  float laneCenter(int lane, float x) {
    int inner = lane < 0 ? 1 : 2, outer = lane < 0 ? 0 : 3;
    float xs = Math.max(0f, x);
    float in = laneX[inner] != null && laneConf[inner] > 0.2f ? sample(laneX[inner], laneY[inner], xs) : lane * 1.75f;
    float w = 3.5f;
    if (laneX[outer] != null && laneConf[outer] > 0.3f) {
      w = Math.abs(sample(laneX[outer], laneY[outer], xs) - in);
      w = Math.max(2.8f, Math.min(4.2f, w));
    }
    return in + lane * w / 2f;
  }

  /**
   * 옆·바로 뒤에 그릴 차가 있는지(카메라를 뒤로 올릴지 정할 때 쓴다). 앞 끝이 자차 뒤 범퍼 뒤 8 m 안인 차만 센다.
   * 뒤로 올린 카메라도 그보다 먼 곳은 화면 아래로 벗어나서, 먼 차 때문에 카메라를 움직여 봐야 보이지 않는다.
   * 사각지대 경고도 수십 m 뒤에서 빠르게 다가오는 차에 켜지므로 경고만으로는 움직이지 않는다(추정 차는 가까우니 센다).
   */
  float rearPresence() {
    float m = 0f;
    float near = Frame.REAR_BUMPER - 8f - Frame.CAR_LEN;
    for (Obj o : objs) if (o.side && o.x > near) m = Math.max(m, o.estimated ? 2f * o.alpha : o.alpha);
    return m;
  }

  /** x 지점의 차로 방향(rad, 왼쪽 회전 +). 자차선 두 줄의 기울기 평균. */
  float laneHeading(float x) {
    float sum = 0, n = 0;
    for (int i = 1; i <= 2; i++) {
      if (laneX[i] == null || laneConf[i] < 0.2f) continue;
      sum += slope(laneX[i], laneY[i], x);
      n++;
    }
    if (n == 0 && pathX != null) { sum = slope(pathX, pathY, x); n = 1; }
    // 모델 y 는 오른쪽 + 라서 왼쪽 회전(+)은 dy/dx 가 음수다.
    return n == 0 ? 0 : -(float) Math.atan(sum / n);
  }

  /** x 에서 선의 y 값(선 밖이면 끝값). */
  static float sample(float[] xs, float[] ys, float x) {
    if (xs == null) return 0;
    if (x <= xs[0]) return ys[0];
    for (int i = 1; i < xs.length; i++) {
      if (x <= xs[i]) {
        float t = (x - xs[i - 1]) / Math.max(1e-3f, xs[i] - xs[i - 1]);
        return ys[i - 1] + (ys[i] - ys[i - 1]) * t;
      }
    }
    return ys[ys.length - 1];
  }

  private static float slope(float[] xs, float[] ys, float x) {
    float a = sample(xs, ys, x - 3), b = sample(xs, ys, x + 3);
    return (b - a) / 6f;
  }

  private static float[] follow(float[] cur, float[] target, float k) {
    if (cur == null || cur.length != target.length) return target.clone();
    for (int i = 0; i < cur.length; i++) cur[i] += (target[i] - cur[i]) * k;
    return cur;
  }
}
