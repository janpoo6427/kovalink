package kr.geniu.id4bev;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.opengl.GLES20;
import android.opengl.GLUtils;

import java.nio.FloatBuffer;
import java.util.HashMap;
import java.util.Map;

/**
 * 도로 바닥에 칠한 글자(TMAP HD 의 차로 위 제한속도 숫자처럼). 글자마다 텍스처를 한 번 만들어 두고,
 * 바닥 위 사각형으로 그린다. 글자 윗쪽이 앞(+x)을 향해 운전자 쪽에서 바로 읽힌다.
 * GL 스레드에서만 쓴다.
 */
final class GroundText {
  private static final int TEX_W = 256, TEX_H = 256;

  private int prog, aPos, aUv, uMvp, uColor, uFog, uFogRange, uTex;
  private final Map<String, Integer> textures = new HashMap<>();
  private final FloatBuffer buf = GlUtil.floats(6 * 5);

  void init() {
    prog = GlUtil.program(
        "uniform mat4 uMvp; attribute vec3 aPos; attribute vec2 aUv; varying vec2 vUv; varying float vDist;" +
        "void main(){ vUv=aUv; vDist=aPos.x; gl_Position=uMvp*vec4(aPos,1.0); }",
        "precision mediump float; varying vec2 vUv; varying float vDist; uniform sampler2D uTex; uniform vec4 uColor;" +
        "uniform vec3 uFog; uniform vec2 uFogRange;" +
        "void main(){ float a=texture2D(uTex,vUv).a*uColor.a; float f=smoothstep(uFogRange.x,uFogRange.y,vDist);" +
        " gl_FragColor=vec4(mix(uColor.rgb,uFog,f), a*(1.0-f)); }");
    aPos = GLES20.glGetAttribLocation(prog, "aPos");
    aUv = GLES20.glGetAttribLocation(prog, "aUv");
    uMvp = GLES20.glGetUniformLocation(prog, "uMvp");
    uColor = GLES20.glGetUniformLocation(prog, "uColor");
    uFog = GLES20.glGetUniformLocation(prog, "uFog");
    uFogRange = GLES20.glGetUniformLocation(prog, "uFogRange");
    uTex = GLES20.glGetUniformLocation(prog, "uTex");
    textures.clear();   // 새 GL 컨텍스트면 예전 텍스처는 없다
  }

  private int texture(String text) {
    Integer id = textures.get(text);
    if (id != null) return id;
    Bitmap bmp = Bitmap.createBitmap(TEX_W, TEX_H, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(bmp);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setColor(0xFFFFFFFF);
    p.setTypeface(Typeface.create("sans-serif-condensed", Typeface.BOLD));
    p.setTextAlign(Paint.Align.CENTER);
    p.setTextSize(TEX_H * 0.9f);
    // 너비에 맞춰 줄인다(세 자리 숫자도 들어가게)
    float w = p.measureText(text);
    if (w > TEX_W * 0.96f) p.setTextScaleX(TEX_W * 0.96f / w);
    Paint.FontMetrics fm = p.getFontMetrics();
    c.drawText(text, TEX_W / 2f, TEX_H / 2f - (fm.ascent + fm.descent) / 2f, p);
    int[] ids = new int[1];
    GLES20.glGenTextures(1, ids, 0);
    GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, ids[0]);
    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR_MIPMAP_LINEAR);
    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR);
    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE);
    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE);
    GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, bmp, 0);
    GLES20.glGenerateMipmap(GLES20.GL_TEXTURE_2D);
    bmp.recycle();
    textures.put(text, ids[0]);
    return ids[0];
  }

  /**
   * 글자 하나를 바닥에. (cx, cy) GL 좌표(Y 왼쪽 +), heading 은 왼쪽 회전 +(rad).
   * width 는 좌우 폭, length 는 앞뒤 길이[m](바닥 글씨는 앞뒤로 길게 늘여 써야 멀리서 읽힌다).
   */
  void draw(float[] vp, String text, float cx, float cy, float heading, float width, float length,
            float[] rgb, float alpha, float[] fog, float fogNear, float fogFar) {
    if (alpha < 0.01f) return;
    float ch = (float) Math.cos(heading), sh = (float) Math.sin(heading);
    float hl = length / 2, hw = width / 2;
    // 네 모서리(앞왼, 앞오, 뒤오, 뒤왼). 앞(+x) = 글자 윗쪽(v 0), 왼(+Y) = 글자 왼쪽(u 0)
    float[][] corners = {{hl, hw, 0, 0}, {hl, -hw, 1, 0}, {-hl, -hw, 1, 1}, {-hl, hw, 0, 1}};
    float[] q = new float[4 * 5];
    for (int i = 0; i < 4; i++) {
      float lx = corners[i][0], ly = corners[i][1];
      q[i * 5] = cx + lx * ch - ly * sh;
      q[i * 5 + 1] = cy + lx * sh + ly * ch;
      q[i * 5 + 2] = 0.016f;
      q[i * 5 + 3] = corners[i][2];
      q[i * 5 + 4] = corners[i][3];
    }
    buf.position(0);
    for (int i : new int[]{0, 1, 2, 0, 2, 3}) buf.put(q, i * 5, 5);
    GLES20.glUseProgram(prog);
    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, 0);   // 클라이언트 배열(자차 모델이 VBO 를 묶어 두었을 수 있다)
    GLES20.glActiveTexture(GLES20.GL_TEXTURE0);
    GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texture(text));
    GLES20.glUniform1i(uTex, 0);
    GLES20.glUniformMatrix4fv(uMvp, 1, false, vp, 0);
    GLES20.glUniform4f(uColor, rgb[0], rgb[1], rgb[2], alpha);
    GLES20.glUniform3fv(uFog, 1, fog, 0);
    GLES20.glUniform2f(uFogRange, fogNear, fogFar);
    buf.position(0);
    GLES20.glVertexAttribPointer(aPos, 3, GLES20.GL_FLOAT, false, 20, buf);
    GLES20.glEnableVertexAttribArray(aPos);
    buf.position(3);
    GLES20.glVertexAttribPointer(aUv, 2, GLES20.GL_FLOAT, false, 20, buf);
    GLES20.glEnableVertexAttribArray(aUv);
    GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, 6);
    GLES20.glDisableVertexAttribArray(aUv);
  }
}
