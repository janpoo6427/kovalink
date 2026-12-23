package kr.geniu.id4bev;

import android.content.Context;
import android.opengl.GLES20;
import android.util.Log;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * 차 모형 하나. assets 의 메시 파일(tools 의 pack_*.py 가 만든 것)을 VBO 로 한 번 올려 그린다.
 *
 * 정점 24B: pos f32x3 | nrm i8x3 pad | rgb u8x3 + 반사 u8 | 재질클래스 u8, 투명도 u8, pad2
 * 재질클래스: 0 일반, 1 유리, 2 발광(전조등·DRL), 3 후미등, 4 타이어, 5 크롬·금속, 6 차체 도장
 * 좌표: x 전방, y 왼쪽, z 위, 차 중심 원점, 바닥 z=0.
 */
final class Id4Model {
  private static final int STRIDE = 24;

  float length = 4.59f, width = 1.85f;
  private final String[] assets;

  /** @param assets assets 안 메시 파일. 앞의 것이 없으면 다음 것(ID.4 모형이 없는 KovaLink 는 직접 만든 차 모형으로). */
  Id4Model(String... assets) { this.assets = assets; }
  private int vbo;
  private int[] ibo, chunkBase, chunkCount;
  private boolean ready;
  private ByteBuffer pendingVerts;
  private ByteBuffer[] pendingIdx;

  private int prog, aPos, aNrm, aCol, aExt, uMvp, uModel, uEye, uLight, uFog, uFogRange, uLamp, uPass, uPaint, uPaintMix, uClay, uAlpha, uSweep;
  /** 가로등 반사 줄: 위상[m](주행거리 mod 9, 앞으로 가면 줄이 뒤로 흐른다)과 세기(밤 1, 낮 0). 렌더 스레드에서만. */
  float sweepPos, sweepAmt;

  /** 백그라운드에서 파일을 읽어 둔다. GL 업로드는 렌더 스레드에서 init() 이 한다. */
  void load(final Context ctx) {
    new Thread(new Runnable() {
      @Override public void run() {
        try (InputStream in = Assets.gz(ctx, assets)) {
          ByteArrayOutputStream bo = new ByteArrayOutputStream(6 << 20);
          byte[] b = new byte[1 << 16];
          int n;
          while ((n = in.read(b)) > 0) bo.write(b, 0, n);
          ByteBuffer all = ByteBuffer.wrap(bo.toByteArray()).order(ByteOrder.LITTLE_ENDIAN);
          if (all.getInt() != 0x4D344449) throw new IllegalStateException("bad magic");   // 'ID4M'
          all.getInt();
          int nv = all.getInt(), nc = all.getInt();
          ByteBuffer verts = ByteBuffer.allocateDirect(nv * STRIDE).order(ByteOrder.nativeOrder());
          byte[] vb = new byte[nv * STRIDE];
          all.get(vb);
          verts.put(vb).position(0);
          ByteBuffer[] idx = new ByteBuffer[nc];
          int[] base = new int[nc], count = new int[nc];
          for (int i = 0; i < nc; i++) {
            base[i] = all.getInt();
            all.getInt();
            count[i] = all.getInt();
            byte[] ib = new byte[count[i] * 2];
            all.get(ib);
            idx[i] = ByteBuffer.allocateDirect(ib.length).order(ByteOrder.nativeOrder());
            idx[i].put(ib).position(0);
            while (all.position() % 4 != 0) all.get();
          }
          synchronized (Id4Model.this) {
            pendingVerts = verts; pendingIdx = idx; chunkBase = base; chunkCount = count;
          }
          Log.i("id4bev", assets[0] + " loaded: " + nv + " verts, " + nc + " chunks");
        } catch (Exception e) {
          Log.e("id4bev", "id4 model load failed", e);
        }
      }
    }, "id4-model").start();
  }

  /** GL 컨텍스트가 생길 때(렌더 스레드). 셰이더만 만들고, 정점은 준비되는 대로 upload 에서 올린다. */
  void init() {
    vbo = 0; ready = false;
    prog = GlUtil.program(
        "uniform mat4 uMvp; uniform mat4 uModel; attribute vec3 aPos; attribute vec3 aNrm; attribute vec4 aCol; attribute vec2 aExt;" +
        "varying vec3 vN; varying vec3 vW; varying vec3 vL; varying vec4 vCol; varying vec2 vExt;" +
        "void main(){ vec4 w=uModel*vec4(aPos,1.0); vW=w.xyz; vL=aPos; vN=normalize((uModel*vec4(aNrm,0.0)).xyz);" +
        " vCol=aCol; vExt=aExt; gl_Position=uMvp*vec4(aPos,1.0); }",
        "precision mediump float; varying vec3 vN; varying vec3 vW; varying vec3 vL; varying vec4 vCol; varying vec2 vExt;" +
        "uniform vec3 uEye; uniform vec3 uLight; uniform vec3 uFog; uniform vec2 uFogRange; uniform vec3 uLamp; uniform float uPass;" +
        "uniform vec3 uPaint; uniform float uPaintMix; uniform float uClay; uniform float uAlpha; uniform vec2 uSweep;" +
        // 가짜 환경 반사: 위는 하늘, 아래는 노면. 여기에 스튜디오 조명 띠(CommaBev 벤치마크)를 더해 도장에 선명한
        // 반사 줄이 생기게 한다: 지평선 띠, 차 위 앞뒤로 긴 천장 띠(보닛·지붕 가운데 줄), 양옆 띠(옆면 줄). z 위, y 왼쪽.
        "vec3 env(vec3 r){ float up=clamp(r.z*0.5+0.5,0.0,1.0);" +
        " return mix(vec3(0.05,0.055,0.065), vec3(0.62,0.68,0.80), smoothstep(0.45,0.95,up)) + vec3(0.40)*smoothstep(0.93,1.0,up); }" +
        "float box(vec3 r){" +
        " float hb=exp(-abs(r.z-0.06)*24.0)*0.55;" +
        " float top=smoothstep(0.25,0.70,r.z)*exp(-abs(r.y)*7.0)*1.0;" +
        " float sd=smoothstep(0.05,0.45,r.z)*exp(-abs(abs(r.y)-0.55)*14.0)*0.80;" +
        " return hb+top+sd; }" +
        // 밝은 곳만 부드럽게 눌러 하얗게 날아가지 않게(어두운 도장 색은 그대로)
        "vec3 tm(vec3 c){ vec3 k=max(c-vec3(0.62),0.0); return c-k+k/(1.0+k*2.2); }" +
        "void main(){" +
        " float cls=floor(vExt.x+0.5); float a=vExt.y/255.0;" +
        " bool glass=cls>0.5&&cls<1.5; bool trans=(glass||a<0.5)&&uClay<0.5;" +
        " if(uPass<0.5){ if(trans) discard; } else { if(!trans) discard; }" +
        " vec3 n=normalize(vN); vec3 v=normalize(uEye-vW); vec3 l=normalize(uLight); vec3 r=reflect(-v,n);" +
        " if(dot(n,v)<0.0){ n=-n; r=reflect(-v,n); }" +
        " float ndv=max(dot(n,v),0.0); float fres=0.04+0.96*pow(1.0-ndv,5.0);" +
        " float diff=max(dot(n,l),0.0); float sky=0.5+0.5*n.z; vec3 h=normalize(l+v); float nh=max(dot(n,h),0.0);" +
        " vec3 base=vCol.rgb; float refl=vCol.a;" +
        " if(cls>5.5) base=mix(base,uPaint,uPaintMix);" +
        " vec3 c=base*(0.30+0.25*sky+0.62*diff) + env(r)*mix(0.03,0.60,fres)*(0.35+0.65*refl) + vec3(pow(nh,40.0)*0.5*refl);" +
        " float rim=pow(1.0-ndv,3.0)*0.22; c+=rim*vec3(0.55,0.70,1.0)*(cls>3.5&&cls<4.5?0.0:1.0);" +
        // 클리어코트: 도장 위 투명 층의 아주 좁은 하이라이트와 비스듬히 볼 때의 반사
        " vec3 sb=vec3(0.92,0.95,1.0)*box(r);" +
        // 도장(6)·크롬(5)에만. 반사값 제곱이라 무광 플라스틱·고무(반사 낮음)는 거의 그대로다.
        " float gl=cls>4.5?refl*refl:0.0;" +
        " c+=(vec3(pow(nh,320.0)*1.1)+sb*mix(0.03,0.65,fres)+env(r)*fres*0.20)*gl;" +
        // 밤 가로등: 9 m 간격 노란 빛 줄이 차 위를 앞에서 뒤로 지나간다(위를 비추는 면만, uSweep = 위상[m], 세기)
        " float sw=pow(0.5+0.5*cos((vL.x+r.x*2.5+uSweep.x)*0.6981),28.0)*smoothstep(0.20,0.75,r.z);" +
        " c+=vec3(1.0,0.84,0.60)*sw*uSweep.y*gl*(0.35+0.65*fres);" +
        " if(glass){ c=base*0.4+(env(r)+sb*0.8)*mix(0.12,0.85,fres)+vec3(pow(nh,120.0)*1.2); a=mix(max(a,0.35),1.0,fres); }" +
        " c=tm(c);" +
        " if(cls>1.5&&cls<2.5) c=base*1.1+vec3(0.08);" +
        " if(cls>2.5&&cls<3.5){" +
        "  float side=vL.y>0.0?uLamp.y:uLamp.z; float outer=smoothstep(0.55,0.70,abs(vL.y));" +
        // 꺼진 색은 0.64 까지만: 붉은색이 밝은 모형도 브레이크를 밟으면 확 밝아지게
        "  vec3 tail=min(max(base*1.6, vec3(0.62,0.05,0.05)), vec3(0.64))+uLamp.x*vec3(0.70,0.10,0.06);" +
        "  c=mix(tail, vec3(1.0,0.62,0.10)*1.2, side*outer); a=max(a,0.85); }" +
        " if(uClay>0.5){" +
        // 단색 점토 질감(주변 차): 한 가지 밝은 색, 형태는 음영으로. 아래로 갈수록 살짝 어둡게(접지 그늘).
        "  float ao=mix(0.62,1.0,smoothstep(0.05,0.9,vL.z));" +
        // 주변 차는 톤매핑하지 않는다(끼어들기 주황·위험 빨강 같은 알림색이 바래지 않게). 좁은 광택만 더한다.
        "  c=uPaint*(0.40+0.24*sky+0.46*diff)*ao + env(r)*mix(0.02,glass?0.42:0.26,fres) + vec3(pow(nh,36.0)*0.16)" +
        "   + vec3(pow(nh,240.0)*0.30);" +
        "  if(cls>2.5&&cls<3.5) c=mix(c, vec3(1.0,0.12,0.08), uLamp.x);" +
        "  a=uAlpha; }" +
        " float f=smoothstep(uFogRange.x,uFogRange.y,vW.x);" +
        " gl_FragColor=vec4(mix(c,uFog,f), a); }");
    aPos = GLES20.glGetAttribLocation(prog, "aPos");
    aNrm = GLES20.glGetAttribLocation(prog, "aNrm");
    aCol = GLES20.glGetAttribLocation(prog, "aCol");
    aExt = GLES20.glGetAttribLocation(prog, "aExt");
    uMvp = GLES20.glGetUniformLocation(prog, "uMvp");
    uModel = GLES20.glGetUniformLocation(prog, "uModel");
    uEye = GLES20.glGetUniformLocation(prog, "uEye");
    uLight = GLES20.glGetUniformLocation(prog, "uLight");
    uFog = GLES20.glGetUniformLocation(prog, "uFog");
    uFogRange = GLES20.glGetUniformLocation(prog, "uFogRange");
    uLamp = GLES20.glGetUniformLocation(prog, "uLamp");
    uPass = GLES20.glGetUniformLocation(prog, "uPass");
    uPaint = GLES20.glGetUniformLocation(prog, "uPaint");
    uPaintMix = GLES20.glGetUniformLocation(prog, "uPaintMix");
    uClay = GLES20.glGetUniformLocation(prog, "uClay");
    uAlpha = GLES20.glGetUniformLocation(prog, "uAlpha");
    uSweep = GLES20.glGetUniformLocation(prog, "uSweep");
  }

  private boolean upload() {
    ByteBuffer verts;
    ByteBuffer[] idx;
    synchronized (this) { verts = pendingVerts; idx = pendingIdx; }
    if (verts == null) return false;
    int[] ids = new int[1 + idx.length];
    GLES20.glGenBuffers(ids.length, ids, 0);
    vbo = ids[0];
    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vbo);
    GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, verts.capacity(), verts, GLES20.GL_STATIC_DRAW);
    ibo = new int[idx.length];
    for (int i = 0; i < idx.length; i++) {
      ibo[i] = ids[1 + i];
      GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, ibo[i]);
      GLES20.glBufferData(GLES20.GL_ELEMENT_ARRAY_BUFFER, idx[i].capacity(), idx[i], GLES20.GL_STATIC_DRAW);
    }
    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, 0);
    GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, 0);
    ready = true;
    return true;
  }

  /** 쓰는 쪽(Scene3D)이 고른 프로그램으로 메시만 그린다. 안 쓰는 속성 자리는 -1. 준비 전이면 false. */
  boolean drawWith(int pos, int nrm, int col, int ext) {
    if (!ready && !upload()) return false;
    int[] at = {pos, nrm, col, ext};
    for (int a : at) if (a >= 0) GLES20.glEnableVertexAttribArray(a);
    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vbo);
    for (int i = 0; i < ibo.length; i++) {
      int off = chunkBase[i] * STRIDE;
      GLES20.glVertexAttribPointer(pos, 3, GLES20.GL_FLOAT, false, STRIDE, off);
      if (nrm >= 0) GLES20.glVertexAttribPointer(nrm, 3, GLES20.GL_BYTE, true, STRIDE, off + 12);
      if (col >= 0) GLES20.glVertexAttribPointer(col, 4, GLES20.GL_UNSIGNED_BYTE, true, STRIDE, off + 16);
      if (ext >= 0) GLES20.glVertexAttribPointer(ext, 2, GLES20.GL_UNSIGNED_BYTE, false, STRIDE, off + 20);
      GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, ibo[i]);
      GLES20.glDrawElements(GLES20.GL_TRIANGLES, chunkCount[i], GLES20.GL_UNSIGNED_SHORT, 0);
    }
    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, 0);
    GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, 0);
    for (int a : at) if (a >= 0) GLES20.glDisableVertexAttribArray(a);
    return true;
  }

  /** 준비 전이면 false 를 돌려준다(호출하는 쪽이 대체 모델을 그린다). */
  boolean draw(float[] mvp, float[] model, float[] eye, float[] light, float[] fog, float fogStart, float fogEnd,
               float brake, boolean blinkL, boolean blinkR, float[] paint, float paintMix) {
    return draw(mvp, model, eye, light, fog, fogStart, fogEnd, brake, blinkL, blinkR, paint, paintMix, false, 1f);
  }

  /** clay=true 면 재질색을 무시하고 paint 한 가지 색으로(주변 차), alpha 로 나타나고 사라지는 것을 표현. */
  boolean draw(float[] mvp, float[] model, float[] eye, float[] light, float[] fog, float fogStart, float fogEnd,
               float brake, boolean blinkL, boolean blinkR, float[] paint, float paintMix, boolean clay, float alpha) {
    if (!ready && !upload()) return false;
    GLES20.glUseProgram(prog);
    GLES20.glUniformMatrix4fv(uMvp, 1, false, mvp, 0);
    GLES20.glUniformMatrix4fv(uModel, 1, false, model, 0);
    GLES20.glUniform3fv(uEye, 1, eye, 0);
    GLES20.glUniform3fv(uLight, 1, light, 0);
    GLES20.glUniform3fv(uFog, 1, fog, 0);
    GLES20.glUniform2f(uFogRange, fogStart, fogEnd);
    GLES20.glUniform3f(uLamp, brake, blinkL ? 1f : 0f, blinkR ? 1f : 0f);
    GLES20.glUniform3fv(uPaint, 1, paint, 0);
    GLES20.glUniform1f(uPaintMix, paintMix);
    GLES20.glUniform1f(uClay, clay ? 1f : 0f);
    GLES20.glUniform1f(uAlpha, alpha);
    GLES20.glUniform2f(uSweep, sweepPos, clay ? 0f : sweepAmt);
    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vbo);
    GLES20.glEnableVertexAttribArray(aPos);
    GLES20.glEnableVertexAttribArray(aNrm);
    GLES20.glEnableVertexAttribArray(aCol);
    GLES20.glEnableVertexAttribArray(aExt);
    for (int pass = 0; pass < (clay ? 1 : 2); pass++) {
      GLES20.glUniform1f(uPass, pass);
      GLES20.glDepthMask(pass == 0);   // 유리(투명)는 깊이를 쓰지 않는다
      for (int i = 0; i < ibo.length; i++) {
        int off = chunkBase[i] * STRIDE;
        GLES20.glVertexAttribPointer(aPos, 3, GLES20.GL_FLOAT, false, STRIDE, off);
        GLES20.glVertexAttribPointer(aNrm, 3, GLES20.GL_BYTE, true, STRIDE, off + 12);
        GLES20.glVertexAttribPointer(aCol, 4, GLES20.GL_UNSIGNED_BYTE, true, STRIDE, off + 16);
        GLES20.glVertexAttribPointer(aExt, 2, GLES20.GL_UNSIGNED_BYTE, false, STRIDE, off + 20);
        GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, ibo[i]);
        GLES20.glDrawElements(GLES20.GL_TRIANGLES, chunkCount[i], GLES20.GL_UNSIGNED_SHORT, 0);
      }
    }
    GLES20.glDepthMask(true);
    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, 0);
    GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, 0);
    GLES20.glDisableVertexAttribArray(aPos);
    GLES20.glDisableVertexAttribArray(aNrm);
    GLES20.glDisableVertexAttribArray(aCol);
    GLES20.glDisableVertexAttribArray(aExt);
    return true;
  }
}
