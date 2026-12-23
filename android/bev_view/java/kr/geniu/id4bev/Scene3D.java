package kr.geniu.id4bev;

import android.opengl.GLES30;
import android.opengl.Matrix;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;

/**
 * 리얼리티뷰의 3D 장면(GLES 3). 도로·차선·연석·차를 모두 같은 좌표(m)에 실제 크기로 놓고 카메라 하나로 그린다.
 * 빛은 하늘(위에서 오는 부드러운 빛)과 해, 밤에는 가로등과 내 차 전조등. 차 그림자는 그림자 지도(shadow map)로 그린다.
 *
 * 순서: {@link #shadows} → {@link #begin}(하늘) → 길 만들기(strip·wall) → {@link #flushGround} → (바닥에 얹는 그림은 BevRenderer)
 * → {@link #car} 여러 번 → {@link #glow} → {@link #flushGlow}.
 * 좌표: X 앞, Y 왼쪽, Z 위. 자차 카메라가 원점이고, 노면 무늬만 땅에 고정해 흘러간다({@link #move}).
 */
final class Scene3D {
  /** 재질: 흙·보도처럼 무늬 없는 것, 아스팔트, 노면 표시, 풀, 건물 앞면(창문, 투명도 자리에 벽을 따라 잰 거리 m), 담. */
  static final float PLAIN = 0f, ASPHALT = 1f, MARK = 2f, GRASS = 3f, FACADE = 4f, WALL = 5f;
  /** 차선 띠({@link #line}): 실선, 점선(10 m 마다 4 m), 복선. 가장자리·끊김은 셰이더가 화소마다 만든다. */
  static final float LINE = 6f, DASH = 7f, DOUBLE = 8f;
  /** 이보다 먼 길은 안개에 묻힌다[m]. */
  static final float FAR = 400f;

  /**
   * 그리기 단계. 2(기본)는 2.5D: 그림자 지도와 비치는 하늘 없이 바닥 얼룩 그늘만, 세로 720줄.
   * 1 은 그림자를 화소마다 4번 훑고 세로 800줄, 0 은 10번에 원래 해상도. GL 을 열기 전에 정한다.
   */
  static volatile int quality = 2;
  static int rows() { return new int[]{0, 800, 720}[quality]; }

  private static final int SHADOW = 2048, STRIDE = 11, MAX_FLOATS = STRIDE * 6 * 6000, GLOW_STRIDE = 10;
  private static final float SHADOW_HALF = 38f, SHADOW_CX = 22f;

  private static final String HEAD = "#version 300 es\nprecision highp float; precision highp sampler2DShadow;\n";
  private static String head() { return HEAD + "#define Q " + quality + "\n#define TAPS " + (quality == 0 ? 10 : 4) + "\n"; }
  private static final String LIGHT =
      "uniform vec3 uEye,uSkyT,uSkyH,uSun,uL; uniform vec4 uPose,uEnv; uniform mat4 uSM; uniform sampler2DShadow uSh; uniform sampler2D uNz;\n" +
      // uEnv: x 바닥 밝기(간접광), y 그림자 번짐, z 전조등, w 안개 거리
      "vec3 sky(vec3 d){ float t=clamp(d.z,0.0,1.0); vec3 c=mix(uSkyH,uSkyT,pow(t,0.6)); vec2 q=d.xy/(d.z+0.12);" +
      " return c*(1.0+0.16*(texture(uNz,q*0.045).r-0.5)*smoothstep(0.0,0.12,d.z)); }\n" +
      "\n#if Q==2\nvec3 env(vec3 r){ return mix(vec3(uEnv.x*0.5),mix(uSkyH,uSkyT,0.5),clamp(r.z*2.0+0.3,0.0,1.0)); }\nfloat shade(vec3 w,vec3 n){ return 1.0; }\n#else\n" +
      "vec3 env(vec3 r){ vec3 h=uSkyH*0.42; return r.z>0.0?mix(h,mix(uSkyH,uSkyT,pow(r.z,0.6)),smoothstep(0.02,0.32,r.z)):mix(h,vec3(uEnv.x*0.6),smoothstep(0.0,-0.12,r.z)); }\n" +
      "float shade(vec3 w,vec3 n){ vec3 q=(uSM*vec4(w+n*0.06,1.0)).xyz*0.5+0.5; if(any(lessThan(q,vec3(0.0)))||any(greaterThan(q,vec3(1.0)))) return 1.0;" +
      " float a=texture(uNz,gl_FragCoord.xy/256.0).g*6.28, s=0.0;" +
      " for(int i=0;i<TAPS;i++){ float r=sqrt((float(i)+0.5)/float(TAPS))*uEnv.y, t=float(i)*2.4+a; s+=texture(uSh,vec3(q.xy+vec2(cos(t),sin(t))*r,q.z-0.0012)); } return s/float(TAPS); }\n#endif\n" +
      // 내 차 전조등: 앞 범퍼에서 앞으로 퍼지는 빛
      "vec3 head(vec3 w,vec3 n){ if(uEnv.z<0.01) return vec3(0.0); vec2 d=w.xy-vec2(1.4,0.0); if(d.x<0.3) return vec3(0.0); float an=abs(d.y)/d.x;" +
      " float k=smoothstep(0.62,0.10,an)*smoothstep(0.3,4.0,d.x)*exp(-d.x/26.0)*smoothstep(2.4,0.6,w.z)*(0.35+0.65*max(dot(n,normalize(vec3(1.4,0.0,0.7)-w)),0.12)*4.0);" +
      " return vec3(1.0,0.95,0.86)*k*uEnv.z; }\n" +
      "vec3 finish(vec3 c,vec3 w){ float d=length(w-uEye); c=mix(c,uSkyH,1.0-exp(-pow(max(d-38.0,0.0)/uEnv.w,1.3)));" +
      " c*=1.35; c=(c*(2.51*c+0.03))/(c*(2.43*c+0.59)+0.14); return pow(c,vec3(1.0/2.2)); }\n" +
      "vec3 ambient(vec3 n){ return mix(vec3(uEnv.x),uSkyT*1.05,0.5+0.5*n.z)*0.62; }\n";

  private static final class Prog {
    int id;
    private final java.util.HashMap<String, Integer> at = new java.util.HashMap<>();
    Prog(String vs, String fs) { id = GlUtil.program(head() + vs, head() + fs); }
    int u(String n) {
      Integer i = at.get(n);
      if (i == null) { i = GLES30.glGetUniformLocation(id, n); at.put(n, i); }
      return i;
    }
    int a(String n) { return GLES30.glGetAttribLocation(id, n); }
  }

  private Prog pSky, pGround, pCar, pShadow, pGlow, pSkin;
  private int shadowTex, shadowFbo, noiseTex, groundVbo, glowVbo;
  private final float[] inv = new float[16], sun = new float[16], tmp = new float[16], model = new float[16], vp = new float[16];
  private final float[] eye = new float[3], pose = {0f, 0f, 1f, 0f};   // 땅 무늬 위치 x, y, cos, sin
  private double heading;
  private float[] buf, glowBuf;
  private int len, glowLen;
  private FloatBuffer out;
  private final float[] skyT = new float[3], skyH = new float[3], sunC = new float[3], env = new float[4], dir = {-0.22f, 0.28f, 0.93f};

  void init() {
    pSky = new Prog("out vec2 q; void main(){ q=vec2(gl_VertexID==1?3.0:-1.0,gl_VertexID==2?3.0:-1.0); gl_Position=vec4(q,0.99999,1.0); }",
        LIGHT + "in vec2 q; uniform mat4 uInv; out vec4 o; void main(){ vec4 a=uInv*vec4(q,1.0,1.0); vec3 d=normalize(a.xyz/a.w-uEye);" +
        " vec3 c=d.z>0.0?sky(d):uSkyH; c*=1.35; c=(c*(2.51*c+0.03))/(c*(2.43*c+0.59)+0.14); o=vec4(pow(c,vec3(1.0/2.2)),1.0); }");
    pGround = new Prog(
        "in vec3 aPos,aNrm; in vec4 aCol; in float aMat; uniform mat4 uVp; out vec3 w,n; out vec4 c; flat out float m;" +
        "void main(){ w=aPos; n=aNrm; c=aCol; m=aMat; gl_Position=uVp*vec4(aPos,1.0); }",
        LIGHT + "in vec3 w,n; in vec4 c; flat in float m; out vec4 o; void main(){" +
        // 차선 띠: 법선 자리에 (중심에서 옆으로 m, 땅에 고정된 앞뒤 거리 m). 화면에서 한 화소 남짓만 부드럽게 녹여 가까이서는 또렷하고 멀어도 계단이 없다
        " bool ln=m>5.5; float M=ln?2.0:m, A=c.a; vec3 N=ln?vec3(0.0,0.0,1.0):normalize(n);" +
        " if(ln){ float s=clamp(fwidth(n.x)*0.8,0.006,0.03), e=m>7.5?0.065-abs(abs(n.x)-0.13):0.075-abs(n.x); A*=smoothstep(-s,s,e);" +
        "  if(m>6.5&&m<7.5){ float pv=clamp(fwidth(n.y)*1.5,0.10,1.5), ph=mod(n.y,10.0); A*=mix(smoothstep(0.0,pv,ph)*(1.0-smoothstep(4.0-pv,4.0,ph)),0.4,smoothstep(2.0,6.0,fwidth(n.y))); } }" +
        " vec3 V=normalize(uEye-w); if(M>3.5&&dot(N,V)<0.0) N=-N;" +
        // 노면 무늬는 땅에 고정한다(자차가 움직인 만큼 흘러간다)
        " vec2 g=vec2(uPose.z*w.x-uPose.w*w.y,uPose.w*w.x+uPose.z*w.y)+uPose.xy; vec3 b=c.rgb;" +
        " float fine=texture(uNz,g*0.5).g, mid=texture(uNz,g*0.125).r, big=texture(uNz,g*vec2(0.015625,0.03125)).r;" +
        " if(M>0.5&&M<2.5){ b*=0.74+0.32*fine+0.10*mid+0.12*big; if(M>1.5) b*=0.80+0.28*mid; }" +
        " else if(M>2.5&&M<3.5) b*=0.45+0.75*mid+0.45*fine; else if(M<0.5) b*=0.86+0.16*fine+0.12*big;" +
        // 건물: 층 3.2 m, 창 1.6 m. 낮에는 하늘이 비치는 어두운 유리, 밤에는 몇 칸에 불
        " float gl=0.0; vec3 lit=vec3(0.0); if(M>3.5){ b*=mix(0.62,1.0,smoothstep(0.0,2.5,w.z)); if(M<4.5){ vec2 q=vec2(c.a/1.6,w.z/3.2), f=fract(q), px=fwidth(q)+0.001;" +
        "  vec2 e=smoothstep(vec2(0.14,0.30)-px,vec2(0.14,0.30)+px,f)*(1.0-smoothstep(vec2(0.86,0.80)-px,vec2(0.86,0.80)+px,f)); gl=e.x*e.y*step(abs(N.z),0.5); gl=mix(gl,0.35,smoothstep(0.35,1.0,max(px.x,px.y)));" +
        "  float hh=fract(sin(dot(floor(q),vec2(12.99,78.23)))*43758.5); lit=vec3(1.0,0.80,0.52)*gl*step(0.72,hh)*smoothstep(0.45,0.9,uEnv.z)*0.42; b*=1.0-0.82*gl; } }" +
        " float s=shade(w,N), d=max(dot(N,uL),0.0); vec3 x=b*(ambient(N)*mix(s,1.0,0.35)+uSun*d*s+head(w,N)*(M>1.5&&M<2.5?1.5:1.0));" +
        " float nv=max(dot(N,V),0.0); if(M>0.5&&M<2.5) x+=env(reflect(-V,N))*(0.04+0.96*pow(1.0-nv,5.0))*0.16; x+=lit+gl*env(reflect(-V,N))*0.35; o=vec4(finish(x,w),M>3.5?1.0:A); }");
    pCar = new Prog(
        "in vec3 aPos,aNrm; in vec4 aCol; in vec2 aExt; uniform mat4 uVp,uModel; centroid out vec3 w,n,l; out vec4 c; flat out float k; out float tr;" +
        "void main(){ vec4 q=uModel*vec4(aPos,1.0); w=q.xyz; l=aPos; n=mat3(uModel)*aNrm; c=aCol; k=aExt.x; tr=aExt.y; gl_Position=uVp*q; }",
        LIGHT + "centroid in vec3 w,n,l; in vec4 c; flat in float k; in float tr; uniform vec4 uPaint,uLamp; uniform vec4 uGloss; uniform float uFade; out vec4 o;" +
        // 내 차 도장의 클리어코트(버드아이뷰 Id4Model 과 같은 모양): 지평선 띠, 머리 위 긴 조명, 양옆 조명. 하늘·가로등 밝기를 따라간다
        "float box(vec3 r){ return exp(-abs(r.z-0.06)*24.0)*0.55+smoothstep(0.25,0.70,r.z)*exp(-abs(r.y)*7.0)+smoothstep(0.05,0.45,r.z)*exp(-abs(abs(r.y)-0.55)*14.0)*0.80; }" +
        // uGloss: x 가로등 줄의 위상[m], y 그 세기(밤), z 조명 세기(0 이면 끔), w 밤(어두운 도장이 배경에 묻히지 않게 조명·윤곽을 더한다)
        "vec3 coat(vec3 R,vec3 L,float nv,float fr){ float g=max(dot(R,uL),0.0);" +
        " vec3 x=(uSkyH*0.55+uSun*0.40)*(box(R)*mix(0.05+0.13*uGloss.w,0.75,fr)+pow(1.0-nv,3.0)*(0.10+1.1*uGloss.w))*uGloss.z+uSun*(pow(g,700.0)*2.2+pow(g,40.0)*0.05);" +
        " float sw=pow(0.5+0.5*cos((L.x+R.x*2.5+uGloss.x)*0.6981),28.0)*smoothstep(0.20,0.75,R.z);" +
        " return x+vec3(1.0,0.84,0.60)*sw*uGloss.y*(0.35+0.65*fr); }" +
        // uPaint.w 도장색 덮는 정도, uLamp: 브레이크, 왼·오른 깜빡이, 등화(밤)
        "void main(){ vec3 N=normalize(n),V=normalize(uEye-w); if(dot(N,V)<0.0) N=-N; vec3 R=reflect(-V,N); float nv=max(dot(N,V),0.0), fr=0.04+0.96*pow(1.0-nv,5.0);" +
        " float s=shade(w,N), d=max(dot(N,uL),0.0), ao=mix(0.35,1.0,smoothstep(0.05,0.85,l.z)); vec3 b=pow(c.rgb,vec3(2.2)), am=ambient(N)+vec3(0.045,0.047,0.055)*uLamp.w, hd=head(w,N), x;" +
        " if(abs(k-1.0)<0.5||(tr<128.0&&k<1.5)) x=vec3(0.012)*(uSkyT+0.2)+env(R)*mix(0.10,0.9,fr);" +
        " else if(abs(k-2.0)<0.5) x=b*(am+uSun*d)+env(R)*0.3+vec3(2.6,2.6,2.5)*uLamp.w;" +
        " else if(abs(k-3.0)<0.5){ bool side=abs(l.y)>0.55; x=vec3(0.30,0.012,0.015)*(am*1.6+0.10+0.9*uLamp.w+3.2*uLamp.x)+env(R)*fr*0.5+hd*vec3(0.25,0.01,0.01);" +
        "  if(side&&(l.y>0.0?uLamp.y:uLamp.z)>0.5) x=vec3(2.4,0.80,0.05); }" +
        " else if(abs(k-4.0)<0.5) x=vec3(0.018)*(am+s*uSun+hd)*1.6;" +
        " else if(k>6.5) x=b*(am*1.5+d*s*uSun+hd*0.5)*(0.72+0.55*texture(uNz,l.xy*0.9+l.z*0.7).r);" +
        " else if(k>5.5) x=mix(b,uPaint.rgb,uPaint.w)*(am*ao*1.15+d*s*uSun+hd*0.7)+env(R)*mix(0.05,0.75,fr)*ao;" +
        " else x=b*(am*ao+d*s*uSun+hd*0.5)+env(R)*mix(0.02,0.35,fr)*ao*(k>4.5?1.6:0.6);" +
        " if(uGloss.z>0.0){ if(k>4.5&&k<6.5) x+=coat(R,l,nv,fr)*ao; else if(abs(k-1.0)<0.5||(tr<128.0&&k<1.5)) x+=coat(R,l,nv,fr)*0.35; }" +
        " o=vec4(finish(x,w),uFade); }");
    pShadow = new Prog("in vec3 aPos; uniform mat4 uVp,uModel; void main(){ gl_Position=uVp*uModel*vec4(aPos,1.0); }", "void main(){}");
    // 화면을 바라보는 빛 번짐(등화)과 바닥에 눕힌 부드러운 얼룩(차 밑 그늘, 노면에 비친 빛)
    pGlow = new Prog("in vec3 aPos; in vec3 aUv; in vec4 aCol; uniform mat4 uVp; out vec3 q; out vec4 c; void main(){ q=aUv; c=aCol; gl_Position=uVp*vec4(aPos,1.0); }",
        "in vec3 q; in vec4 c; out vec4 o; void main(){ float r=q.z>0.5?length(q.xy):length(max(abs(q.xy)-vec2(0.45,0.30),0.0)/vec2(0.55,0.70));" +
        " float a=clamp(1.0-r,0.0,1.0); a*=a; o=vec4(c.rgb*a*c.a,(q.z>0.5?0.0:a*c.a)); }");

    // Filament 가 같은 카메라로 그려 둔 색을 차 모양 위에 화소 그대로 입힌다. 깊이·가장자리·사라짐은 우리 쪽이 맡는다. 가장자리에서 빈 화소를 집으면 이웃의 색을 쓴다
    pSkin = new Prog("in vec3 aPos; uniform mat4 uVp,uModel; out vec3 w; void main(){ vec4 q=uModel*vec4(aPos,1.0); w=q.xyz; gl_Position=uVp*q; }",
        LIGHT + "in vec3 w; uniform highp sampler2D uFc; uniform float uFade; out vec4 o; void main(){ ivec2 p=ivec2(gl_FragCoord.xy); vec4 c=texelFetch(uFc,p,0);" +
        " if(c.a<0.5) for(int i=0;i<4;i++) c+=texelFetch(uFc,p+ivec2(i==0?1:i==1?-1:0,i==2?1:i==3?-1:0),0); o=vec4(finish(c.rgb/max(c.a,0.01),w),uFade); }");

    int[] id = new int[2];
    GLES30.glGenBuffers(2, id, 0);
    groundVbo = id[0]; glowVbo = id[1];
    GLES30.glGenTextures(2, id, 0);
    shadowTex = id[0]; noiseTex = id[1];
    GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, shadowTex);
    GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_DEPTH_COMPONENT24, SHADOW, SHADOW);
    tex(GLES30.GL_LINEAR, GLES30.GL_LINEAR, GLES30.GL_CLAMP_TO_EDGE);
    GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_COMPARE_MODE, GLES30.GL_COMPARE_REF_TO_TEXTURE);
    GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_COMPARE_FUNC, GLES30.GL_LEQUAL);
    GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, noiseTex);
    GLES30.glTexImage2D(GLES30.GL_TEXTURE_2D, 0, GLES30.GL_RGBA, 256, 256, 0, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, noise());
    GLES30.glGenerateMipmap(GLES30.GL_TEXTURE_2D);
    tex(GLES30.GL_LINEAR_MIPMAP_LINEAR, GLES30.GL_LINEAR, GLES30.GL_REPEAT);
    GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, 0);
    GLES30.glGenFramebuffers(1, id, 0);
    shadowFbo = id[0];
    GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, shadowFbo);
    GLES30.glFramebufferTexture2D(GLES30.GL_FRAMEBUFFER, GLES30.GL_DEPTH_ATTACHMENT, GLES30.GL_TEXTURE_2D, shadowTex, 0);
    GLES30.glDrawBuffers(1, new int[]{GLES30.GL_NONE}, 0);
    if (GLES30.glCheckFramebufferStatus(GLES30.GL_FRAMEBUFFER) != GLES30.GL_FRAMEBUFFER_COMPLETE) android.util.Log.e("id4bev", "shadow framebuffer incomplete");
    GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0);
    buf = new float[MAX_FLOATS];
    glowBuf = new float[GLOW_STRIDE * 6 * 480];
    out = GlUtil.floats(MAX_FLOATS);
  }

  private static void tex(int min, int mag, int wrap) {
    GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, min);
    GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, mag);
    GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_S, wrap);
    GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_T, wrap);
  }

  /** 이어 붙는 무늬: R 부드러운 얼룩(여러 크기), G 고운 알갱이. */
  private static ByteBuffer noise() {
    final int n = 256;
    java.util.Random rnd = new java.util.Random(11);
    float[] soft = new float[n * n];
    float amp = 0.5f;
    for (int cells = 8; cells <= 64; cells *= 2, amp *= 0.5f) {
      float[] g = new float[cells * cells];
      for (int i = 0; i < g.length; i++) g[i] = rnd.nextFloat();
      int s = n / cells;
      for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
        int cx = x / s, cy = y / s, dx = (cx + 1) % cells, dy = (cy + 1) % cells;
        float fx = (x % s) / (float) s, fy = (y % s) / (float) s;
        fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy);
        float a = g[cy * cells + cx] * (1 - fx) + g[cy * cells + dx] * fx, b = g[dy * cells + cx] * (1 - fx) + g[dy * cells + dx] * fx;
        soft[y * n + x] += amp * (a * (1 - fy) + b * fy);
      }
    }
    ByteBuffer b = ByteBuffer.allocateDirect(n * n * 4).order(ByteOrder.nativeOrder());
    for (int i = 0; i < n * n; i++) {
      b.put((byte) Math.max(0, Math.min(255, Math.round(255 * soft[i] / 0.9375f))));
      b.put((byte) rnd.nextInt(256)).put((byte) 0).put((byte) 255);
    }
    b.position(0);
    return b;
  }

  /** 자차가 dt 동안 움직인 만큼 땅 무늬를 옮긴다. yaw 는 오른쪽으로 돌면 +[rad/s]. 무늬가 64 m 마다 되풀이되므로 그 안에서 돈다. */
  void move(float speed, float yaw, float dt) {
    heading -= yaw * dt;
    pose[2] = (float) Math.cos(heading);
    pose[3] = (float) Math.sin(heading);
    pose[0] = (pose[0] + pose[2] * speed * dt) % 64f;
    pose[1] = (pose[1] + pose[3] * speed * dt) % 64f;
  }

  /** day 0 밤 ~ 1 낮, cloud 0 맑음 ~ 1 흐림, fog 0 ~ 1. 선형 밝기. */
  void light(float day, float cloud, float fog) {
    float d = day * day * (3f - 2f * day);
    for (int i = 0; i < 3; i++) {
      float top = CLEAR_T[i] + (GREY_T[i] - CLEAR_T[i]) * cloud, hor = CLEAR_H[i] + (GREY_H[i] - CLEAR_H[i]) * cloud;
      skyT[i] = NIGHT_T[i] + (top - NIGHT_T[i]) * d;
      skyH[i] = NIGHT_H[i] + (hor - NIGHT_H[i]) * d;
      sunC[i] = LAMP[i] + (SUN[i] * (1f - 0.35f * cloud) - LAMP[i]) * d;
    }
    env[0] = 0.030f + 0.14f * d;
    env[1] = (0.0035f + 0.0055f * cloud) + 0.005f * (1f - d);
    env[2] = 1.15f * (1f - d);
    env[3] = 210f - 165f * fog;
  }

  private static final float[] CLEAR_T = {0.22f, 0.40f, 0.74f}, CLEAR_H = {0.56f, 0.69f, 0.86f}, GREY_T = {0.50f, 0.54f, 0.59f}, GREY_H = {0.66f, 0.69f, 0.73f};
  private static final float[] NIGHT_T = {0.014f, 0.018f, 0.030f}, NIGHT_H = {0.028f, 0.032f, 0.044f}, SUN = {0.86f, 0.82f, 0.74f}, LAMP = {0.190f, 0.180f, 0.165f};

  // ------------------------------------------------------------------ 그림자

  /** 그림자 지도를 그리기 시작한다. 이어서 {@link #caster} 를 부르고 {@link #endShadows} 로 끝낸다. */
  void shadows() {
    Matrix.setLookAtM(tmp, 0, SHADOW_CX + dir[0] * 60, dir[1] * 60, dir[2] * 60, SHADOW_CX, 0, 0, 1, 0, 0);
    Matrix.orthoM(inv, 0, -SHADOW_HALF, SHADOW_HALF, -SHADOW_HALF, SHADOW_HALF, 30, 90);
    Matrix.multiplyMM(sun, 0, inv, 0, tmp, 0);
    GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, shadowFbo);
    GLES30.glViewport(0, 0, SHADOW, SHADOW);
    GLES30.glDisable(GLES30.GL_BLEND);
    GLES30.glEnable(GLES30.GL_DEPTH_TEST);
    GLES30.glDepthFunc(GLES30.GL_LEQUAL);
    GLES30.glDepthMask(true);
    GLES30.glClear(GLES30.GL_DEPTH_BUFFER_BIT);
    GLES30.glUseProgram(pShadow.id);
    GLES30.glUniformMatrix4fv(pShadow.u("uVp"), 1, false, sun, 0);
  }

  void caster(Id4Model m, float x, float y, float yaw) { caster(m, x, y, yaw, 1f, 1f, 1f); }

  void caster(Id4Model m, float x, float y, float yaw, float sx, float sy, float sz) {
    if (Math.abs(x - SHADOW_CX) > SHADOW_HALF + 5) return;
    place(x, y, yaw);
    Matrix.scaleM(model, 0, sx, sy, sz);
    GLES30.glUniformMatrix4fv(pShadow.u("uModel"), 1, false, model, 0);
    m.drawWith(pShadow.a("aPos"), -1, -1, -1);
  }

  void endShadows(int w, int h) {
    GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0);
    GLES30.glViewport(0, 0, w, h);
  }

  private void place(float x, float y, float yaw) {
    Matrix.setIdentityM(model, 0);
    Matrix.translateM(model, 0, x, y, 0f);
    Matrix.rotateM(model, 0, (float) Math.toDegrees(yaw), 0, 0, 1);
  }

  // ------------------------------------------------------------------ 하늘과 길

  /** 화면을 지우고 하늘을 그린다. */
  void begin(float[] viewProj, float[] eyePos) {
    System.arraycopy(viewProj, 0, vp, 0, 16);
    System.arraycopy(eyePos, 0, eye, 0, 3);
    Matrix.invertM(inv, 0, vp, 0);
    GLES30.glDepthMask(true);
    GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT | GLES30.GL_DEPTH_BUFFER_BIT);
    GLES30.glDisable(GLES30.GL_CULL_FACE);
    GLES30.glDisable(GLES30.GL_DEPTH_TEST);
    GLES30.glDisable(GLES30.GL_BLEND);
    use(pSky);
    GLES30.glUniformMatrix4fv(pSky.u("uInv"), 1, false, inv, 0);
    GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, 3);
    len = 0;
    glowLen = 0;
  }

  private void use(Prog p) {
    GLES30.glUseProgram(p.id);
    GLES30.glUniform3fv(p.u("uEye"), 1, eye, 0);
    GLES30.glUniform3fv(p.u("uSkyT"), 1, skyT, 0);
    GLES30.glUniform3fv(p.u("uSkyH"), 1, skyH, 0);
    GLES30.glUniform3fv(p.u("uSun"), 1, sunC, 0);
    GLES30.glUniform3fv(p.u("uL"), 1, dir, 0);
    GLES30.glUniform4fv(p.u("uEnv"), 1, env, 0);
    GLES30.glUniform4fv(p.u("uPose"), 1, pose, 0);
    GLES30.glUniformMatrix4fv(p.u("uSM"), 1, false, sun, 0);
    GLES30.glUniformMatrix4fv(p.u("uVp"), 1, false, vp, 0);
    GLES30.glActiveTexture(GLES30.GL_TEXTURE1);
    GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, noiseTex);
    GLES30.glUniform1i(p.u("uNz"), 1);
    GLES30.glActiveTexture(GLES30.GL_TEXTURE0);
    GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, shadowTex);
    GLES30.glUniform1i(p.u("uSh"), 0);
  }

  /** 노면 조각: 뒤쪽 두 점(x0: 왼쪽 yl0, 오른쪽 yr0)과 앞쪽 두 점. a 는 불투명도. */
  void patch(float x0, float yl0, float yr0, float x1, float yl1, float yr1, float z, float[] c, float a, float mat) {
    quad(x0, yl0, z, x0, yr0, z, x1, yr1, z, x1, yl1, z, 0, 0, 1, c, a, mat);
  }

  /** 네 점(뒤왼, 뒤오른, 앞오른, 앞왼)의 사각형과 법선. */
  void quad(float ax, float ay, float az, float bx, float by, float bz, float cx, float cy, float cz, float dx, float dy, float dz,
            float nx, float ny, float nz, float[] c, float a, float mat) {
    if (len + STRIDE * 6 > buf.length) return;
    put(ax, ay, az, nx, ny, nz, c, a, mat); put(bx, by, bz, nx, ny, nz, c, a, mat); put(cx, cy, cz, nx, ny, nz, c, a, mat);
    put(ax, ay, az, nx, ny, nz, c, a, mat); put(cx, cy, cz, nx, ny, nz, c, a, mat); put(dx, dy, dz, nx, ny, nz, c, a, mat);
  }

  /** 차선 띠 한 조각. 뒤쪽 두 점(왼, 오른)과 앞쪽 두 점(오른, 왼), 반폭 hw, v0·v1 은 땅에 고정된 앞뒤 거리[m](점선 자리), kind 는 LINE·DASH·DOUBLE. */
  void line(float ax, float ay, float bx, float by, float cx, float cy, float dx, float dy, float z, float hw, float v0, float v1, float[] c, float a, float kind) {
    if (len + STRIDE * 6 > buf.length) return;
    put(ax, ay, z, hw, v0, 0f, c, a, kind); put(bx, by, z, -hw, v0, 0f, c, a, kind); put(cx, cy, z, -hw, v1, 0f, c, a, kind);
    put(ax, ay, z, hw, v0, 0f, c, a, kind); put(cx, cy, z, -hw, v1, 0f, c, a, kind); put(dx, dy, z, hw, v1, 0f, c, a, kind);
  }

  /** 선 벽 한 장(z0~z1). s0, s1 은 벽을 따라 잰 거리[m](건물 창문 무늬의 자리). */
  void wall(float ax, float ay, float bx, float by, float z0, float z1, float nx, float ny, float[] c, float s0, float s1, float mat) {
    if (len + STRIDE * 6 > buf.length) return;
    put(ax, ay, z0, nx, ny, 0f, c, s0, mat); put(bx, by, z0, nx, ny, 0f, c, s1, mat); put(bx, by, z1, nx, ny, 0f, c, s1, mat);
    put(ax, ay, z0, nx, ny, 0f, c, s0, mat); put(bx, by, z1, nx, ny, 0f, c, s1, mat); put(ax, ay, z1, nx, ny, 0f, c, s0, mat);
  }

  private void put(float x, float y, float z, float nx, float ny, float nz, float[] c, float a, float mat) {
    float[] b = buf;
    int i = len;
    b[i] = x; b[i + 1] = y; b[i + 2] = z; b[i + 3] = nx; b[i + 4] = ny; b[i + 5] = nz;
    b[i + 6] = c[0]; b[i + 7] = c[1]; b[i + 8] = c[2]; b[i + 9] = a; b[i + 10] = mat;
    len = i + STRIDE;
  }

  /** 모은 길을 그린다. 깊이를 보지 않고 모은 순서대로 겹친다(먼 곳에서 노면과 차선이 서로 깜빡이지 않는다). */
  void flushGround() {
    GLES30.glDisable(GLES30.GL_DEPTH_TEST);
    flushQuads();
  }

  /** 모은 벽·기둥처럼 서 있는 것을 그린다(차와 서로 가린다). */
  void flushSolid() {
    GLES30.glEnable(GLES30.GL_DEPTH_TEST);
    GLES30.glDepthFunc(GLES30.GL_LEQUAL);
    GLES30.glDepthMask(true);
    flushQuads();
  }

  private void flushQuads() {
    GLES30.glEnable(GLES30.GL_BLEND);
    GLES30.glBlendFunc(GLES30.GL_SRC_ALPHA, GLES30.GL_ONE_MINUS_SRC_ALPHA);
    if (len == 0) return;
    use(pGround);
    upload(groundVbo, buf, len);
    int[] at = {pGround.a("aPos"), pGround.a("aNrm"), pGround.a("aCol"), pGround.a("aMat")};
    int[] n = {3, 3, 4, 1};
    draw(at, n, STRIDE, len / STRIDE);
    len = 0;
  }

  private void upload(int vbo, float[] a, int n) {
    out.clear();
    out.put(a, 0, n).position(0);
    GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, vbo);
    GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, n * 4, out, GLES30.GL_STREAM_DRAW);
  }

  private static void draw(int[] at, int[] size, int stride, int count) {
    int off = 0;
    for (int i = 0; i < at.length; i++) {
      if (at[i] >= 0) {
        GLES30.glEnableVertexAttribArray(at[i]);
        GLES30.glVertexAttribPointer(at[i], size[i], GLES30.GL_FLOAT, false, stride * 4, off * 4);
      }
      off += size[i];
    }
    GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, count);
    for (int i : at) if (i >= 0) GLES30.glDisableVertexAttribArray(i);
    GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, 0);
  }

  // ------------------------------------------------------------------ 차와 빛

  void beginCars() {
    GLES30.glDisable(GLES30.GL_BLEND);
    GLES30.glEnable(GLES30.GL_DEPTH_TEST);
    GLES30.glDepthFunc(GLES30.GL_LEQUAL);
    GLES30.glDepthMask(true);
    use(pCar);
    gloss(0f, 0f, 0f, 0f);
  }

  /** 이어서 그릴 차의 도장 광택: 가로등 빛 줄의 위상[m]과 세기, 조명 띠 세기(0 이면 끈다), 밤 정도. */
  void gloss(float pos, float sweep, float box, float night) { GLES30.glUniform4f(pCar.u("uGloss"), pos, sweep, box, night); }

  /** 차 한 대. x, y 는 차 중심, mix 는 도장색 paint 를 덮는 정도(0 이면 모형의 원래 색), lit 은 켜진 등화(밤). */
  boolean car(Id4Model m, float x, float y, float yaw, float[] paint, float mix, float fade, float brake, boolean left, boolean right, float lit) {
    return car(m, x, y, yaw, 1f, 1f, 1f, paint, mix, fade, brake, left, right, lit);
  }

  /** sx, sy, sz: 길이·폭·높이 배율. */
  boolean car(Id4Model m, float x, float y, float yaw, float sx, float sy, float sz, float[] paint, float mix, float fade,
              float brake, boolean left, boolean right, float lit) {
    place(x, y, yaw);
    Matrix.scaleM(model, 0, sx, sy, sz);
    GLES30.glUniformMatrix4fv(pCar.u("uModel"), 1, false, model, 0);
    GLES30.glUniform4f(pCar.u("uPaint"), paint[0], paint[1], paint[2], mix);
    GLES30.glUniform4f(pCar.u("uLamp"), brake, left ? 1f : 0f, right ? 1f : 0f, lit);
    GLES30.glUniform1f(pCar.u("uFade"), fade);
    int p = pCar.a("aPos"), n = pCar.a("aNrm"), c = pCar.a("aCol"), e = pCar.a("aExt");
    return faded(m, p, n, c, e, fade);
  }

  private static boolean faded(Id4Model m, int p, int n, int c, int e, float fade) {
    if (fade > 0.995f) return m.drawWith(p, n, c, e);
    // 나타나고 사라지는 차: 깊이를 먼저 깔고 겉면만 비치게 그린다(속이 들여다보이지 않는다)
    GLES30.glColorMask(false, false, false, false);
    m.drawWith(p, n, c, e);
    GLES30.glColorMask(true, true, true, true);
    GLES30.glEnable(GLES30.GL_BLEND);
    boolean ok = m.drawWith(p, n, c, e);
    GLES30.glDisable(GLES30.GL_BLEND);
    return ok;
  }

  /** Filament 가 그린 색을 입힐 차들을 그리기 시작한다. 이어서 {@link #skin} 을 부르고 {@link #beginCars} 로 돌아간다. */
  void beginSkins(int colorTex) {
    use(pSkin);
    GLES30.glUniform1i(pSkin.u("uFc"), 2);
    GLES30.glActiveTexture(GLES30.GL_TEXTURE2);
    GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, colorTex);
    GLES30.glActiveTexture(GLES30.GL_TEXTURE0);
  }

  void skin(Id4Model m, float x, float y, float yaw, float fade) {
    place(x, y, yaw);
    GLES30.glUniformMatrix4fv(pSkin.u("uModel"), 1, false, model, 0);
    GLES30.glUniform1f(pSkin.u("uFade"), fade);
    faded(m, pSkin.a("aPos"), -1, -1, -1, fade);
  }

  /** 지금 빛을 Filament 에 넘긴다. */
  void lightTo(FilamentCars f, float[] proj, float[] view) { f.begin(proj, view, skyT, skyH, sunC, dir, env[0], env[2]); }

  /** 바닥에 눕힌 부드러운 얼룩. c 가 검정이면 그늘, 색이면 비친 빛. 반길이 hl, 반폭 hw. */
  void pool(float x, float y, float yaw, float hl, float hw, float z, float[] c, float a, boolean light) {
    float ch = (float) Math.cos(yaw), sh = (float) Math.sin(yaw);
    glowQuad(x, y, z, ch * hl, sh * hl, 0f, -sh * hw, ch * hw, 0f, light ? 1f : 0f, c, a);
  }

  /** 화면을 바라보는 둥근 빛 번짐(등화). */
  void glow(float x, float y, float z, float r, float[] c, float a) {
    float dx = eye[0] - x, dy = eye[1] - y, dz = eye[2] - z, d = (float) Math.sqrt(dx * dx + dy * dy + dz * dz), h = (float) Math.sqrt(dx * dx + dy * dy);
    if (h < 0.1f) return;
    float k = 0.35f / d;   // 차체에 파묻히지 않게 보는 쪽으로 조금 당긴다
    float rx = -dy / h, ry = dx / h, ux = -dx * dz / (h * d), uy = -dy * dz / (h * d), uz = h / d;
    glowQuad(x + dx * k, y + dy * k, z + dz * k, rx * r, ry * r, 0f, ux * r, uy * r, uz * r, 1f, c, a);
  }

  private void glowQuad(float x, float y, float z, float ax, float ay, float az, float bx, float by, float bz, float kind, float[] c, float a) {
    if (glowLen + GLOW_STRIDE * 6 > glowBuf.length || a < 0.005f) return;
    for (int i = 0; i < 6; i++) {
      float s = SX[i], t = SY[i];
      float[] b = glowBuf;
      int j = glowLen;
      b[j] = x + ax * s + bx * t; b[j + 1] = y + ay * s + by * t; b[j + 2] = z + az * s + bz * t;
      b[j + 3] = s; b[j + 4] = t; b[j + 5] = kind; b[j + 6] = c[0]; b[j + 7] = c[1]; b[j + 8] = c[2]; b[j + 9] = a;
      glowLen = j + GLOW_STRIDE;
    }
  }

  private static final float[] SX = {-1, 1, 1, -1, 1, -1}, SY = {-1, -1, 1, -1, 1, 1};

  /** 모은 얼룩·번짐을 그린다. ground 면 깊이를 보지 않고(차보다 먼저), 아니면 차에 가리게 그린다. */
  void flushGlow(boolean ground) {
    if (glowLen > 0) {
      if (ground) GLES30.glDisable(GLES30.GL_DEPTH_TEST); else GLES30.glEnable(GLES30.GL_DEPTH_TEST);
      GLES30.glDepthMask(false);
      GLES30.glEnable(GLES30.GL_BLEND);
      GLES30.glBlendFunc(GLES30.GL_ONE, GLES30.GL_ONE_MINUS_SRC_ALPHA);   // 빛은 알파 0 이라 더해지고, 그늘은 덮인다
      GLES30.glUseProgram(pGlow.id);
      GLES30.glUniformMatrix4fv(pGlow.u("uVp"), 1, false, vp, 0);
      upload(glowVbo, glowBuf, glowLen);
      draw(new int[]{pGlow.a("aPos"), pGlow.a("aUv"), pGlow.a("aCol")}, new int[]{3, 3, 4}, GLOW_STRIDE, glowLen / GLOW_STRIDE);
      GLES30.glDepthMask(true);
      glowLen = 0;
    }
    GLES30.glEnable(GLES30.GL_BLEND);
    GLES30.glBlendFunc(GLES30.GL_SRC_ALPHA, GLES30.GL_ONE_MINUS_SRC_ALPHA);
  }
}
