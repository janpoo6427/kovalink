package kr.geniu.id4bev;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.LinearGradient;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.view.View;

/**
 * 3D 화면 위의 글자 정보(테슬라 왼쪽 위 배치를 따름): 기어 P R N D, 큰 속도,
 * 설정 속도와 작동 표시(파란 핸들), 앞차 거리. 15Hz로 다시 그린다.
 */
final class HudOverlay extends View {
  private final World world;
  private final FrameSource source;
  private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
  private final RectF r = new RectF();
  private final Path wheel = new Path();
  private static final int BLUE = Color.rgb(62, 132, 255);
  /** 바탕에 바로 쓰는 글자색. 밤엔 밝게, 낮엔 어둡게(onDraw 에서 밝기에 맞춘다). */
  private int TEXT = Color.rgb(236, 238, 242), DIM = Color.rgb(110, 116, 128);
  /** 어두운 카드 위 글자색(밝기와 상관없이). */
  private static final int CARD_TEXT = Color.rgb(236, 238, 242), CARD_DIM = Color.rgb(150, 156, 168);

  private static int lerpColor(int a, int b, float t) {
    return Color.rgb(Math.round(Color.red(a) + (Color.red(b) - Color.red(a)) * t),
        Math.round(Color.green(a) + (Color.green(b) - Color.green(a)) * t),
        Math.round(Color.blue(a) + (Color.blue(b) - Color.blue(a)) * t));
  }
  private static final int GREEN_ON = Color.rgb(46, 209, 107);

  /** 오른쪽 아래 "모델 인식" 카드를 보일지(메뉴에서 바꾼다). */
  static volatile boolean showModel = true;

  HudOverlay(Context c, World world, FrameSource source) {
    super(c);
    this.world = world;
    this.source = source;
  }

  private Shader vignette, leftShade;
  private float shadeAlpha = 1f;
  private int shaderW, shaderH;

  /** 가장자리를 살짝 어둡게(비네트) + 글자가 놓이는 왼쪽을 조금 더 어둡게 해서 3D 장면과 글자가 겹쳐도 읽히게. */
  private void drawShades(Canvas c) {
    int w = getWidth(), h = getHeight();
    if (vignette == null || w != shaderW || h != shaderH) {
      float r = (float) Math.hypot(w, h) * 0.62f;
      vignette = new RadialGradient(w * 0.5f, h * 0.58f, r, new int[]{0x00000000, 0x00000000, 0x5A000000},
          new float[]{0f, 0.55f, 1f}, Shader.TileMode.CLAMP);
      leftShade = new LinearGradient(0, 0, w * 0.32f, 0, 0x48000000, 0x00000000, Shader.TileMode.CLAMP);
      shaderW = w; shaderH = h;
    }
    p.setStyle(Paint.Style.FILL);
    p.setAlpha(255);
    p.setShader(vignette);
    p.setAlpha(Math.round(255 * shadeAlpha));
    c.drawRect(0, 0, w, h, p);
    p.setShader(leftShade);
    c.drawRect(0, 0, w * 0.32f, h, p);
    p.setShader(null);
    p.setAlpha(255);
  }

  @Override protected void onDraw(Canvas c) {
    float day = world.daylight;
    TEXT = lerpColor(Color.rgb(236, 238, 242), Color.rgb(22, 25, 31), day);
    DIM = lerpColor(Color.rgb(140, 146, 158), Color.rgb(48, 54, 64), day);
    shadeAlpha = 1f - 0.8f * day;
    drawShades(c);
    Frame f = source.healthy() ? world.last : null;
    float u = Math.min(getWidth(), getHeight() * 1.6f) / 100f;   // 화면 크기 단위
    float x0 = u * 4f, y0 = u * 5f;
    // 낮에는 왼쪽 글자 묶음(기어~앞차) 뒤에 반투명 흰 판. 흐린 낮의 회색 바탕에서도 글자가 읽히게.
    if (day > 0.05f) {
      float bottom = y0 + u * 13.5f + u * 7.5f + (f != null && f.lead != null ? u * 11.8f : u * 7.2f);
      if (f != null && f.gatewayFrame) bottom += u * 10.5f;
      r.set(x0 - u * 1.8f, y0 - u * 4.2f, x0 + u * 34f, bottom);
      p.setStyle(Paint.Style.FILL);
      p.setColor(Color.argb(Math.round(205 * Math.min(1f, day * 1.4f)), 246, 248, 251));
      c.drawRoundRect(r, u * 2.2f, u * 2.2f, p);
    }

    // 기어
    p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
    p.setTextSize(u * 3.0f);
    p.setLetterSpacing(0.02f);
    String gears = "PRND";
    String cur = f == null ? "" : f.gear;
    float gx = x0;
    for (int i = 0; i < gears.length(); i++) {
      String g = String.valueOf(gears.charAt(i));
      p.setColor(g.equals(cur) ? TEXT : DIM);
      c.drawText(g, gx, y0, p);
      gx += p.measureText(g) + u * 2.0f;
    }

    // 속도
    int kph = f == null ? 0 : Math.round(f.speed * 3.6f);
    p.setColor(TEXT);
    // 밤엔 가는 글꼴, 낮엔 보통 굵기(밝은 바탕에서 가는 획이 묻힌다)
    p.setTypeface(Typeface.create(day > 0.5f ? "sans-serif" : "sans-serif-light", Typeface.NORMAL));
    p.setTextSize(u * 13f);
    p.setLetterSpacing(-0.03f);
    float sy = y0 + u * 13.5f;
    if (day <= 0.5f) p.setShadowLayer(u * 0.8f, 0, 0, 0x88000000);
    c.drawText(f == null ? "--" : String.valueOf(kph), x0 - u * 0.6f, sy, p);
    p.clearShadowLayer();
    p.setLetterSpacing(0.04f);
    p.setTextSize(u * 2.8f);
    p.setColor(DIM);
    c.drawText("km/h", x0, sy + u * 4f, p);

    if (f != null) {
      // 설정 속도 + 작동 표시
      float by = sy + u * 7.5f;
      boolean on = f.gatewayFrame ? f.lateralShown() || f.longitudinalShown() : f.longActive || f.latActive;
      // 롱컨까지 작동 파랑, 상시조향(조향만) 초록
      int onColor = f.longitudinalShown() ? BLUE : GREEN_ON;
      r.set(x0, by, x0 + u * 15f, by + u * 6f);
      p.setStyle(Paint.Style.FILL);
      p.setColor(on ? Color.argb(60, Color.red(onColor), Color.green(onColor), Color.blue(onColor)) : Color.argb(40, 255, 255, 255));
      c.drawRoundRect(r, u * 3f, u * 3f, p);
      if (f.gatewayFrame ? f.latActiveKnown : f.engagementKnown)
        drawWheel(c, x0 + u * 3.2f, by + u * 3f, u * 1.9f,
            f.gatewayFrame ? (f.lateralShown() ? GREEN_ON : DIM) : (on ? onColor : DIM));
      p.setStyle(Paint.Style.FILL);
      p.setColor(on ? TEXT : DIM);
      p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
      p.setTextSize(u * 3.0f);
      c.drawText(f.setSpeed > 0 ? String.valueOf(f.setSpeed) : "--", x0 + u * 6.4f, by + u * 4.1f, p);

      if (f.gatewayFrame) {
        p.setTypeface(Typeface.DEFAULT);
        p.setTextSize(u * 2.0f);
        p.setColor(DIM);
        // Separate bounded rows, not an ever-widening top badge strip.
        String[] rows = {f.gatewayControlText(), f.gatewayAccelerationText(), f.gatewayGasText()};
        for (int i = 0; i < rows.length; i++)
          c.drawText(ellipsize(rows[i], u * 32f), x0, by + u * (9f + i * 3.2f), p);
        by += u * 10.5f;
      }

      // 깜빡이 뜻(차선 변경·회전·유턴)과 그렇게 본 까닭. 3D 화살표 모양과 같다.
      float chipY = by + u * 10f;
      for (int s = 0; s < 2; s++) {
        int lcSide = world.lcSide, lcState = world.lcState;
        boolean opLc = lcSide == s;   // openpilot 이 이쪽으로 차선을 바꾸는 중
        boolean bon = (s == 0 ? f.blinkL : f.blinkR) || opLc;
        float sh = Math.max(world.blinkShape[s][0], Math.max(world.blinkShape[s][1], world.blinkShape[s][2]));
        if (!bon && sh < 0.3f) continue;
        int k = world.blinkIntent[s];
        String name = k == World.UTURN ? "유턴" : (k == World.TURN ? (s == 0 ? "좌회전" : "우회전") : "차선 변경");
        if (opLc) name = lcState == 1 ? "차선 변경 대기" : (lcState == 2 ? "차선 변경 중" : "차선 변경 마무리");
        String label = (s == 0 ? "◀ " : "") + name + (s == 1 ? " ▶" : "");
        p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
        p.setTextSize(u * 2.6f);
        float lw = p.measureText(label);
        r.set(x0, chipY - u * 3.0f, x0 + lw + u * 2.4f, chipY + u * 1.1f);
        p.setStyle(Paint.Style.FILL);
        // openpilot 이 핸들을 돌리는 중이면 경로색(파랑), 아니면 깜빡이 호박색
        boolean steering = opLc && lcState >= 2;
        p.setColor(steering ? Color.argb(215, 51, 115, 255) : Color.argb(200, 255, 168, 31));
        c.drawRoundRect(r, u * 2f, u * 2f, p);
        p.setColor(steering ? Color.WHITE : Color.rgb(28, 20, 6));
        c.drawText(label, x0 + u * 1.2f, chipY, p);
        String why = world.intentWhy[s];
        if (k != World.LANE && !why.isEmpty()) {
          p.setTypeface(Typeface.DEFAULT);
          p.setTextSize(u * 2.0f);
          p.setColor(DIM);
          c.drawText(why, r.right + u * 1.2f, chipY - u * 0.2f, p);
        }
        chipY += u * 5f;
        by += u * 5f;
      }

      // 앞차 거리(주차 중엔 감춘다)
      if (f.lead != null && world.park < 0.5f) {
        p.setTypeface(Typeface.DEFAULT);
        p.setTextSize(u * 2.6f);
        p.setColor(DIM);
        float d = f.lead.x - Frame.RADAR_TO_CAMERA;
        c.drawText(String.format(java.util.Locale.US, "앞차 %.0f m  %+.0f km/h", d, f.lead.vRel * 3.6f), x0, by + u * 10f, p);
      }
      // radard 가 끼어들기로 확정한 차
      float cd = world.cutinDist;
      boolean cutLine = cd >= 0f && world.park < 0.5f;
      if (cutLine) {
        p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
        p.setTextSize(u * 2.6f);
        p.setColor(Color.rgb(255, 160, 50));
        c.drawText(String.format(java.util.Locale.US, "⚠ 끼어들기 %.0f m", cd), x0, by + u * 13.4f, p);
      }
      if (f.navShown() != null) drawNav(c, f, u, x0, sy, by + u * (cutLine ? 16.5f : 14f), kph);
      if (f.tbt != null) drawTbt(c, f.tbt, u);
      if (f.can != null || f.gatewayFrame) drawCan(c, f, u);
    }

    if (f != null && f.model != null && showModel && world.park < 0.5f) drawModel(c, f, u, world.reality && source.healthy());

    if (world.reality && source.healthy()) { postInvalidateDelayed(66); return; }   // 리얼리티뷰가 잘 나오는 동안은 상태 줄도 감춘다(V15 처럼)
    // 상태(오른쪽 아래, 작게): 밤낮 모두 어두운 알약 위에 밝은 글자
    p.setTypeface(Typeface.DEFAULT);
    p.setTextSize(u * 1.9f);
    String s = source.status();
    if (f != null && !f.missing.isEmpty()) s += " · 미수신: " + f.missing;
    float fps = world.fps;
    if (fps > 1f) s += String.format(java.util.Locale.US, " · %.0ffps", fps);
    float sw = p.measureText(s);
    r.set(getWidth() - sw - u * 3.4f, getHeight() - u * 4.6f, getWidth() - u * 1.2f, getHeight() - u * 1.4f);
    p.setStyle(Paint.Style.FILL);
    p.setColor(CARD);
    c.drawRoundRect(r, u * 1.6f, u * 1.6f, p);
    p.setColor(CARD_DIM);
    c.drawText(s, getWidth() - sw - u * 2.3f, getHeight() - u * 2.3f, p);

    postInvalidateDelayed(66);
  }

  /** 차의 CAN 에서 찾은 신호(위 가운데, 도로 이름 아래): 문 열림, 전조등, 통계로 추정한 사각지대 경고. */
  private void drawCan(Canvas c, Frame f, float u) {
    mRows.clear(); mCols.clear();
    if (f.gatewayFrame) {
      if (f.gatewayDoor == 1) row("문 열림", RED);
      if (f.bsdL) row("◀ 사각지대", RED);
      if (f.bsdR) row("사각지대 ▶", RED);
    } else {
    if (f.can.door == 1) row("문 열림", RED);
    if (f.can.light == 1) row("전조등", GREEN);
    if (f.can.bsdLearned[0] && f.bsdL) row("◀ 사각지대(추정)", Color.rgb(255, 168, 31));
    if (f.can.bsdLearned[1] && f.bsdR) row("사각지대(추정) ▶", Color.rgb(255, 168, 31));
    }
    if (mRows.isEmpty()) return;
    p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
    p.setTextSize(u * 2.2f);
    float w = -u * 1f;
    for (String s : mRows) w += p.measureText(s) + u * 5.6f;
    Frame.Nav n = f.navShown();
    float x = getWidth() / 2f - w / 2, y = n != null && !n.road.isEmpty() ? u * 9.6f : u * 4.6f;
    for (int i = 0; i < mRows.size(); i++) {
      float tw = p.measureText(mRows.get(i));
      r.set(x, y - u * 2.6f, x + tw + u * 4.6f, y + u * 1.1f);
      p.setStyle(Paint.Style.FILL);
      p.setColor(CARD);
      c.drawRoundRect(r, u * 1.8f, u * 1.8f, p);
      p.setColor(mCols.get(i));
      c.drawCircle(x + u * 1.6f, y - u * 0.75f, u * 0.6f, p);
      p.setColor(CARD_TEXT);
      c.drawText(mRows.get(i), x + u * 3.0f, y, p);
      x += tw + u * 5.6f;
    }
  }

  private static final String[] PLAN_SRC = {"크루즈", "앞차", "앞차 2", "앞차 3", "모델"};
  private static final String[] LANE_CHANGE = {"", "차선 변경 준비", "차선 변경 중", "차선 변경 마무리"};
  private final java.util.ArrayList<String> mRows = new java.util.ArrayList<>();
  private final java.util.ArrayList<Integer> mCols = new java.util.ArrayList<>();

  private void row(String s, int color) { mRows.add(s); mCols.add(color); }

  /**
   * 오른쪽 아래 "모델 인식" 카드: 주행 모델이 지금 보고 계획하는 것.
   * 모델에는 신호등 종류가 없다. 서야 할 곳 앞에서 속도 계획을 0 까지 낮추므로 그 지점과, 앞차·내비 신호로 본 까닭을 적는다.
   */
  private void drawModel(Canvas c, Frame f, float u, boolean alone) {
    Frame.Model m = f.model;
    mRows.clear(); mCols.clear();
    String title = (m.big ? "빅모델" : "모델") + (m.execMs > 0 ? String.format(java.util.Locale.US, " %.0fms", m.execMs) : "");
    String plan = "속도 계획 " + (m.src >= 0 && m.src < PLAN_SRC.length ? PLAN_SRC[m.src] : "-");
    if (!Float.isNaN(m.accel)) plan += String.format(java.util.Locale.US, " %+.1f m/s²", m.accel);
    row(plan, CARD_TEXT);
    if (world.stopAlpha > 0.5f) {
      String why = world.stopWhy == World.STOP_LEAD ? "앞차 뒤"
          : (world.stopWhy == World.STOP_LIGHT ? "내비 신호 근처" : "앞차 없음 → 신호·정지선으로 봄");
      row(String.format(java.util.Locale.US, "정지 %.0f m 앞 · %s", Math.max(0f, world.stopX - Frame.RADAR_TO_CAMERA), why),
          world.stopWhy == World.STOP_LEAD ? CARD_TEXT : RED);
    } else if (m.shouldStop) {
      row("정지 유지", RED);
    } else {
      row("정지 계획 없음", CARD_DIM);
    }
    Frame.Nav n = f.navShown();
    if (n != null && !n.light.isEmpty()) {
      String name = "green".equals(n.light) ? "녹색" : ("left".equals(n.light) ? "좌회전" : "적색");
      row("내비 신호 " + name + " " + n.lightRemain + "초" + (n.lightDist > 0 ? " · " + dist(n.lightDist) : ""), CARD_DIM);
    }
    if (m.leadProb != null) {
      StringBuilder sb = new StringBuilder("앞차 확률");
      for (int i = 0; i < m.leadProb.length; i++) sb.append(i == 0 ? " " : " / ").append(Math.round(m.leadProb[i] * 100));
      row(sb.append("% (지금/2/4초)").toString(), CARD_DIM);
    }
    if (!f.lanes.isEmpty()) {
      StringBuilder sb = new StringBuilder("차선 확률");
      for (Frame.Line l : f.lanes) sb.append(' ').append(Math.round(l.conf * 100));
      if (f.edges.size() >= 2) sb.append(String.format(java.util.Locale.US, " · 경계 ±%.1f/%.1f m", f.edges.get(0).conf, f.edges.get(1).conf));
      row(sb.toString(), CARD_DIM);
    }
    if (m.laneChange > 0 && m.laneChange < LANE_CHANGE.length) {
      row((m.laneChangeDir < 0 ? "◀ " : "") + LANE_CHANGE[m.laneChange] + (m.laneChangeDir > 0 ? " ▶" : ""), Color.rgb(255, 168, 31));
    }
    if (m.hardBrake) row("급제동 예측", RED);
    else if (!Float.isNaN(m.brakeProb) && m.brakeProb >= 0.1f) row(String.format(java.util.Locale.US, "제동 확률 %.0f%%", m.brakeProb * 100), CARD_DIM);

    p.setTypeface(Typeface.DEFAULT);
    p.setTextSize(u * 2.1f);
    if (world.reality) {   // 내 차가 화면 가운데 크게 있으므로 카드는 그 오른쪽에만: 긴 줄은 " · " 에서 나눈다
      float max = getWidth() * 0.385f - u * 4.2f;
      for (int i = 0; i < mRows.size(); i++) {
        String s = mRows.get(i);
        int cut = s.indexOf(" · ");
        if (cut < 0 || p.measureText(s) <= max) continue;
        mRows.set(i, s.substring(0, cut));
        mRows.add(i + 1, s.substring(cut + 3));
        mCols.add(i + 1, mCols.get(i));
      }
    }
    float w = 0f;
    for (String s : mRows) w = Math.max(w, p.measureText(s));
    p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
    p.setTextSize(u * 2.3f);
    w = Math.max(w, p.measureText(title) + u * 3f);
    float lh = u * 3.0f, h = u * 4.2f + lh * mRows.size() + u * 0.8f;
    float right = getWidth() - u * 1.2f, bottom = getHeight() - u * (alone ? 1.4f : 5.6f);   // 아래 상태 줄이 감춰지면 그 자리까지 내려온다
    r.set(right - w - u * 3f, bottom - h, right, bottom);
    p.setStyle(Paint.Style.FILL);
    p.setColor(world.reality ? Color.argb(Math.round(150 + 70 * world.daylight), 18, 20, 26) : CARD);   // 낮의 밝은 노면 위에서도 회색 글자가 읽히게
    c.drawRoundRect(r, u * 1.4f, u * 1.4f, p);
    float tx = r.left + u * 1.5f, ty = r.top + u * 3.2f;
    // 확신도 점: 초록·노랑·빨강(모름이면 없음)
    if (m.conf >= 0) {
      p.setColor(m.conf == 2 ? GREEN : (m.conf == 1 ? Color.rgb(255, 196, 40) : RED));
      c.drawCircle(tx + u * 0.8f, ty - u * 0.75f, u * 0.75f, p);
      tx += u * 2.4f;
    }
    p.setColor(CARD_TEXT);
    c.drawText(title, tx, ty, p);
    p.setTypeface(Typeface.DEFAULT);
    p.setTextSize(u * 2.1f);
    float y = ty + lh + u * 0.3f;
    for (int i = 0; i < mRows.size(); i++) {
      p.setColor(mCols.get(i));
      c.drawText(mRows.get(i), r.left + u * 1.5f, y, p);
      y += lh;
    }
  }

  private static final int RED = Color.rgb(255, 72, 60);
  private static final int GREEN = Color.rgb(52, 220, 120);
  private static final int CYAN = Color.rgb(80, 210, 255);
  private static final int CARD = Color.argb(150, 18, 20, 26);

  /** 폰 내비 정보: 속도 옆 제한속도 표지판, 위 가운데 도로 이름, 왼쪽 아래 카드(단속·구간·방지턱·신호). */
  private void drawNav(Canvas c, Frame f, float u, float x0, float speedBase, float cardY, int kph) {
    Frame.Nav n = f.navShown();
    // 제한속도 표지판: 속도 숫자 오른쪽. 넘으면 바탕이 빨개진다.
    int lim = n.camDist > 0 && n.camDist < 600 && n.camLimit > 0 ? n.camLimit : n.limit;
    if (lim > 0) {
      p.setTypeface(Typeface.create("sans-serif-light", Typeface.NORMAL));
      p.setTextSize(u * 13f);
      p.setLetterSpacing(-0.03f);
      float sx = x0 + p.measureText(String.valueOf(kph)) + u * 5.5f, syc = speedBase - u * 4.6f, rad = u * 3.9f;
      boolean over = kph > lim + 2;
      p.setLetterSpacing(0f);
      p.setStyle(Paint.Style.FILL);
      p.setColor(over ? RED : Color.WHITE);
      c.drawCircle(sx, syc, rad, p);
      p.setColor(over ? Color.WHITE : RED);
      p.setStyle(Paint.Style.STROKE);
      p.setStrokeWidth(rad * 0.22f);
      c.drawCircle(sx, syc, rad * 0.88f, p);
      p.setStyle(Paint.Style.FILL);
      p.setColor(over ? Color.WHITE : Color.rgb(20, 20, 24));
      p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
      p.setTextSize(rad * (lim >= 100 ? 0.95f : 1.1f));
      p.setTextAlign(Paint.Align.CENTER);
      c.drawText(String.valueOf(lim), sx, syc + p.getTextSize() * 0.36f, p);
      p.setTextAlign(Paint.Align.LEFT);
    }
    // 도로 이름(위 가운데)
    if (!n.road.isEmpty()) {
      p.setTypeface(Typeface.DEFAULT);
      p.setTextSize(u * 2.4f);
      float w = p.measureText(n.road);
      float cx = getWidth() / 2f, ty = u * 4.6f;
      r.set(cx - w / 2 - u * 1.6f, ty - u * 2.6f, cx + w / 2 + u * 1.6f, ty + u * 1.0f);
      p.setColor(CARD);
      c.drawRoundRect(r, u * 1.8f, u * 1.8f, p);
      p.setColor(CARD_TEXT);
      p.setTextAlign(Paint.Align.CENTER);
      c.drawText(n.road, cx, ty, p);
      p.setTextAlign(Paint.Align.LEFT);
    }
    // 카드들
    float y = cardY;
    if (n.gateway != null) {
      for (GatewayNav.Alert alert : n.gateway.alerts)
        y = gatewayCard(c, u, x0, y, RED, alert.title(), alert.detail(), -1f);
      GatewayNav.Section section = n.gateway.section;
      if (section != null)
        y = gatewayCard(c, u, x0, y, section.over() || "cannotMeet".equals(section.state) ? RED : CYAN,
            section.title(), section.detail(), -1f);
      GatewayNav.Signal signal = n.gateway.signal;
      if (signal != null) {
        int color = "red".equals(signal.state) ? RED : "yellow".equals(signal.state)
            ? Color.rgb(255, 196, 40) : "green".equals(signal.state) ? GREEN : CARD_DIM;
        gatewayCard(c, u, x0, y, color, signal.title(), signal.detail(), -1f);
      }
      return;
    }
    if (n.camDist > 0 && n.camLimit > 0) y = card(c, u, x0, y, RED, "단속 " + n.camLimit, dist(n.camDist), Math.min(1f, n.camDist / 1000f));
    if (n.secLimit > 0 && n.secDist > 0) {
      int col = n.secAvg > n.secLimit ? RED : CYAN;
      y = card(c, u, x0, y, col, "구간단속 " + n.secLimit, "평균 " + n.secAvg + " · " + dist(n.secDist), -1f);
    }
    if (n.bumpDist > 0) y = card(c, u, x0, y, Color.rgb(255, 196, 40), "방지턱", dist(n.bumpDist), Math.min(1f, n.bumpDist / 300f));
    if (!n.light.isEmpty()) {
      int col = "green".equals(n.light) ? GREEN : ("left".equals(n.light) ? CYAN : RED);
      String name = "green".equals(n.light) ? "녹색" : ("left".equals(n.light) ? "좌회전" : "적색");
      card(c, u, x0, y, col, name + " " + n.lightRemain + "초", n.lightDist > 0 ? dist(n.lightDist) : "", -1f);
    }
  }

  private static final int TBT_GREEN = Color.rgb(24, 122, 76);
  private static final int TBT_GREEN_DARK = Color.rgb(16, 92, 56);
  private final Path arrow = new Path();

  /** 오른쪽 위 턴 안내(CarrotNavi): 회전 그림 + 남은 거리 + 안내 문구, 아래에 그다음 회전, 맨 아래 도착 정보. */
  private void drawTbt(Canvas c, Guide.Tbt t, float u) {
    Guide.Kind k = Guide.kind(t.type);
    boolean hasTurn = t.type >= 0 && t.dist > 0;
    float w = u * 34f, x1 = getWidth() - u * 2.5f, x = x1 - w, y = u * 2.5f;
    if (hasTurn) {
      float h = u * 15f;
      boolean next = t.nextType >= 0 && t.nextDist > 0 && Guide.kind(t.nextType) != Guide.Kind.UNKNOWN;
      float hn = next ? u * 5.5f : 0f;
      // 아래쪽 그다음 줄(진한 초록)을 먼저, 위에 본 카드
      p.setStyle(Paint.Style.FILL);
      if (next) {
        r.set(x, y, x1, y + h + hn);
        p.setColor(TBT_GREEN_DARK);
        c.drawRoundRect(r, u * 1.6f, u * 1.6f, p);
      }
      r.set(x, y, x1, y + h);
      p.setColor(TBT_GREEN);
      c.drawRoundRect(r, u * 1.6f, u * 1.6f, p);
      drawTurnIcon(c, k, x + u * 7.5f, y + h / 2, u * 11f, Color.WHITE);
      p.setStyle(Paint.Style.FILL);
      p.setColor(Color.WHITE);
      p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
      p.setTextSize(u * 5.6f);
      float tx = x + u * 15f;
      c.drawText(dist(t.dist), tx, y + u * 7.2f, p);
      String text = !t.main.isEmpty() ? t.main : (!t.near.isEmpty() ? t.near : t.far);
      if (!text.isEmpty()) {
        p.setTypeface(Typeface.DEFAULT);
        p.setTextSize(u * 2.6f);
        c.drawText(ellipsize(text, x1 - tx - u * 1.5f), tx, y + u * 11.6f, p);
      }
      if (next) {
        float ny = y + h + hn / 2;
        drawTurnIcon(c, Guide.kind(t.nextType), x + u * 4f, ny, u * 4.4f, Color.WHITE);
        p.setStyle(Paint.Style.FILL);
        p.setColor(Color.WHITE);
        p.setTypeface(Typeface.DEFAULT);
        p.setTextSize(u * 2.4f);
        c.drawText("그다음 " + dist(t.nextDist), x + u * 7.5f, ny + u * 0.85f, p);
      }
      y += h + hn + u * 1.0f;
    }
    // 차로 안내: 왼쪽부터 차로마다 화살표, 권장 차로는 파랑
    int nl = t.laneTurn.length;
    if (nl > 0) {
      float bw = Math.min(u * 4.8f, (w - u * 0.5f * (nl - 1)) / nl), bh = u * 6f, gap = u * 0.5f;
      float lx = x1 - (bw * nl + gap * (nl - 1));
      for (int i = 0; i < nl; i++) {
        float bx = lx + i * (bw + gap);
        r.set(bx, y, bx + bw, y + bh);
        p.setStyle(Paint.Style.FILL);
        p.setColor(t.laneRec[i] ? BLUE : CARD);
        c.drawRoundRect(r, u * 0.9f, u * 0.9f, p);
        int bits = t.laneTurn[i];
        int col = t.laneRec[i] ? Color.WHITE : Color.argb(200, 236, 238, 242);
        float icx = bx + bw / 2, icy = y + bh / 2, isz = Math.min(bw, bh) * 0.95f;
        if ((bits & 8) != 0 || bits == 0) drawTurnIcon(c, Guide.Kind.STRAIGHT, icx, icy, isz, col);
        if ((bits & 2) != 0) drawTurnIcon(c, Guide.Kind.LEFT, icx, icy, isz, col);
        if ((bits & 4) != 0) drawTurnIcon(c, Guide.Kind.SLIGHT_LEFT, icx, icy, isz, col);
        if ((bits & 16) != 0) drawTurnIcon(c, Guide.Kind.SLIGHT_RIGHT, icx, icy, isz, col);
        if ((bits & 32) != 0) drawTurnIcon(c, Guide.Kind.RIGHT, icx, icy, isz, col);
        if ((bits & 1) != 0) drawTurnIcon(c, Guide.Kind.UTURN, icx, icy, isz, col);
      }
      // 현재 차로: Tmap 값(1부터로 본다)이 있으면 그것, 없으면 도로 경계로 추정
      int cur = t.laneCurrent >= 1 && t.laneCurrent <= nl ? t.laneCurrent : -1;
      int[] est = world.estimateLane();
      if (cur < 0 && est != null && est[1] == nl) cur = est[0];
      if (cur >= 1) {
        float bx = lx + (cur - 1) * (bw + gap);
        r.set(bx - u * 0.25f, y - u * 0.25f, bx + bw + u * 0.25f, y + bh + u * 0.25f);
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(u * 0.35f);
        p.setColor(Color.WHITE);
        c.drawRoundRect(r, u * 1.0f, u * 1.0f, p);
        p.setStyle(Paint.Style.FILL);
      }
      y += bh + u * 0.8f;
      StringBuilder rec = new StringBuilder();
      for (int i = 0; i < nl; i++) if (t.laneRec[i]) rec.append(rec.length() > 0 ? "·" : "").append(i + 1);
      String info = (cur >= 1 ? cur + "차로 주행 · " : "") + Math.max(nl, t.laneCount) + "차로 도로"
          + (rec.length() > 0 && rec.length() < nl * 2 - 1 ? " · 권장 " + rec + "차로" : "");
      p.setTypeface(Typeface.DEFAULT);
      p.setTextSize(u * 2.2f);
      float iw = p.measureText(info);
      r.set(x1 - iw - u * 3f, y, x1, y + u * 3.8f);
      p.setColor(CARD);
      c.drawRoundRect(r, u * 1.2f, u * 1.2f, p);
      p.setColor(CARD_TEXT);
      c.drawText(info, x1 - iw - u * 1.5f, y + u * 2.65f, p);
      y += u * 4.6f;
    }
    // 도착까지 남은 거리·도착 시각
    if (t.goDist > 0) {
      String eta = "";
      if (t.goTime > 0) {
        java.util.Calendar cal = java.util.Calendar.getInstance();
        cal.add(java.util.Calendar.SECOND, t.goTime);
        int hh = cal.get(java.util.Calendar.HOUR_OF_DAY), mm = cal.get(java.util.Calendar.MINUTE);
        eta = String.format(java.util.Locale.US, " · %s %d:%02d", hh < 12 ? "오전" : "오후", hh % 12 == 0 ? 12 : hh % 12, mm);
      }
      String s = "도착 " + dist(t.goDist) + eta;
      p.setTypeface(Typeface.DEFAULT);
      p.setTextSize(u * 2.3f);
      float sw = p.measureText(s);
      r.set(x1 - sw - u * 3f, y, x1, y + u * 4.2f);
      p.setStyle(Paint.Style.FILL);
      p.setColor(CARD);
      c.drawRoundRect(r, u * 1.4f, u * 1.4f, p);
      p.setColor(CARD_TEXT);
      c.drawText(s, x1 - sw - u * 1.5f, y + u * 2.9f, p);
    }
  }

  private String ellipsize(String s, float maxW) {
    if (p.measureText(s) <= maxW) return s;
    while (s.length() > 1 && p.measureText(s + "…") > maxW) s = s.substring(0, s.length() - 1);
    return s + "…";
  }

  /** 회전 그림. (cx, cy) 가운데, size 한 변. */
  private void drawTurnIcon(Canvas c, Guide.Kind k, float cx, float cy, float size, int color) {
    p.setColor(color);
    p.setStyle(Paint.Style.STROKE);
    p.setStrokeWidth(size * 0.12f);
    p.setStrokeCap(Paint.Cap.ROUND);
    p.setStrokeJoin(Paint.Join.ROUND);
    float bx = cx, by = cy + size * 0.42f, mx = cx, my = cy + size * 0.02f, len = size * 0.36f;
    switch (k) {
      case UNKNOWN:   // 어느 쪽인지 모른다: 화살표 대신 점
        p.setStyle(Paint.Style.FILL);
        c.drawCircle(cx, cy, size * 0.16f, p);
        break;
      case ARRIVE: {
        // 깃발
        c.drawLine(cx - size * 0.2f, cy + size * 0.42f, cx - size * 0.2f, cy - size * 0.42f, p);
        arrow.reset();
        arrow.moveTo(cx - size * 0.2f, cy - size * 0.42f);
        arrow.lineTo(cx + size * 0.32f, cy - size * 0.24f);
        arrow.lineTo(cx - size * 0.2f, cy - size * 0.06f);
        arrow.close();
        p.setStyle(Paint.Style.FILL);
        c.drawPath(arrow, p);
        break;
      }
      case TOLLGATE: {
        p.setStrokeWidth(size * 0.07f);
        r.set(cx - size * 0.4f, cy - size * 0.3f, cx + size * 0.4f, cy + size * 0.3f);
        c.drawRoundRect(r, size * 0.08f, size * 0.08f, p);
        p.setStyle(Paint.Style.FILL);
        p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
        p.setTextSize(size * 0.38f);
        p.setTextAlign(Paint.Align.CENTER);
        c.drawText("TG", cx, cy + size * 0.13f, p);
        p.setTextAlign(Paint.Align.LEFT);
        break;
      }
      case UTURN: {
        // 위로 갔다가 왼쪽으로 돌아 내려오는 화살표
        float rx = size * 0.2f, xr = cx + rx, xl = cx - rx, top = cy - size * 0.22f;
        arrow.reset();
        arrow.moveTo(xr, by);
        arrow.lineTo(xr, top);
        arrow.arcTo(xl, top - rx, xr, top + rx, 0f, -180f, false);
        arrow.lineTo(xl, cy + size * 0.12f);
        c.drawPath(arrow, p);
        head(c, xl, cy + size * 0.12f + size * 0.04f, 180f, size);
        break;
      }
      case ROTARY: {
        float rr = size * 0.17f;
        c.drawLine(bx, by, cx, cy + rr, p);
        c.drawCircle(cx, cy, rr, p);
        float ex = cx + rr * 0.7f, ey = cy - rr * 0.7f;
        float tx = ex + size * 0.2f, ty = ey - size * 0.2f;
        c.drawLine(ex, ey, tx, ty, p);
        head(c, tx, ty, 45f, size);
        break;
      }
      default: {
        float ang;   // 0 위, 왼쪽 -, 오른쪽 +
        switch (k) {
          case LEFT: ang = -90f; break;
          case RIGHT: ang = 90f; break;
          case SHARP_LEFT: ang = -135f; break;
          case SHARP_RIGHT: ang = 135f; break;
          case SLIGHT_LEFT: ang = -40f; break;
          case SLIGHT_RIGHT: ang = 40f; break;
          default: ang = 0f;
        }
        double a = Math.toRadians(ang);
        float ex = mx + len * (float) Math.sin(a), ey = my - len * (float) Math.cos(a);
        if (ang == 0f) { my = cy - size * 0.1f; ey = cy - size * 0.34f; }
        arrow.reset();
        arrow.moveTo(bx, by);
        arrow.lineTo(mx, my);
        arrow.lineTo(ex, ey);
        c.drawPath(arrow, p);
        head(c, ex, ey, ang, size);
      }
    }
    p.setStyle(Paint.Style.FILL);
    p.setStrokeCap(Paint.Cap.BUTT);
  }

  /** (x, y) 끝에 방향 ang(도, 0 = 위, + 오른쪽)으로 화살촉. */
  private void head(Canvas c, float x, float y, float ang, float size) {
    double a = Math.toRadians(ang);
    float hl = size * 0.22f, hw = size * 0.17f;
    float dx = (float) Math.sin(a), dy = -(float) Math.cos(a);   // 진행 방향
    float px = -dy, py = dx;                                     // 수직
    arrow.reset();
    arrow.moveTo(x + dx * hl * 0.6f, y + dy * hl * 0.6f);
    arrow.lineTo(x - dx * hl * 0.5f + px * hw, y - dy * hl * 0.5f + py * hw);
    arrow.lineTo(x - dx * hl * 0.5f - px * hw, y - dy * hl * 0.5f - py * hw);
    arrow.close();
    Paint.Style st = p.getStyle();
    p.setStyle(Paint.Style.FILL);
    c.drawPath(arrow, p);
    p.setStyle(st);
  }

  private static String dist(int m) {
    return m >= 1000 ? String.format(java.util.Locale.US, "%.1f km", m / 1000f) : m + " m";
  }

  /** 왼쪽 아래 카드 한 장: 색 점 + 제목 + 보조 글. progress 0~1 이면 아래에 남은 거리 막대. 다음 카드 y 를 돌려준다. */
  /** Same PR card, scaled only when existing gateway text would exceed width. */
  private float gatewayCard(Canvas c, float u, float x, float y, int color,
      String title, String sub, float progress) {
    p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD)); p.setTextSize(u * 2.5f);
    float titleWidth = p.measureText(title);
    p.setTypeface(Typeface.DEFAULT); p.setTextSize(u * 2.2f);
    float width = u * 7.4f + titleWidth + p.measureText(sub);
    float fit = Math.min(1f, Math.max(1f, getWidth() - x - u * 3f) / Math.max(1f, width));
    return card(c, u * fit, x, y, color, title, sub, progress);
  }

  private float card(Canvas c, float u, float x, float y, int color, String title, String sub, float progress) {
    p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
    p.setTextSize(u * 2.5f);
    float tw = p.measureText(title);
    p.setTypeface(Typeface.DEFAULT);
    p.setTextSize(u * 2.2f);
    float sw = p.measureText(sub);
    float w = u * 4.2f + tw + u * 1.6f + sw + u * 1.6f, h = u * 4.6f;
    r.set(x, y, x + Math.max(w, u * 18f), y + h);
    p.setStyle(Paint.Style.FILL);
    p.setColor(CARD);
    c.drawRoundRect(r, u * 1.4f, u * 1.4f, p);
    p.setColor(color);
    c.drawCircle(x + u * 2.1f, y + h / 2, u * 0.9f, p);
    p.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
    p.setTextSize(u * 2.5f);
    p.setColor(CARD_TEXT);
    c.drawText(title, x + u * 4.2f, y + h * 0.66f, p);
    p.setTypeface(Typeface.DEFAULT);
    p.setTextSize(u * 2.2f);
    p.setColor(CARD_DIM);
    c.drawText(sub, x + u * 4.2f + tw + u * 1.6f, y + h * 0.66f, p);
    if (progress >= 0f) {
      float bw = r.width() - u * 2.8f;
      p.setColor(Color.argb(60, 255, 255, 255));
      c.drawRect(x + u * 1.4f, y + h - u * 0.7f, x + u * 1.4f + bw, y + h - u * 0.4f, p);
      p.setColor(color);
      c.drawRect(x + u * 1.4f, y + h - u * 0.7f, x + u * 1.4f + bw * (1f - progress), y + h - u * 0.4f, p);
    }
    return y + h + u * 1.0f;
  }

  /** 핸들 아이콘: 바깥 원 + 아래쪽 세 갈래 */
  private void drawWheel(Canvas c, float cx, float cy, float rad, int color) {
    p.setColor(color);
    p.setStyle(Paint.Style.STROKE);
    p.setStrokeWidth(rad * 0.28f);
    c.drawCircle(cx, cy, rad, p);
    c.drawLine(cx - rad, cy, cx + rad, cy, p);
    c.drawLine(cx, cy, cx, cy + rad, p);
  }
}
