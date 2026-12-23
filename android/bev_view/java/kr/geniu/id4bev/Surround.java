package kr.geniu.id4bev;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;

/**
 * 카메라 영상에서 알아낸 주변(리얼리티뷰): 차·사람·신호등과, 건물·담·나무·기둥이 있는 땅의 격자.
 * 땅에 고정된 좌표(x 처음 앞, y 처음 오른쪽 [m])에 두고 자차가 그 안을 움직인다. 그래서 지나친 건물도 옆·뒤에 남는다.
 * 레이더가 이미 잡은 차는 새로 그리지 않고 그 차에 색과 모양만 입힌다.
 */
final class Surround {
  /** 영상에서 본 물체 하나. */
  static final class Seen {
    int id;
    /** car, bus, truck, person, rider, light */
    String kind;
    /** 자차 기준 중심(앞 +, 오른쪽 +), 길 방향[rad, 오른쪽 +], 차 높이[m]. */
    float x, y, heading, height;
    /** 길 방향으로 움직이는 속도[m/s], 마주 오면 -. 모르거나 거의 서 있으면 0. */
    float speed;
    float alpha;
    boolean oncoming;
    /** 도장색(선형), 모르면 null. */
    float[] color;
    /** 신호등 색 r, y, g 또는 빈 글자. */
    String signal = "";

    // 그리는 쪽에서 잇는 값: 땅 좌표, 나타난 정도
    float wx, wy, wh, shown;
    boolean fresh, known;
    /** 그릴 모형(Surround.shape). 경계에서 왔다 갔다 하지 않게 이어 간다. */
    String shape;
    /** 트럭으로 보였지만 낮아서 kind 를 car 로 둔 것(1톤 트럭이거나 승합차). */
    boolean lowTruck;
    /** 다른 차와 겹쳐 그리지 않는 동안 줄어드는 투명도. */
    float clear = 1f;
    /** 이 차를 잡고 있는 레이더 물체(그러면 따로 그리지 않는다). */
    World.Obj radar;
  }

  /**
   * 비동기 영상 인식 결과(콤마 20Hz 기본 프레임에 합성하는 2차 레이어).
   * 폰 내부 추론기 또는 외부(PC 등) UDP 5772 V1 패킷에서 들어온다.
   */
  static final class Overlay {
    long id = -1;
    long receivedMs;
    float[] pose;
    final List<Seen> seen = new ArrayList<>();
    float[][] cells;
    float[] yellow;
  }

  /** 격자 한 칸에 서 있는 것: 2 건물, 3 담, 4 울타리, 5 기둥, 8 나무·풀. 색은 선형. */
  static final class Cell {
    float x, y, h, alpha;
    int kind;
    float[] color;
    boolean fresh;
    // 그릴 모양(새 관측마다 다시 구한다)
    float top, r, g, b, sx, sy;
    final List<Cell> next = new ArrayList<>();
    boolean plant;
    /** 시점과 내 차 사이를 가려 낮춘 정도(0~1). */
    float low;
  }

  static final int BUILDING = 2, WALL = 3, FENCE = 4, POLE = 5, GREEN = 8;

  final List<Seen> objs = new ArrayList<>();
  private final HashMap<Long, Cell> cells = new HashMap<>();
  /** 도로 경계 밖에 차가 있는 쪽(0 왼쪽, 1 오른쪽)으로 노면을 더 펼 거리[m]. 중앙선 너머 반대 차로를 모델이 경계로 볼 때. */
  final float[] widen = new float[2];
  /** 땅 좌표에서 자차 자리와 방향(오른쪽 +). */
  float px, py, th;
  private Frame last;
  private Overlay lastOverlay;
  private final float[] yellow = new float[4];
  /** 지금 그리는 영상 인식 결과가 찍힌 순간의 자차(땅 좌표)와 그 시각(clock). */
  private final float[] base = new float[3];
  private double baseClock;
  /**
   * 최근 프레임마다 자차가 있던 곳 {x, y, 방향, 시각}. 속도·요레이트만 더한 값이라 영상 인식이 자리를 고쳐도 튀지 않는다.
   * 영상 인식은 늦게 끝나므로, 결과의 프레임 번호로 그 사진을 찍은 자리를 찾아 그 뒤에 움직인 만큼 옮긴다.
   */
  private static final int TRACK = 41;
  private final long[] trackId = new long[TRACK];
  private final double[][] track = new double[TRACK][4];
  private int tracked;
  private double ox, oy, oth, clock;
  private long visionId = -1;

  boolean empty() { return objs.isEmpty() && cells.isEmpty(); }

  /** 합성된 노란 차선 여부(0 바깥좌, 1 자차좌, 2 자차우, 3 바깥우). 0 보다 크면 노란 중앙선. */
  float yellowAt(int lane) {
    return lane >= 0 && lane < yellow.length ? yellow[lane] : 0f;
  }

  /** 속도·요레이트로 자차를 옮기고, 새 프레임이면 그 번호와 자리를 적어 둔다. */
  private void drive(Frame f, boolean fresh, float dt) {
    clock += dt;
    oth += f.yaw * dt;
    ox += f.speed * Math.cos(oth) * dt;
    oy += f.speed * Math.sin(oth) * dt;
    th += f.yaw * dt;
    px += f.speed * (float) Math.cos(th) * dt;
    py += f.speed * (float) Math.sin(th) * dt;
    if (!fresh || f.id < 0) return;
    // 번호가 돌아갔거나(콤마 재시작) 1초 넘게 빠졌다(다른 화면에 있었다): 이어지지 않으니 처음부터
    if (tracked > 0 && (f.id <= trackId[tracked - 1] || f.id - trackId[tracked - 1] > 20)) { tracked = 0; visionId = -1; }
    if (tracked == TRACK) {
      double[] old = track[0];
      System.arraycopy(track, 1, track, 0, TRACK - 1);
      System.arraycopy(trackId, 1, trackId, 0, TRACK - 1);
      track[--tracked] = old;
    }
    trackId[tracked] = f.id;
    double[] q = track[tracked++];
    q[0] = ox; q[1] = oy; q[2] = oth; q[3] = clock;
  }

  /** 프레임 id 뒤로 자차가 움직인 만큼 {앞, 오른쪽, 돈 각, 걸린 시간}(그때 자차 기준). 기록에 없으면(2초 넘게 늦음) null. */
  private float[] since(long id) {
    if (tracked == 0 || id < trackId[0]) return null;
    int i = tracked - 1;
    while (trackId[i] > id) i--;
    double[] a = track[i], b = i + 1 < tracked ? track[i + 1] : a;
    double k = b == a ? 0 : (id - trackId[i]) / (double) (trackId[i + 1] - trackId[i]);   // 빠진 프레임은 앞뒤 사이로
    double h = a[2] + (b[2] - a[2]) * k, dx = ox - a[0] - (b[0] - a[0]) * k, dy = oy - a[1] - (b[1] - a[1]) * k;
    double c = Math.cos(h), s = Math.sin(h);
    return new float[]{(float) (c * dx + s * dy), (float) (c * dy - s * dx), (float) (oth - h), (float) (clock - a[3] - (b[3] - a[3]) * k)};
  }

  /** 땅 좌표를 자차 기준 GL 좌표(x 앞, y 왼쪽)로. */
  void toCar(float wx, float wy, float[] out) {
    float c = (float) Math.cos(th), s = (float) Math.sin(th), dx = wx - px, dy = wy - py;
    out[0] = c * dx + s * dy;
    out[1] = s * dx - c * dy;
  }

  Iterable<Cell> cells() { return cells.values(); }

  void update(Frame f, List<World.Obj> radar, float dt) {
    update(f, null, radar, dt);
  }

  /**
   * 콤마 기본 데이터(Frame·radar) 위에 영상 인식 레이어(Frame 내장 또는 비동기 Overlay)를 합성한다.
   * 영상 인식이 없거나 끊겨도 콤마 기본 차선·차량 레이어는 그대로 유지된다.
   */
  void update(Frame f, Overlay ov, List<World.Obj> radar, float dt) {
    if (f == null) return;
    boolean freshFrame = f != last;
    last = f;
    drive(f, freshFrame, dt);
    // Frame 에 내장된 영상 인식(리플레이 등)이 있으면 그것을 우선, 없으면 비동기 Overlay 를 쓴다.
    boolean embedded = f.pose != null || !f.seen.isEmpty() || f.cells != null || f.yellow != null;
    boolean useOverlay = !embedded && ov != null;
    boolean hasVision = embedded || useOverlay;
    if (!hasVision) {
      lastOverlay = null;
      java.util.Arrays.fill(yellow, 0f);
      objs.clear();
      cells.clear();
      return;
    }

    boolean freshVision = embedded ? freshFrame : (ov != lastOverlay);
    float[] vPose = embedded ? f.pose : ov.pose;
    List<Seen> vSeen = embedded ? f.seen : ov.seen;
    float[][] vCells = embedded ? f.cells : ov.cells;
    float[] vYellow = embedded ? f.yellow : ov.yellow;
    if (useOverlay) lastOverlay = ov;

    // 사진을 찍은 뒤 지금까지 움직인 만큼. 프레임 번호를 모르면 늦은 정도를 알 수 없어 0 으로 둔다.
    float[] moved = {0f, 0f, 0f, 0f};
    if (freshVision && useOverlay && ov.id >= 0 && f.id >= 0) {
      moved = ov.id > visionId ? since(ov.id) : null;
      if (moved == null) freshVision = false;   // 너무 늦었거나 순서가 뒤바뀐 결과는 쓰지 않는다
      else visionId = ov.id;
    }
    if (freshVision) {
      boolean posed = vPose != null && vPose.length >= 3;
      if (posed) {
        float bc = (float) Math.cos(vPose[2]), bs = (float) Math.sin(vPose[2]);
        float ex = vPose[0] + bc * moved[0] - bs * moved[1] - px, ey = vPose[1] + bs * moved[0] + bc * moved[1] - py;
        float et = (float) Math.IEEEremainder(vPose[2] + moved[2] - th, 2 * Math.PI);
        boolean jump = Math.hypot(ex, ey) > 6 || Math.abs(et) > 0.5f;   // 처음이거나 좌표를 새로 잡았다
        if (jump) { objs.clear(); cells.clear(); }
        float k = jump ? 1f : 0.3f;
        px += ex * k; py += ey * k; th += et * k;
        base[0] = vPose[0]; base[1] = vPose[1]; base[2] = vPose[2];
      } else {
        base[2] = th - moved[2];
        float bc = (float) Math.cos(base[2]), bs = (float) Math.sin(base[2]);
        base[0] = px - bc * moved[0] + bs * moved[1];
        base[1] = py - bs * moved[0] - bc * moved[1];
      }
      baseClock = clock - moved[3];
      take(vSeen);
      if (vCells != null && posed) takeCells(vCells);   // 격자는 땅 좌표라 pose 없이는 놓을 수 없다
      if (embedded || vYellow != null) java.util.Arrays.fill(yellow, 0f);   // 따로 온 결과에 차선 색이 없으면 앞의 값을 지킨다
      if (vYellow != null) {
        for (int i = 0; i < yellow.length && i < vYellow.length; i++) yellow[i] = vYellow[i];
      }
    }

    float c = (float) Math.cos(base[2]), s = (float) Math.sin(base[2]);
    float age = useOverlay ? (float) (clock - baseClock) : 0f;   // 사진을 찍은 지 지난 시간: 달리는 차는 그동안 더 갔다

    float follow = 1f - (float) Math.exp(-dt / 0.15f), fade = dt / 0.35f;
    for (int i = objs.size() - 1; i >= 0; i--) {
      Seen o = objs.get(i);
      float gh = base[2] + o.heading, vx = o.speed * (float) Math.cos(gh), vy = o.speed * (float) Math.sin(gh);
      float gx = base[0] + c * o.x - s * o.y + vx * age, gy = base[1] + s * o.x + c * o.y + vy * age;
      if (!o.known) { o.wx = gx; o.wy = gy; o.wh = gh; o.known = true; }
      else if (useOverlay) { o.wx += vx * dt; o.wy += vy * dt; }
      if (o.fresh) {
        o.wx += (gx - o.wx) * follow;
        o.wy += (gy - o.wy) * follow;
        o.wh += (float) Math.IEEEremainder(gh - o.wh, 2 * Math.PI) * follow;
      }
      o.shown += Math.max(-fade, Math.min(fade, (o.fresh ? o.alpha : 0f) - o.shown));
      if (!o.fresh && o.shown <= 0f) objs.remove(i);
    }
    for (java.util.Iterator<Cell> it = cells.values().iterator(); it.hasNext(); ) {
      Cell cc = it.next();
      cc.alpha = Math.max(0f, Math.min(1f, cc.alpha + (cc.fresh ? dt / 0.5f : -dt / 0.7f)));
      if (!cc.fresh && cc.alpha <= 0f) it.remove();
    }
    match(radar, dt);
  }

  private void take(List<Seen> in) {
    for (Seen o : objs) o.fresh = false;
    for (Seen n : in) {
      Seen o = null;
      for (Seen q : objs) if (q.id == n.id) { o = q; break; }
      if (o == null) { o = new Seen(); o.id = n.id; objs.add(o); }
      o.kind = n.kind; o.x = n.x; o.y = n.y; o.heading = n.heading; o.height = n.height; o.speed = n.speed; o.alpha = n.alpha; o.oncoming = n.oncoming;
      o.signal = n.signal;
      if (n.color != null) o.color = n.color;
      o.lowTruck = n.lowTruck;
      o.shape = shape(o.kind, o.height, o.lowTruck, o.id, o.shape);
      o.fresh = true;
    }
  }

  /**
   * 레이더 차와 영상에서 본 차를 하나씩 짝짓고, 레이더 차에 색·모양을 입힌다. 가까운 쌍부터 맺고, 맺은 쌍은 잘 안 바꾼다.
   * 짝이 없어도 레이더 차나 더 가까운 다른 차와 겹치면 그리지 않는다.
   */
  private void match(List<World.Obj> radar, float dt) {
    List<Seen> cars = new ArrayList<>();
    for (Seen o : objs) if (vehicle(o)) cars.add(o);
    int n = cars.size(), m = radar.size();
    float[][] at = new float[n][2], cost = new float[n][m];
    World.Obj[] was = new World.Obj[n];
    for (int i = 0; i < n; i++) {
      Seen o = cars.get(i);
      toCar(o.wx, o.wy, at[i]);
      was[i] = o.radar;
      o.radar = null;
      for (int j = 0; j < m; j++) {
        World.Obj r = radar.get(j);
        float reach = Math.max(3.8f, 0.2f * Math.abs(at[i][0])), wide = r.side || at[i][0] < 4f ? 2.3f : 1.7f;
        float d = (float) Math.hypot((r.x + length(o.kind) / 2 - at[i][0]) / reach, (-r.y - at[i][1]) / wide);
        cost[i][j] = r.alpha < 0.2f ? 9f : (r == was[i] ? d * 0.5f : d);
      }
    }
    boolean[] used = new boolean[m];
    while (true) {
      int bi = -1, bj = -1;
      float best = 1f;
      for (int i = 0; i < n; i++)
        for (int j = 0; j < m && cars.get(i).radar == null; j++)
          if (!used[j] && cost[i][j] < best) { best = cost[i][j]; bi = i; bj = j; }
      if (bi < 0) break;
      used[bj] = true;
      Seen o = cars.get(bi);
      World.Obj r = o.radar = radar.get(bj);
      if (o.color != null) r.paint = o.color;
      r.facing = o.oncoming;
      r.shape = o.shape;
    }
    // 노란 중앙선 바로 왼쪽 차로의 후측방 레이더 차는 반대 차로의 차다
    if (yellow[1] > 0f)
      for (World.Obj r : radar) if (r.side && r.y < 0f) r.facing = true;
    for (int i = 0; i < n; i++) {
      Seen o = cars.get(i);
      boolean hide = o.radar != null || Math.abs(at[i][0] + 0.8f) < 4.6f && Math.abs(at[i][1]) < 1.5f;
      for (int j = 0; j < m && !hide; j++) {
        World.Obj r = radar.get(j);
        hide = r.alpha > 0.2f && Math.abs(r.x + 2.3f - at[i][0]) < 4.4f && Math.abs(-r.y - at[i][1]) < 1.6f;
      }
      for (int j = 0; j < n && !hide; j++)
        hide = j != i && cars.get(j).radar == null && cars.get(j).shown > 0f && cars.get(j).id < o.id
            && Math.abs(at[j][0] - at[i][0]) < 4.2f && Math.abs(at[j][1] - at[i][1]) < 1.5f;
      o.clear = Math.max(0f, Math.min(1f, o.clear + (hide ? -dt : dt) / 0.25f));
    }
  }

  /** 경계 밖에 차가 둘 이상이거나 마주 오는 차가 있으면 노면을 그 차들까지 편다. edge 는 자차 기준 좌우 경계(왼쪽 +)를 x 마다 준다. */
  void widen(Edge edge, float dt) {
    float[] p = new float[2];
    for (int s = 0; s < 2; s++) {
      float far = 0f;
      int n = 0;
      for (Seen o : objs) {
        if (!vehicle(o) || o.shown < 0.5f) continue;
        toCar(o.wx, o.wy, p);
        if (p[0] < -30 || p[0] > 70) continue;
        float out = (s == 0 ? p[1] - edge.at(-1, p[0]) : edge.at(1, p[0]) - p[1]) + 1.5f;
        if (out < 0.8f || out > 16f) continue;
        n += o.oncoming ? 2 : 1;
        far = Math.max(far, out);
      }
      if (n < 2) far = 0f;
      widen[s] += (far - widen[s]) * (1f - (float) Math.exp(-dt / (far > widen[s] ? 0.5f : 4f)));
    }
  }

  interface Edge { float at(int side, float x); }

  /** 종류(car, truck, bus)나 모형의 길이[m]. 모형은 tools/pack_vehicles.py 의 길이와 같다. */
  static float length(String kind) {
    switch (kind) {
      case "mini": return 3.6f;
      case "sedan": return 4.8f;
      case "van": case "pickup": return 5.1f;
      case "truck": return 7.5f;
      case "bus": return 11f;
      default: return 4.6f;
    }
  }

  // ---- 모형 고르기 ----
  // 인식은 차·트럭·버스까지만 나눈다. 그 안에서는 영상으로 잰 높이(실제보다 0.05 m 쯤 낮게 나온다)로 좁히고, 남는 것은 차마다 무작위로 고른다.

  /** 번호에서 나온, 차마다 정해진 무작위 값 0~99. */
  private static int dice(int id) { return (int) (((id * 0x9E3779B1L) >>> 12 & 0xFFFFF) % 100); }

  /** 종류만 아는 차의 모형(레이더에만 잡힌 차). 길에 흔한 만큼 고른다. */
  static String anyShape(boolean truck, int id) {
    int d = dice(id);
    return truck ? (d < 40 ? "pickup" : "truck") : (d < 42 ? "sedan" : (d < 80 ? "suv" : (d < 91 ? "mini" : "van")));
  }

  static String shape(String kind, float h, boolean lowTruck, int id, String was) {
    boolean car = "car".equals(kind);
    if (!car && !"truck".equals(kind)) return kind;
    if (h < 0.8f) return was != null ? was : anyShape(!car, id);   // 높이를 모른다
    if (was != null && (was.equals(byHeight(car, h - 0.05f, lowTruck, id)) || was.equals(byHeight(car, h + 0.05f, lowTruck, id)))) return was;
    return byHeight(car, h, lowTruck, id);
  }

  private static String byHeight(boolean car, float h, boolean lowTruck, int id) {
    if (!car) return h < 2.4f ? "pickup" : "truck";
    if (lowTruck && h > 1.75f) return "pickup";
    if (h < 1.47f) return "sedan";
    if (h < 1.60f) return dice(id) < 35 ? "mini" : "suv";
    return h < 1.80f ? "suv" : "van";
  }

  /** 모형이 종류의 어림 길이와 달라 앞으로 옮길 거리[m]. 자리는 가까운 쪽 끝으로 쟀으니 그 끝을 맞춘다. */
  static float shift(Seen o) { return (length(o.shape) - length(o.lowTruck ? "truck" : o.kind)) / 2; }

  static boolean vehicle(Seen o) { return "car".equals(o.kind) || "bus".equals(o.kind) || "truck".equals(o.kind); }

  private void takeCells(float[][] in) {
    for (Cell c : cells.values()) c.fresh = false;
    for (float[] v : in) {
      long key = (long) Math.floor(v[0] / 3f) * 100003L + (long) Math.floor(v[1] / 3f);
      Cell c = cells.get(key);
      if (c == null) {
        c = new Cell();
        c.x = v[0]; c.y = v[1]; c.h = v[3];
        c.color = new float[]{v[4], v[5], v[6]};
        cells.put(key, c);
      }
      float k = 0.35f;
      c.x += (v[0] - c.x) * k; c.y += (v[1] - c.y) * k; c.h += (v[3] - c.h) * k;
      for (int i = 0; i < 3; i++) c.color[i] += (v[4 + i] - c.color[i]) * k;
      c.kind = (int) v[2];
      c.fresh = true;
    }
    shape();
  }

  /** 이웃 칸을 이어 벽면을 만들고, 높이·색을 이웃과 고르게 하고, 나무를 솎는다. */
  private void shape() {
    List<Cell> all = new ArrayList<>(cells.values());
    for (Cell a : all) {
      a.next.clear();
      int kind = group(a.kind);
      a.sx = a.x; a.sy = a.y;
      if (kind == POLE) continue;
      float w = 0, h = 0, r = 0, g = 0, b = 0, reach = kind == BUILDING ? 11f : 6f;
      a.plant = true;
      float mx = 0, my = 0, xx = 0, yy = 0, xy = 0;
      for (Cell c : all) {
        if (group(c.kind) != kind) continue;
        float d = dist(a, c);
        if (d > reach) continue;
        float q = 1f - d / reach;
        mx += c.x * q; my += c.y * q; xx += c.x * c.x * q; yy += c.y * c.y * q; xy += c.x * c.y * q;
        w += q; h += c.h * q; r += c.color[0] * q; g += c.color[1] * q; b += c.color[2] * q;
        // 나무는 4 m(덤불 2.2 m)에 하나: 더 높은 쪽(같으면 앞선 쪽)만 남긴다
        if (kind == GREEN && c != a && d < (a.h > 2.4f ? 4.2f : 2.2f) && (c.h > a.h || c.h == a.h && c.x > a.x)) a.plant = false;
        if (kind == GREEN || c == a || d > 5.2f || System.identityHashCode(c) < System.identityHashCode(a)) continue;
        boolean link = true;   // 둘 모두에게 더 가까운 칸이 없을 때만 잇는다
        for (Cell m : all) if (m != a && m != c && group(m.kind) == kind && dist(a, m) < d && dist(c, m) < d) { link = false; break; }
        if (link) a.next.add(c);
      }
      a.top = h / w; a.r = r / w; a.g = g / w; a.b = b / w;
      // 이웃들이 늘어선 선 위로 옮겨 벽면을 곧게 한다(격자 자리는 1~2 m 씩 들쭉날쭉하다)
      mx /= w; my /= w;
      double vx = xx / w - mx * mx, vy = yy / w - my * my, dir = 0.5 * Math.atan2(2 * (xy / w - mx * my), vx - vy);
      float c = (float) Math.cos(dir), s = (float) Math.sin(dir), along = (a.x - mx) * c + (a.y - my) * s;
      a.sx = kind == GREEN ? a.x : mx + c * along;
      a.sy = kind == GREEN ? a.y : my + s * along;
    }
  }

  static int group(int kind) { return kind == FENCE ? WALL : kind; }

  private static float dist(Cell a, Cell b) { return (float) Math.hypot(a.x - b.x, a.y - b.y); }
}
