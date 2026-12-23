package kr.geniu.id4bev;

import android.opengl.GLES20;
import android.util.Log;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.nio.ShortBuffer;

final class GlUtil {
  private GlUtil() {}

  static int program(String vs, String fs) {
    int v = shader(GLES20.GL_VERTEX_SHADER, vs);
    int f = shader(GLES20.GL_FRAGMENT_SHADER, fs);
    int p = GLES20.glCreateProgram();
    GLES20.glAttachShader(p, v);
    GLES20.glAttachShader(p, f);
    GLES20.glLinkProgram(p);
    int[] ok = new int[1];
    GLES20.glGetProgramiv(p, GLES20.GL_LINK_STATUS, ok, 0);
    if (ok[0] == 0) throw new RuntimeException("link: " + GLES20.glGetProgramInfoLog(p));
    return p;
  }

  private static int shader(int type, String src) {
    int s = GLES20.glCreateShader(type);
    GLES20.glShaderSource(s, src);
    GLES20.glCompileShader(s);
    int[] ok = new int[1];
    GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, ok, 0);
    if (ok[0] == 0) {
      String log = GLES20.glGetShaderInfoLog(s);
      Log.e("id4bev", "shader: " + log);
      throw new RuntimeException("shader: " + log);
    }
    return s;
  }

  static FloatBuffer floats(int n) {
    return ByteBuffer.allocateDirect(n * 4).order(ByteOrder.nativeOrder()).asFloatBuffer();
  }

  static FloatBuffer floats(float[] a) {
    FloatBuffer b = floats(a.length);
    b.put(a).position(0);
    return b;
  }

  static ShortBuffer shorts(short[] a) {
    ShortBuffer b = ByteBuffer.allocateDirect(a.length * 2).order(ByteOrder.nativeOrder()).asShortBuffer();
    b.put(a).position(0);
    return b;
  }
}
