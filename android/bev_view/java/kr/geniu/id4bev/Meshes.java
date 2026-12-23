package kr.geniu.id4bev;

import java.nio.FloatBuffer;
import java.nio.ShortBuffer;
import java.util.ArrayList;
import java.util.List;

/**
 * 차량 메시를 코드로 만든다(외부 모델 파일 없음).
 *
 * 차체는 옆모습(높이 프로필)을 따라 단면을 이어 붙인 로프트다. 단면은 위가 좁은 둥근
 * 사각형(초타원)이라 테슬라 시각화의 매끈한 회색 차처럼 보인다. 위쪽 띠는 유리(어둡게),
 * 바퀴는 검은 원통이다.
 *
 * 로컬 좌표: x 전방(차 중심이 0), y 왼쪽, z 위.
 * 정점 = 위치3 + 법선3 + 재질 가중치5(유리, 검정(타이어·클래딩), 후미등, 전조등, 휠 림). 나머지는 도장.
 * 깜빡이는 셰이더가 램프 띠의 좌우 바깥쪽(|y| 큼)에 켠다.
 */
final class Meshes {
  static final int STRIDE = 11;

  static final class Mesh {
    FloatBuffer verts;
    ShortBuffer idx;
    int count;
    float length, width, height;
  }

  private Meshes() {}

  /** u(0 뒤 → 1 앞)별 지붕선 높이 비율. SUV(ID.4) 비율. */
  private static final float[][] SUV_TOP = {
      {0f, 0.66f}, {0.025f, 0.86f}, {0.08f, 0.97f}, {0.18f, 1.00f}, {0.56f, 1.00f},
      {0.66f, 0.92f}, {0.75f, 0.68f}, {0.80f, 0.60f}, {0.93f, 0.56f}, {1f, 0.46f}};
  private static final float[][] TRUCK_TOP = {
      {0f, 0.98f}, {0.01f, 1.00f}, {0.72f, 1.00f}, {0.735f, 0.82f}, {0.80f, 0.82f},
      {0.90f, 0.80f}, {0.95f, 0.66f}, {1f, 0.60f}};
  private static final float[][] MOTO_TOP = {
      {0f, 0.55f}, {0.2f, 0.70f}, {0.45f, 1.00f}, {0.65f, 0.85f}, {0.85f, 0.80f}, {1f, 0.50f}};

  /** 단면 모양: ey/ez 지수(작을수록 각진 상자), 어깨 위 좁힘 정도, 앞뒤 끝 줄임(1 이면 줄이지 않음). */
  private static float EY = 0.36f, EZ = 0.40f, PINCH = 0.30f, END_MIN = 0.58f;

  static Mesh car() { EY = 0.36f; EZ = 0.40f; PINCH = 0.30f; END_MIN = 0.58f; return build(4.58f, 1.85f, 1.63f, SUV_TOP, 0.62f, 0.30f, 0.37f, true); }
  /** 박스 트럭: 거의 평평한 면, 모서리만 둥글게. 낮은 캡 + 높은 화물칸(TRUCK_TOP). */
  static Mesh truck() { EY = 0.10f; EZ = 0.10f; PINCH = 0.0f; END_MIN = 0.93f; return build(9.0f, 2.45f, 3.4f, TRUCK_TOP, 0.80f, 0.40f, 0.50f, true); }
  static Mesh moto() { EY = 0.36f; EZ = 0.40f; PINCH = 0.30f; END_MIN = 0.58f; return build(2.1f, 0.75f, 1.35f, MOTO_TOP, 0.70f, 0.30f, 0.32f, false); }

  private static float profile(float[][] p, float u) {
    for (int i = 1; i < p.length; i++) {
      if (u <= p[i][0]) {
        float t = (u - p[i - 1][0]) / (p[i][0] - p[i - 1][0]);
        t = t * t * (3 - 2 * t);
        return p[i - 1][1] + (p[i][1] - p[i - 1][1]) * t;
      }
    }
    return p[p.length - 1][1];
  }

  private static float sgnPow(float v, float e) {
    return Math.signum(v) * (float) Math.pow(Math.abs(v), e);
  }

  /**
   * @param glassFrom 단면 높이 비율이 이보다 높은 곳이 유리
   * @param clearance 차체 바닥 높이(m)
   * @param wheelR    바퀴 반지름(m)
   */
  private static Mesh build(float L, float W, float H, float[][] top, float glassFrom, float clearance,
                            float wheelR, boolean fourWheels) {
    final int STATIONS = 56, RING = 36;
    List<float[]> pos = new ArrayList<>();
    List<Float> mat = new ArrayList<>();
    List<Short> idx = new ArrayList<>();
    List<Float> relH = new ArrayList<>(), relU = new ArrayList<>(), relY = new ArrayList<>();

    for (int s = 0; s <= STATIONS; s++) {
      float u = (float) s / STATIONS;
      // 앞뒤 끝을 둥글게: 끝에서 단면을 58% 까지 줄이고(평면에서 본 모서리도 둥글게), 끝은 평평한 면(캡)으로 닫는다.
      float e = END_MIN + (1 - END_MIN) * (float) Math.pow(1 - Math.pow(Math.abs(2 * u - 1), 8), 0.30);
      float x = (u - 0.5f) * L;
      float zTop = clearance + (H - clearance) * profile(top, u);
      float zBot = clearance;
      float zc = (zTop + zBot) / 2, hh = (zTop - zBot) / 2 * Math.max(e, 0.05f);
      float hwBase = W / 2 * Math.max(e, 0.05f);
      for (int k = 0; k < RING; k++) {
        double th = 2 * Math.PI * k / RING;
        float cz = (float) Math.sin(th), cy = (float) Math.cos(th);
        float ez = sgnPow(cz, EZ), ey = sgnPow(cy, EY);
        float z = zc + hh * ez;
        float rel = (z - zBot) / Math.max(0.01f, (H - clearance));      // 0 바닥 .. 1 지붕
        float pinch = rel > 0.56f ? 1 - PINCH * smooth((rel - 0.56f) / 0.24f) : 1f;   // 어깨선 위로 좁아지는 그린하우스
        float y = hwBase * pinch * ey;
        pos.add(new float[]{x, y, z});
        relH.add(rel);
        relU.add(u);
        relY.add(Math.abs(ey));
        mat.add(0f);   // 유리 여부는 법선을 구한 뒤 정한다
      }
    }
    for (int s = 0; s < STATIONS; s++) {
      for (int k = 0; k < RING; k++) {
        int a = s * RING + k, b = s * RING + (k + 1) % RING, c = a + RING, d = b + RING;
        idx.add((short) a); idx.add((short) c); idx.add((short) b);
        idx.add((short) b); idx.add((short) c); idx.add((short) d);
      }
    }
    // 앞뒤 캡: 끝 단면을 중심점으로 부채꼴로 닫는다.
    for (int end = 0; end < 2; end++) {
      int ringStart = end == 0 ? 0 : STATIONS * RING;
      float cx = 0, cz = 0;
      for (int k = 0; k < RING; k++) { cx += pos.get(ringStart + k)[0]; cz += pos.get(ringStart + k)[2]; }
      // 캡은 테두리 정점을 복제해서 쓴다. 옆면과 법선을 공유하면 평면이 구겨진 것처럼 음영이 진다.
      int capRing = pos.size();
      for (int k = 0; k < RING; k++) {
        pos.add(pos.get(ringStart + k).clone());
        relH.add(0.3f); relU.add(end == 0 ? 0f : 1f); relY.add(0f); mat.add(0f);
      }
      int center = pos.size();
      pos.add(new float[]{cx / RING, 0f, cz / RING});
      relH.add(0.3f); relU.add(end == 0 ? 0f : 1f); relY.add(0f); mat.add(0f);
      for (int k = 0; k < RING; k++) {
        int a = capRing + k, b = capRing + (k + 1) % RING;
        idx.add((short) center);
        idx.add((short) (end == 0 ? b : a));
        idx.add((short) (end == 0 ? a : b));
      }
    }
    int bodyVerts = pos.size();

    // 램프 막대: 뒤(후미등)·앞(전조등) 면 바로 바깥에 얇은 가로 띠. 따로 정점을 둬야 색이 번지지 않는다.
    float zBand0 = clearance + (H - clearance) * (glassFrom - 0.17f), zBand1 = clearance + (H - clearance) * (glassFrom - 0.08f);
    float[][] lamps = {{-L / 2 - 0.012f, zBand0, zBand1, 1f}, {L / 2 + 0.012f, zBand0 - 0.12f, zBand1 - 0.15f, 2f}};
    for (float[] lp : lamps) {
      float hw = W / 2 * 0.80f;
      int base = pos.size();
      pos.add(new float[]{lp[0], -hw, lp[1]}); pos.add(new float[]{lp[0], hw, lp[1]});
      pos.add(new float[]{lp[0], hw, lp[2]}); pos.add(new float[]{lp[0], -hw, lp[2]});
      for (int j = 0; j < 4; j++) { mat.add(lp[3] == 1f ? 3f : 4f); }
      idx.add((short) base); idx.add((short) (base + 1)); idx.add((short) (base + 2));
      idx.add((short) base); idx.add((short) (base + 2)); idx.add((short) (base + 3));
    }

    // 바퀴: 원통(타이어 재질). 차체 아래 앞뒤 축에 둔다.
    float axle = L * 0.34f;
    float[][] wheels = fourWheels
        ? new float[][]{{axle, W / 2 - 0.10f}, {axle, -(W / 2 - 0.10f)}, {-axle, W / 2 - 0.10f}, {-axle, -(W / 2 - 0.10f)}}
        : new float[][]{{L * 0.36f, 0}, {-L * 0.36f, 0}};
    float tw = fourWheels ? 0.26f : 0.14f;
    for (float[] wpos : wheels) {
      int base = pos.size();
      final int SEG = 18;
      for (int side = 0; side < 2; side++) {
        float yy = wpos[1] + (side == 0 ? tw / 2 : -tw / 2);
        for (int k = 0; k < SEG; k++) {
          double th = 2 * Math.PI * k / SEG;
          pos.add(new float[]{wpos[0] + wheelR * (float) Math.cos(th), yy, wheelR + wheelR * (float) Math.sin(th)});
          mat.add(2f);
        }
      }
      for (int k = 0; k < SEG; k++) {
        int a = base + k, b = base + (k + 1) % SEG, c = a + SEG, d = b + SEG;
        idx.add((short) a); idx.add((short) b); idx.add((short) c);
        idx.add((short) b); idx.add((short) d); idx.add((short) c);
      }
      // 바깥쪽 원판은 휠 림(밝은 금속), 안쪽은 타이어색. 림은 정점을 따로 둬 색이 번지지 않게 한다.
      for (int side = 0; side < 2; side++) {
        boolean outerSide = (side == 0) == (wpos[1] >= 0);
        int ring = base + side * SEG;
        if (outerSide) {
          int rimRing = pos.size();
          float yy = pos.get(ring)[1] + (wpos[1] >= 0 ? 0.004f : -0.004f);
          for (int k = 0; k < SEG; k++) {
            double th = 2 * Math.PI * k / SEG;
            pos.add(new float[]{wpos[0] + wheelR * 0.68f * (float) Math.cos(th), yy, wheelR + wheelR * 0.68f * (float) Math.sin(th)});
            mat.add(6f);
          }
          ring = rimRing;
          // 타이어 옆면(림 바깥 고리)
          for (int k = 0; k < SEG; k++) {
            int a = base + side * SEG + k, b = base + side * SEG + (k + 1) % SEG, c = rimRing + k, d = rimRing + (k + 1) % SEG;
            idx.add((short) a); idx.add((short) b); idx.add((short) c);
            idx.add((short) b); idx.add((short) d); idx.add((short) c);
          }
        }
        for (int k = 1; k < SEG - 1; k++) {
          idx.add((short) ring);
          idx.add((short) (ring + (side == 0 ? k : k + 1)));
          idx.add((short) (ring + (side == 0 ? k + 1 : k)));
        }
      }
    }

    // 정점 법선: 면 법선을 모아 평균
    float[][] nrm = new float[pos.size()][3];
    for (int i = 0; i < idx.size(); i += 3) {
      float[] a = pos.get(idx.get(i)), b = pos.get(idx.get(i + 1)), c = pos.get(idx.get(i + 2));
      float ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2];
      float vx = c[0] - a[0], vy = c[1] - a[1], vz = c[2] - a[2];
      float nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
      for (int j = 0; j < 3; j++) {
        float[] n = nrm[idx.get(i + j)];
        n[0] += nx; n[1] += ny; n[2] += nz;
      }
    }
    // 차체 법선은 바깥을 향해야 한다. 중심에서 멀어지는 쪽으로 맞춘다.
    for (int i = 0; i < pos.size(); i++) {
      float[] n = nrm[i], p = pos.get(i);
      float l = (float) Math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]);
      if (l < 1e-6f) { n[2] = 1; l = 1; }
      n[0] /= l; n[1] /= l; n[2] /= l;
      if (i < bodyVerts) {
        float ox = p[0] * 0.2f, oy = p[1], oz = p[2] - H * 0.5f;
        if (n[0] * ox + n[1] * oy + n[2] * oz < 0) { n[0] = -n[0]; n[1] = -n[1]; n[2] = -n[2]; }
      }
    }
    // 유리: 그린하우스 높이대에서 지붕(위를 보는 면)이 아닌 곳. 옆 창·앞 유리·뒤 유리가 된다.
    for (int i = 0; i < bodyVerts; i++) {
      float rel = relH.get(i), u = relU.get(i), nz = nrm[i][2];
      // 어깨선 위 실내 전체(지붕 포함)를 짙은 유리로: 테슬라 시각화의 차 모양
      if (rel > glassFrom - 0.02f && u > 0.025f && u < 0.84f) mat.set(i, 1f);
      // ID.4 의 검은 하단 클래딩과 휠아치
      float[] p = pos.get(i);
      boolean cladding = rel < 0.16f;
      boolean arch = fourWheels && Math.abs(Math.abs(p[0]) - axle) < wheelR + 0.16f && p[2] < 2 * wheelR + 0.12f
          && Math.abs(p[1]) > W * 0.28f;
      if ((cladding || arch) && mat.get(i) == 0f) mat.set(i, 5f);
    }
    float[] v = new float[pos.size() * STRIDE];
    for (int i = 0; i < pos.size(); i++) {
      float[] p = pos.get(i);
      System.arraycopy(p, 0, v, i * STRIDE, 3);
      System.arraycopy(nrm[i], 0, v, i * STRIDE + 3, 3);
      float m = mat.get(i);
      v[i * STRIDE + 6] = m == 1f ? 1f : 0f;                  // 유리
      v[i * STRIDE + 7] = m == 2f || m == 5f ? 1f : 0f;       // 검정(타이어·클래딩)
      v[i * STRIDE + 8] = m == 3f ? 1f : 0f;                  // 후미등
      v[i * STRIDE + 9] = m == 4f ? 1f : 0f;                  // 전조등
      v[i * STRIDE + 10] = m == 6f ? 1f : 0f;                 // 휠 림
    }
    short[] ia = new short[idx.size()];
    for (int i = 0; i < ia.length; i++) ia[i] = idx.get(i);
    Mesh m = new Mesh();
    m.verts = GlUtil.floats(v);
    m.idx = GlUtil.shorts(ia);
    m.count = ia.length;
    m.length = L; m.width = W; m.height = H;
    return m;
  }

  private static float smooth(float t) {
    t = Math.max(0, Math.min(1, t));
    return t * t * (3 - 2 * t);
  }
}
