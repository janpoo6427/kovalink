package kr.geniu.id4bev;

import android.opengl.GLSurfaceView;

import javax.microedition.khronos.egl.EGL10;
import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.egl.EGLDisplay;

/** 4x MSAA + 깊이 24 를 먼저 찾고, 없으면 깊이 16, MSAA 없는 것 순서로. */
final class MsaaChooser implements GLSurfaceView.EGLConfigChooser {
  @Override public EGLConfig chooseConfig(EGL10 egl, EGLDisplay display) {
    final int es3 = 0x40;   // EGL_OPENGL_ES3_BIT
    int[][] want = {{24, 4}, {16, 4}, {24, 0}, {16, 0}};   // 깊이 비트, MSAA 표본 수
    int[][] attempts = new int[want.length][];
    for (int i = 0; i < want.length; i++) {
      attempts[i] = new int[]{EGL10.EGL_RED_SIZE, 8, EGL10.EGL_GREEN_SIZE, 8, EGL10.EGL_BLUE_SIZE, 8, EGL10.EGL_DEPTH_SIZE, want[i][0],
          EGL10.EGL_RENDERABLE_TYPE, es3, EGL10.EGL_SAMPLE_BUFFERS, want[i][1] > 0 ? 1 : 0, EGL10.EGL_SAMPLES, want[i][1], EGL10.EGL_NONE};
    }
    for (int[] attr : attempts) {
      int[] n = new int[1];
      EGLConfig[] cfg = new EGLConfig[1];
      if (egl.eglChooseConfig(display, attr, cfg, 1, n) && n[0] > 0) return cfg[0];
    }
    throw new IllegalStateException("no EGL config");
  }
}
