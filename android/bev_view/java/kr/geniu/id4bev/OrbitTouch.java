package kr.geniu.id4bev;

import android.view.View;

/** 리얼리티뷰에서 한 손가락으로 끌면 시점이 내 차 둘레를 돌고, 두 손가락으로 벌리면 다가간다. */
final class OrbitTouch {
  private final View gl;
  private final BevRenderer renderer;
  private final int slop;
  private float x, y, span;
  private boolean moving;

  OrbitTouch(View gl, BevRenderer renderer) {
    this.gl = gl;
    this.renderer = renderer;
    slop = android.view.ViewConfiguration.get(gl.getContext()).getScaledTouchSlop();
  }

  private void start(android.view.MotionEvent e) {
    moving = true;
    renderer.orbitTouch(true);
    android.view.MotionEvent c = android.view.MotionEvent.obtain(e);   // 누르고 있던 것으로 세던 길게 누르기를 멈춘다
    c.setAction(android.view.MotionEvent.ACTION_CANCEL);
    gl.onTouchEvent(c);
    c.recycle();
  }

  /** 끌기·벌리기로 쓴 움직임이면 true(길게 누르기 메뉴로 넘기지 않는다). */
  boolean onTouch(android.view.MotionEvent e) {
    int act = e.getActionMasked(), up = act == android.view.MotionEvent.ACTION_POINTER_UP ? e.getActionIndex() : -1;
    if (act == android.view.MotionEvent.ACTION_DOWN) moving = false;
    if (act == android.view.MotionEvent.ACTION_UP || act == android.view.MotionEvent.ACTION_CANCEL) {
      if (moving) renderer.orbitTouch(false);
      return moving;
    }
    if (!renderer.realityOn || renderer.world.park >= 0.5f) return moving;
    // 닿은 손가락들의 가운데와 벌어진 정도
    float cx = 0f, cy = 0f, d = 0f;
    int n = 0;
    for (int i = 0; i < e.getPointerCount(); i++) if (i != up) { cx += e.getX(i); cy += e.getY(i); n++; }
    cx /= n; cy /= n;
    for (int i = 0; i < e.getPointerCount(); i++) if (i != up) d += (float) Math.hypot(e.getX(i) - cx, e.getY(i) - cy) / n;
    if (act == android.view.MotionEvent.ACTION_MOVE) {
      if (!moving && Math.hypot(cx - x, cy - y) > slop) {
        start(e);
      } else if (moving) {
        float side = Math.min(gl.getWidth(), gl.getHeight());
        renderer.orbitBy((cx - x) / side, (cy - y) / side, n > 1 && span > slop && d > slop ? d / span : 1f);
      }
      if (!moving) return false;
    }
    if (!moving && n > 1) start(e);   // 두 손가락이 닿으면 바로(벌리기 전에 길게 누르기 메뉴가 열리지 않게)
    x = cx; y = cy; span = d;   // 손가락 수가 바뀌면 여기서부터 다시 잰다
    return moving;
  }
}
