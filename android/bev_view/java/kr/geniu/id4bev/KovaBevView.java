package kr.geniu.id4bev;

import android.content.Context;
import android.opengl.GLSurfaceView;
import android.os.Build;
import android.view.Choreographer;
import android.view.GestureDetector;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.View;
import android.widget.FrameLayout;

import io.flutter.plugin.platform.PlatformView;

/** KovaLink 주행 화면에 끼우는 BEV 화면: BEV 앱과 같은 그리기(BevRenderer)와 글자(HudOverlay). 두 번 두드리면 리얼리티뷰. */
final class KovaBevView implements PlatformView {
  private final FrameLayout root;
  private final GLSurfaceView gl;
  private final BevRenderer renderer;
  private final KovaBevPlugin owner;
  private boolean closed, running = true;

  KovaBevView(Context c, KovaBevSource source, KovaBevPlugin owner) {
    this.owner = owner;
    Id4Model id4 = new Id4Model("id4.bin.gz", "suv.bin.gz"), clay = new Id4Model("car_clay.bin.gz", "sedan.bin.gz");
    id4.load(c);
    clay.load(c);
    HudOverlay.showModel = false;   // 좁은 화면이라 모델 인식 카드는 뺀다
    renderer = new BevRenderer(c, source, id4, clay, new Ambience(c, null, -1f));
    gl = new GLSurfaceView(c);
    gl.setEGLContextClientVersion(3);
    gl.setEGLConfigChooser(new MsaaChooser());
    gl.setRenderer(renderer);
    gl.setRenderMode(GLSurfaceView.RENDERMODE_CONTINUOUSLY);
    gl.getHolder().addCallback(new SurfaceHolder.Callback() {
      @Override public void surfaceCreated(SurfaceHolder h) {
        if (Build.VERSION.SDK_INT >= 30) {
          try { h.getSurface().setFrameRate(60f, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE); } catch (Exception ignored) { }
        }
      }
      @Override public void surfaceChanged(SurfaceHolder h, int f, int w, int hh) { }
      @Override public void surfaceDestroyed(SurfaceHolder h) { }
    });
    gl.addOnLayoutChangeListener(new View.OnLayoutChangeListener() {
      @Override public void onLayoutChange(View v, int l, int t, int r, int b, int ol, int ot, int or, int ob) {
        if (r - l != or - ol || b - t != ob - ot) gl.post(new Runnable() { @Override public void run() { sizeScene(); } });
      }
    });
    final GestureDetector taps = new GestureDetector(c, new GestureDetector.SimpleOnGestureListener() {
      @Override public boolean onDoubleTap(MotionEvent e) { setReality(!renderer.realityOn); return true; }
    });
    taps.setIsLongpressEnabled(false);
    final OrbitTouch orbit = new OrbitTouch(gl, renderer);
    gl.setOnTouchListener(new View.OnTouchListener() {
      @Override public boolean onTouch(View v, MotionEvent e) {
        taps.onTouchEvent(e);
        orbit.onTouch(e);
        return true;
      }
    });
    Choreographer.getInstance().postFrameCallback(new Choreographer.FrameCallback() {   // 리얼리티뷰는 초당 30장만(BevActivity 와 같다)
      private boolean half;
      private long next;
      @Override public void doFrame(long ns) {
        if (closed) return;
        if (half != renderer.realityOn) {
          half = renderer.realityOn;
          gl.setRenderMode(half ? GLSurfaceView.RENDERMODE_WHEN_DIRTY : GLSurfaceView.RENDERMODE_CONTINUOUSLY);
        }
        if (half && running && ns >= next) { next = ns + 28_000_000L; gl.requestRender(); }
        Choreographer.getInstance().postFrameCallback(this);
      }
    });
    root = new FrameLayout(c);
    root.addView(gl);
    root.addView(new HudOverlay(c, renderer.world, source));
  }

  private void setReality(boolean on) {
    android.util.Log.i("id4bev", on ? "리얼리티뷰" : "버드아이뷰");
    renderer.realityOn = on;
    renderer.orbitReset();
    sizeScene();
  }

  private void sizeScene() {
    int w = gl.getWidth(), h = gl.getHeight(), rows = Scene3D.rows(), low = Math.min(w, h);
    if (low == 0) return;
    if (renderer.realityOn && rows > 0 && low > rows) gl.getHolder().setFixedSize(Math.round((float) w * rows / low), Math.round((float) h * rows / low));
    else gl.getHolder().setSizeFromLayout();
  }

  /** 앱이 물러나거나 돌아올 때. GL 컨텍스트가 사라지기 전에 Filament 를 닫는다. */
  void run(boolean on) {
    if (closed || on == running) return;
    running = on;
    if (on) { gl.onResume(); return; }
    gl.queueEvent(new Runnable() { @Override public void run() { renderer.release(); } });
    gl.onPause();
  }

  @Override public View getView() { return root; }

  @Override public void dispose() {
    run(false);
    closed = true;
    owner.closed(this);
  }
}
