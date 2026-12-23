package kr.geniu.id4bev;

import android.opengl.GLES20;
import android.opengl.GLSurfaceView;
import android.opengl.Matrix;
import android.os.SystemClock;

import java.nio.FloatBuffer;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.opengles.GL10;

/**
 * 테슬라 FSD 시각화 스타일의 3D 버드아이뷰.
 *
 * 월드(GL) 좌표: X 전방, Y 왼쪽, Z 위(m). 모델 좌표(y 오른쪽 +)는 Y = -y 로 바꿔 넣는다.
 * 카메라는 자차 뒤 위에서 앞을 내려다보는 추적 카메라다.
 *
 * 그리는 순서: 바닥 → 노면 → 도로 경계 → 차선 → 사각지대 영역 → 경로 띠(여기까지 깊이 테스트 없이
 * 순서대로, 깊이는 기록) → 차량(깊이 테스트) → 자차 램프.
 */
final class BevRenderer implements GLSurfaceView.Renderer {

  // ---- 색 (테슬라 다크 테마 비슷하게) ----
  static final float[] BG = {0.050f, 0.055f, 0.065f};
  // 밤(위 기본값)·낮 색. 그릴 때마다 Ambience 의 밝기로 섞어 위 배열들에 넣는다.
  private static final float[] BG_N = {0.050f, 0.055f, 0.065f}, BG_D = {0.70f, 0.76f, 0.84f};
  private static final float[] HORIZON_N = {0.135f, 0.145f, 0.170f}, HORIZON_D = {0.78f, 0.83f, 0.89f};
  private static final float[] SKY_TOP_N = {0.030f, 0.033f, 0.041f}, SKY_TOP_D = {0.36f, 0.54f, 0.80f};
  private static final float[] SKY_TOP_GREY = {0.55f, 0.59f, 0.65f};
  private static final float[] GROUND_N = {0.090f, 0.096f, 0.110f}, GROUND_D = {0.56f, 0.59f, 0.62f};
  private static final float[] ROAD_N = {0.150f, 0.157f, 0.176f}, ROAD_D = {0.36f, 0.38f, 0.41f};
  /** 지평선 색. 하늘 그라데이션의 아래 끝이자 안개 색이라 먼 노면이 하늘로 자연스럽게 녹는다. */
  private static final float[] HORIZON = {0.135f, 0.145f, 0.170f};
  private static final float[] SKY_TOP = {0.030f, 0.033f, 0.041f};
  private static final float[] GROUND = {0.090f, 0.096f, 0.110f};
  private static final float[] ROAD = {0.150f, 0.157f, 0.176f};
  private static final float[] CURB = {0.60f, 0.63f, 0.69f};
  private static final float[] LINE_W = {0.92f, 0.93f, 0.95f};
  private static final float[] LINE_Y = {0.95f, 0.78f, 0.28f};
  private static final float[] PATH_ON = {0.20f, 0.45f, 1.00f};
  private static final float[] PATH_EDGE = {0.45f, 0.66f, 1.00f};
  private static final float[] PATH_OFF = {0.75f, 0.78f, 0.84f};
  private static final float[] PATH_GREEN = {0.18f, 0.82f, 0.42f};
  private static final float[] PATH_GREEN_EDGE = {0.55f, 1.00f, 0.70f};
  private static final float[] BLINK_AMBER = {1.00f, 0.66f, 0.12f};
  /** 끼어드는 차(radard leadsCutIn) 차체·바닥 빛 색. */
  private static final float[] CUTIN_PAINT = {1.00f, 0.60f, 0.16f};
  private float rainbowPhase;
  private static final float[] BSD = {1.00f, 0.22f, 0.20f};
  private static final float[] EGO_PAINT = {0.93f, 0.94f, 0.96f};
  private static final float[] CAR_PAINT = {0.50f, 0.53f, 0.58f};
  private static final float[] LEAD_PAINT = {0.74f, 0.78f, 0.84f};

  private static final float FAR = 115f;
  /** 자차 메시 중심 x (앞 범퍼 1.52 m, 길이 4.58 m). */
  private static final float EGO_CX = Frame.RADAR_TO_CAMERA - 4.58f / 2;
  private static final float BEHIND = -14f;

  private static final java.util.Comparator<World.Obj> FAR_FIRST = new java.util.Comparator<World.Obj>() {
    @Override public int compare(World.Obj a, World.Obj b) { return Float.compare(b.x, a.x); }
  };

  private final FrameSource source;
  final World world = new World();

  private int flatProg, litProg;
  private int fPos, fCol, fUv, fMvp, fFog, fFogRange, fTime;
  private int lPos, lNrm, lMat, lRim, lMvp, lModel, lPaint, lAlpha, lLight, lEye, lFog, lFogRange, lLamp, lHalfW, lMono;

  private final float[] proj = new float[16], view = new float[16], vp = new float[16];
  private final float[] model = new float[16], mvp = new float[16];
  private final float[] eye = {-17f, 0f, 9.8f};
  /** 리얼리티뷰만: 0 평소 카메라, 1 옆·뒤 차가 보이게 뒤로 올린 카메라. 사이를 부드럽게 오간다. */
  private float rearView, rearHold;
  /**
   * 좁은 창(앱페어 반반 ≈ 1:1)용 카메라. 넓은 창처럼 가로 66° 를 다 보이면 차와 길이 너무 작아서,
   * 화각을 좁히고 자차에 붙인다(1:1 에서 자차가 화면 높이의 약 17%).
   */
  private static final float[] EYE = {-19.5f, 0f, 11.8f}, EYE_N = {-15.5f, 0f, 9.6f};
  private static final float LOOK = 13f, LOOK_N = 6.5f;
  /** 0 넓은 창(2:1 이상) ~ 1 정사각에 가까운 창. onSurfaceChanged 에서 정한다. */
  private float narrow;
  /** 주차(P) 카메라: 자차 왼쪽 뒤 위에서 차를 가까이 내려다본다. 천천히 좌우로 조금 돈다. */
  private static final float PARK_DIST = 9.5f, PARK_ELEV = 30f, PARK_AZ = 145f;
  private float clock;
  private final float[] look3 = new float[3];
  /** 화면 갱신 속도 측정. */
  private long fpsStartNs;
  private int fpsFrames;

  private FloatBuffer dyn;
  /** 꼭짓점을 자바 배열에 모았다가 한 번에 넘긴다(FloatBuffer.put 을 꼭짓점마다 부르면 프레임당 수 ms 걸린다). */
  private float[] stage;
  private int stageLen;
  private int dynCount;
  /** 바닥 꼭짓점: 위치 3, 색 4, 띠 무늬(u 띠 폭 0~1, v 땅에 고정된 앞뒤 거리[m], 스타일) 3. */
  private static final int FLAT_STRIDE = 10;
  /**
   * 바닥 띠 스타일(셰이더가 띠 폭 방향 u·앞뒤 v 로 모양을 만든다, CommaBev 벤치마크).
   * 기하는 연속 띠 하나만 만들고 가장자리 부드럽게·점선 자르기·복선·번짐·광택은 픽셀마다 계산해서
   * 계단 없는 가장자리와 끝이 부드러운 점선이 된다.
   */
  private static final float ST_PLAIN = 0, ST_LINE = 1, ST_DASH = 2, ST_DOUBLE = 3, ST_GLOW = 4, ST_GLOW_DASH = 5, ST_PATH = 6;
  /** 셰이더 선이 가장자리를 부드럽게 녹이는 만큼 띠를 넓혀서, 눈에 보이는 굵기를 예전과 맞춘다. */
  private static final float AA_WIDEN = 1.35f;
  /** 바닥 그림 투명도 배율. 주차(P) 중엔 차선·경로·노면을 옅게 한다. */
  private float aMul = 1f;

  private Meshes.Mesh car, truck, moto;
  private long lastMs = -1;
  private float odo;     // 점선 위상용 누적 주행거리
  private float blinkPhase;
  /** 차선변경 대기 숨쉬기용 시계[s]. */
  private float lcClock;
  private int width = 1, height = 1;

  private final Id4Model id4, clay;
  private final GroundText groundText = new GroundText();
  private static final float[] NAV_WHITE = {0.96f, 0.97f, 1.00f};
  private static final float[] CAM_RED = {1.00f, 0.25f, 0.22f};
  private static final float[] LIGHT_RED = {1.00f, 0.22f, 0.20f};
  private static final float[] LIGHT_GREEN = {0.20f, 0.90f, 0.45f};
  private static final float[] LIGHT_LEFT = {0.30f, 0.85f, 1.00f};
  /** 주변 차 단색(테슬라 시각화처럼 모두 같은 밝은 회백색). */
  private static final float[] CLAY = {0.80f, 0.82f, 0.86f};
  /** 사각지대 경고 차 색. */
  private static final float[] DANGER_PAINT = {0.92f, 0.20f, 0.18f};
  private static final float[] LIGHT = {-0.35f, 0.45f, 0.82f};
  /** 자차 도장 덮어쓰기(0 이면 모델 원래 색 Arctic Blue Metallic 그대로). */
  private static final float[] ID4_PAINT = {0.80f, 0.82f, 0.86f};
  private static final float ID4_PAINT_MIX = 0f;

  private final Ambience amb;
  private final Scene3D scene = new Scene3D();
  /** 다른 차를 그리는 쪽. 리얼리티뷰를 처음 그릴 때 연다. */
  private final FilamentCars filament;
  private boolean filamentNew;
  /** 3D 장면의 주변 차: 승용차, 트럭, 이륜차. */
  private final Id4Model body = new Id4Model("car.bin.gz", "sedan.bin.gz"), truckBody = new Id4Model("truck.bin.gz"), riderBody = new Id4Model("rider.bin.gz");
  private final Id4Model mini = new Id4Model("mini.bin.gz"), sedan = new Id4Model("sedan.bin.gz"), suv = new Id4Model("suv.bin.gz"), van = new Id4Model("van.bin.gz"), pickup = new Id4Model("pickup.bin.gz"), bus = new Id4Model("bus.bin.gz"), person = new Id4Model("person.bin.gz"), tree = new Id4Model("tree.bin.gz"), bush = new Id4Model("bush.bin.gz");
  /** 카메라 영상에서 알아낸 주변(리얼리티뷰). */
  private final Surround around = new Surround();
  /** 리얼리티뷰를 켰는가(화면 쪽에서 바꾼다). */
  volatile boolean realityOn;
  private float fogNear = FAR * 0.45f, fogFar = FAR;

  BevRenderer(android.content.Context ctx, FrameSource source, Id4Model id4, Id4Model clay, Ambience amb) {
    filament = new FilamentCars(ctx);
    body.load(ctx);
    truckBody.load(ctx);
    riderBody.load(ctx);
    for (Id4Model m : new Id4Model[]{mini, sedan, suv, van, pickup, bus, person, tree, bush}) m.load(ctx);
    this.source = source; this.id4 = id4; this.clay = clay; this.amb = amb;
  }

  @Override public void onSurfaceCreated(GL10 gl, EGLConfig config) {
    flatProg = GlUtil.program(
        "uniform mat4 uMvp; attribute vec3 aPos; attribute vec4 aCol; attribute vec3 aUv;" +
        "varying vec4 vCol; varying float vDist; varying vec3 vUv;" +
        "void main(){ vCol=aCol; vDist=aPos.x; vUv=aUv; gl_Position=uMvp*vec4(aPos,1.0); }",
        "#ifdef GL_FRAGMENT_PRECISION_HIGH\nprecision highp float;\n#else\nprecision mediump float;\n#endif\n" +
        "varying vec4 vCol; varying float vDist; varying vec3 vUv; uniform vec3 uFog; uniform vec2 uFogRange; uniform float uTime;" +
        "void main(){ vec3 c=vCol.rgb; float a=vCol.a; float st=vUv.z;" +
        " if(st>0.5){ float u=clamp(vUv.x,0.0,1.0); float e=min(u,1.0-u); float g=(u-0.5)*2.0;" +
        // 1 실선 · 2 점선(10 m 마다 4 m, 끝 0.25 m 부드럽게) · 3 복선(중앙선) · 4 번짐 · 5 점선 번짐 · 6 경로 띠
        "  float ph=mod(vUv.y,10.0); float dash=smoothstep(0.0,0.25,ph)*(1.0-smoothstep(3.75,4.0,ph));" +
        "  if(st<1.5) a*=smoothstep(0.0,0.2,e);" +
        "  else if(st<2.5) a*=smoothstep(0.0,0.2,e)*dash;" +
        "  else if(st<3.5){ float l=smoothstep(0.0,0.08,u)*(1.0-smoothstep(0.30,0.38,u));" +
        "   float r=smoothstep(0.62,0.70,u)*(1.0-smoothstep(0.92,1.0,u)); a*=max(l,r); }" +
        "  else if(st<4.5) a*=exp(-g*g*3.2);" +
        "  else if(st<5.5) a*=exp(-g*g*3.2)*(0.25+0.75*dash);" +
        "  else { float d=abs(g); float body=1.0-smoothstep(0.62,1.0,d); float sheen=exp(-d*d*4.0);" +
        // 경로: 가장자리는 녹아들고 가운데는 은은한 광택, 앞으로 흐르는 물결
        "   float flow=0.5+0.5*sin(vDist*0.45-uTime*3.0);" +
        "   c=c*(0.90+0.12*flow)+vec3(0.10)*sheen; a*=body*(0.80+0.20*sheen); }" +
        " }" +
        " float f=smoothstep(uFogRange.x,uFogRange.y,vDist);" +
        " gl_FragColor=vec4(mix(c,uFog,f), a*(1.0-f*0.9)); }");
    fPos = GLES20.glGetAttribLocation(flatProg, "aPos");
    fCol = GLES20.glGetAttribLocation(flatProg, "aCol");
    fUv = GLES20.glGetAttribLocation(flatProg, "aUv");
    fTime = GLES20.glGetUniformLocation(flatProg, "uTime");
    fMvp = GLES20.glGetUniformLocation(flatProg, "uMvp");
    fFog = GLES20.glGetUniformLocation(flatProg, "uFog");
    fFogRange = GLES20.glGetUniformLocation(flatProg, "uFogRange");

    litProg = GlUtil.program(
        "uniform mat4 uMvp; uniform mat4 uModel; attribute vec3 aPos; attribute vec3 aNrm; attribute vec4 aMat; attribute float aRim;" +
        "varying vec3 vN; varying vec3 vW; varying vec4 vMat; varying vec3 vL; varying float vRim;" +
        "void main(){ vec4 w=uModel*vec4(aPos,1.0); vW=w.xyz; vL=aPos; vN=normalize((uModel*vec4(aNrm,0.0)).xyz); vMat=aMat; vRim=aRim;" +
        " gl_Position=uMvp*vec4(aPos,1.0); }",
        "precision mediump float; varying vec3 vN; varying vec3 vW; varying vec4 vMat; varying vec3 vL; varying float vRim;" +
        "uniform vec3 uPaint; uniform float uAlpha; uniform vec3 uLight; uniform vec3 uEye; uniform vec3 uFog; uniform vec2 uFogRange;" +
        "uniform vec3 uLamp; uniform float uHalfW; uniform float uMono;" +   // x 브레이크, y 왼깜빡이, z 오른깜빡이, uMono 단색
        // 가짜 환경 반사: 반사 방향이 위를 볼수록 밝은 하늘, 아래면 어두운 노면
        "vec3 env(vec3 r){ float up=clamp(r.z*0.5+0.5,0.0,1.0);" +
        " return mix(vec3(0.05,0.055,0.065), vec3(0.62,0.68,0.80), smoothstep(0.45,0.95,up)) + vec3(0.35)*smoothstep(0.93,1.0,up); }" +
        "void main(){" +
        " vec3 n=normalize(vN); vec3 v=normalize(uEye-vW); vec3 l=normalize(uLight); vec3 r=reflect(-v,n);" +
        " float glass=clamp(vMat.x,0.0,1.0)*(1.0-uMono), dark=clamp(vMat.y,0.0,1.0)*(1.0-uMono), rimW=clamp(vRim,0.0,1.0)*(1.0-uMono);" +
        " float ndv=max(dot(n,v),0.0); float fres=0.04+0.96*pow(1.0-ndv,5.0);" +
        " float diff=max(dot(n,l),0.0); float sky=0.5+0.5*n.z; vec3 h=normalize(l+v); float nh=max(dot(n,h),0.0);" +
        " vec3 paint=uPaint*(0.26+0.22*sky+0.58*diff) + env(r)*mix(0.06,0.55,fres) + vec3(pow(nh,48.0)*0.45);" +
        " vec3 glassC=vec3(0.025,0.03,0.04) + env(r)*mix(0.10,0.75,fres) + vec3(pow(nh,120.0)*1.1);" +
        " vec3 darkC=vec3(0.035,0.037,0.042)*(0.5+0.7*diff) + env(r)*0.03;" +
        " vec3 rimC=vec3(0.36,0.38,0.42)*(0.55+0.45*sky) + env(r)*0.18;" +
        " vec3 c=mix(mix(mix(paint,glassC,glass),darkC,dark),rimC,rimW);" +
        " float side=vL.y>0.0?uLamp.y:uLamp.z; float outer=smoothstep(0.42,0.60,abs(vL.y)/uHalfW);" +
        " vec3 amber=vec3(1.0,0.62,0.10)*1.15;" +
        " vec3 tailC=mix(vec3(0.42,0.03,0.03)+uLamp.x*vec3(0.80,0.10,0.07), amber, side*outer);" +
        " vec3 headC=mix(vec3(0.86,0.92,1.0), amber, side*outer);" +
        " float tw=clamp(vMat.z,0.0,1.0)*mix(1.0,uLamp.x,uMono), hw=clamp(vMat.w,0.0,1.0)*(1.0-uMono);" +
        " c=mix(c,tailC,tw); c=mix(c,headC,hw);" +
        " float f=smoothstep(uFogRange.x,uFogRange.y,vW.x);" +
        " gl_FragColor=vec4(mix(c,uFog,f), uAlpha); }");
    lPos = GLES20.glGetAttribLocation(litProg, "aPos");
    lNrm = GLES20.glGetAttribLocation(litProg, "aNrm");
    lMat = GLES20.glGetAttribLocation(litProg, "aMat");
    lRim = GLES20.glGetAttribLocation(litProg, "aRim");
    lMvp = GLES20.glGetUniformLocation(litProg, "uMvp");
    lModel = GLES20.glGetUniformLocation(litProg, "uModel");
    lPaint = GLES20.glGetUniformLocation(litProg, "uPaint");
    lAlpha = GLES20.glGetUniformLocation(litProg, "uAlpha");
    lLight = GLES20.glGetUniformLocation(litProg, "uLight");
    lEye = GLES20.glGetUniformLocation(litProg, "uEye");
    lFog = GLES20.glGetUniformLocation(litProg, "uFog");
    lFogRange = GLES20.glGetUniformLocation(litProg, "uFogRange");
    lLamp = GLES20.glGetUniformLocation(litProg, "uLamp");
    lHalfW = GLES20.glGetUniformLocation(litProg, "uHalfW");
    lMono = GLES20.glGetUniformLocation(litProg, "uMono");

    id4.init();
    clay.init();
    groundText.init();
    scene.init();
    filamentNew = true;
    body.init();
    truckBody.init();
    riderBody.init();
    for (Id4Model m : new Id4Model[]{mini, sedan, suv, van, pickup, bus, person, tree, bush}) m.init();
    car = Meshes.car();
    truck = Meshes.truck();
    moto = Meshes.moto();
    dyn = GlUtil.floats(FLAT_STRIDE * 120000);
    stage = new float[FLAT_STRIDE * 120000];
    GLES20.glClearColor(BG[0], BG[1], BG[2], 1f);
  }

  @Override public void onSurfaceChanged(GL10 gl, int w, int h) {
    width = w; height = h;
    GLES20.glViewport(0, 0, w, h);
    float aspect = (float) w / h;
    // 와이드(1.9:1 이상)는 세로 38°(가로 약 66°). 창이 좁아질수록(엔미러 앱페어 반반 ≈ 1:1) 가로를 다 지키지 않고
    // 세로 50° 까지만 넓히고 카메라를 차에 붙인다(narrow). 세로로 긴 창은 가로 44° 는 보이게 세로를 70° 까지 넓힌다.
    narrow = Math.max(0f, Math.min(1f, (1.9f - aspect) / 0.9f));
    float fovY = 38f + 12f * narrow;
    if (aspect < 1f) fovY = (float) Math.min(70.0, Math.max(fovY, Math.toDegrees(2 * Math.atan(Math.tan(Math.toRadians(22)) / aspect))));
    Matrix.perspectiveM(proj, 0, fovY, aspect, 0.5f, 400f);
    // 3D 장면: 세로 32°. 세로로 긴 창은 가로 36° 가 보이게 세로를 넓힌다.
    float real = 32f + 6f * narrow;
    if (aspect < 1f) real = (float) Math.min(64.0, Math.max(real, Math.toDegrees(2 * Math.atan(Math.tan(Math.toRadians(18)) / aspect))));
    Matrix.perspectiveM(projReal, 0, real, aspect, 1.0f, 1500f);
  }

  @Override public void onDrawFrame(GL10 gl) {
    long now = SystemClock.uptimeMillis();
    long ns = System.nanoTime();   // ms 단위면 16/17 ms 가 번갈아 움직임이 미세하게 떨린다
    float dt = lastMs < 0 ? 0.016f : Math.min(0.1f, (ns - lastMs) / 1e9f);
    lastMs = ns;
    if (++fpsFrames >= 30 || ns - fpsStartNs > 2_000_000_000L) {
      if (fpsStartNs > 0) world.fps = fpsFrames * 1e9f / Math.max(1, ns - fpsStartNs);
      fpsStartNs = ns;
      fpsFrames = 0;
    }
    clock += dt;
    world.update(source.current(now), dt);
    boolean reality = realityOn && world.park < 0.5f;   // 주차(P) 중엔 원래의 주차 화면
    world.reality = reality;
    odo += world.speed * dt;
    blinkPhase = (blinkPhase + dt) % 0.8f;
    lcClock = (lcClock + dt) % 16f;
    rainbowPhase = (rainbowPhase + dt * 0.35f) % 1f;
    updateAmbience(dt);
    if (reality) { drawReality(now, dt); return; }
    // 카메라 영상 인식(있으면): 레이더에 없는 차·사람·이륜차·신호등을 더하고, 노란 중앙선을 칠한다. 없으면 콤마 데이터만 그린다.
    java.util.List<World.Obj> objs = new java.util.ArrayList<>(world.objs);
    java.util.Collections.sort(objs, FAR_FIRST);
    around.update(world.last, source.visionOverlay(now), objs, dt);

    // 카메라: 자차 뒤 위. 바라보는 점을 조향에 따라 살짝 옆으로 돌려 커브에서 앞길이 보이게 한다.
    // 크기는 늘 같다. 옆·뒤에 차가 와도 물러나지 않는다(사용자 요청 2026-12-22). 대신 평소에도 조금 물러나 있어 바로 뒤 옆 차로가 조금 보인다.
    float nw = narrow;
    for (int i = 0; i < 3; i++) eye[i] = EYE[i] + (EYE_N[i] - EYE[i]) * nw;
    look3[0] = LOOK + (LOOK_N - LOOK) * nw;
    look3[1] = Math.max(-6f, Math.min(6f, world.steer * 0.04f));
    look3[2] = 0f;
    // 주차(P): 자차 왼쪽 뒤 위에서 가까이. 천천히 ±12° 좌우로 돈다.
    float pk = world.park, ps = pk * pk * (3f - 2f * pk);
    if (ps > 0.001f) {
      double az = Math.toRadians(PARK_AZ + 12f * Math.sin(clock * 2 * Math.PI / 40f)), el = Math.toRadians(PARK_ELEV);
      float d = PARK_DIST - 1.5f * nw;
      float[] pe = {EGO_CX + d * (float) (Math.cos(el) * Math.cos(az)), d * (float) (Math.cos(el) * Math.sin(az)), d * (float) Math.sin(el)};
      float[] pl = {EGO_CX + 0.6f, 0f, 0.5f};
      for (int i = 0; i < 3; i++) { eye[i] += (pe[i] - eye[i]) * ps; look3[i] += (pl[i] - look3[i]) * ps; }
    }
    Matrix.setLookAtM(view, 0, eye[0], eye[1], eye[2], look3[0], look3[1], look3[2], 0f, 0f, 1f);
    Matrix.multiplyMM(vp, 0, proj, 0, view, 0);

    GLES20.glClearColor(BG[0], BG[1], BG[2], 1f);
    GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT | GLES20.GL_DEPTH_BUFFER_BIT);
    GLES20.glEnable(GLES20.GL_BLEND);
    GLES20.glBlendFunc(GLES20.GL_SRC_ALPHA, GLES20.GL_ONE_MINUS_SRC_ALPHA);
    GLES20.glDisable(GLES20.GL_CULL_FACE);

    // ---- 바닥 레이어: 깊이 테스트 없이 순서대로, 깊이는 기록 ----
    GLES20.glDisable(GLES20.GL_DEPTH_TEST);
    GLES20.glDepthMask(true);
    sky();
    beginFlat();
    quad(BEHIND - 30, 70, FAR + 200, -70, 0f, GROUND, 1f, GROUND, 1f);
    egoPool();
    parkingStalls();
    aMul = 1f - ps;   // 주차 중엔 노면·차선·경로를 감춘다(주차장에서 모델 차선은 의미가 없다)
    roadSurface();
    edges();
    lanes();
    bsdZones();
    routeLine();
    navMarks();
    path();
    modelMarks();
    blinkerArrows();
    aMul = 1f;
    flushFlat();
    if (ps < 0.99f) { navTexts(); modelTexts(); }
    beginFlat();
    shadows();
    seenFlatShadows();
    flushFlat();

    // ---- 차량 ----
    GLES20.glEnable(GLES20.GL_DEPTH_TEST);
    GLES20.glDepthFunc(GLES20.GL_LEQUAL);
    useLit();
    // 먼 차부터(겹칠 때 투명도 처리 순서)
    float[] drawX = separate(objs);
    for (int i = 0; i < objs.size(); i++) {
      World.Obj o = objs.get(i);
      drawCar(o, drawX[i], o.alpha);
    }
    drawSeenFlat(1f - ps);
    drawEgo();
    weatherOverlay(dt);
  }

  /** 영상에서만 본 것의 바닥 그림자(버드아이뷰). */
  private void seenFlatShadows() {
    float[] black = {0f, 0f, 0f};
    for (Surround.Seen o : around.objs) {
      float a = o.shown * o.clear * (1f - world.park);
      if (a < 0.02f || "light".equals(o.kind)) continue;
      seenAt(o);
      boolean car = Surround.vehicle(o);
      ellipse(sa[0], sa[1], seenYaw(o), car ? Surround.length(o.shape) * 0.62f : ("rider".equals(o.kind) ? 1.3f : 0.55f), car ? 1.35f : 0.5f, 0.03f, black, 0.5f * a);
    }
  }

  /** 영상에서만 본 차·이륜차·사람·신호등(버드아이뷰). 다른 차와 같은 회백색 모형으로, 신호등은 본 자리 위에 켜진 색으로. */
  private void drawSeenFlat(float show) {
    boolean lights = false;
    for (Surround.Seen o : around.objs) {
      float a = o.shown * o.clear * show;
      if (a < 0.02f) continue;
      if ("light".equals(o.kind)) { lights |= !o.signal.isEmpty(); continue; }
      seenAt(o);
      float hd = seenYaw(o);
      if ("person".equals(o.kind)) {
        float k = Math.max(0.65f, Math.min(1.12f, o.height / 1.72f)) * 1.15f;   // 위에서 멀리 보므로 조금 크게
        Matrix.setIdentityM(model, 0);
        Matrix.translateM(model, 0, sa[0], sa[1], 0f);
        Matrix.rotateM(model, 0, (float) Math.toDegrees(hd), 0, 0, 1);
        Matrix.scaleM(model, 0, k, k, k);
        Matrix.multiplyMM(mvp, 0, vp, 0, model, 0);
        person.draw(mvp, model, eye, LIGHT, HORIZON, fogNear, fogFar, 0f, false, false, CLAY, 0f, true, a);
        continue;
      }
      boolean big = "truck".equals(o.shape) || "bus".equals(o.shape);
      if (Surround.vehicle(o) && !big) {
        Matrix.setIdentityM(model, 0);
        Matrix.translateM(model, 0, sa[0], sa[1], 0f);
        Matrix.rotateM(model, 0, (float) Math.toDegrees(hd), 0, 0, 1);
        Matrix.multiplyMM(mvp, 0, vp, 0, model, 0);
        if (clay.draw(mvp, model, eye, LIGHT, HORIZON, fogNear, fogFar, 0f, false, false, CLAY, 0f, true, a)) continue;
      }
      useLit();
      drawMesh(big ? truck : (Surround.vehicle(o) ? car : moto), sa[0], sa[1], hd, CLAY, a, 0f, false, false);
    }
    if (lights) {
      beginFlat();
      for (Surround.Seen o : around.objs) {
        if (!"light".equals(o.kind) || o.signal.isEmpty()) continue;
        float a = o.shown * o.clear * show;
        if (a < 0.02f) continue;
        around.toCar(o.wx, o.wy, sa);
        float[] c = "r".equals(o.signal) ? LIGHT_RED : ("g".equals(o.signal) ? LIGHT_GREEN : BLINK_AMBER);
        float at = "r".equals(o.signal) ? 0.62f : ("g".equals(o.signal) ? -0.62f : 0f);
        vquad(sa[0], sa[1] + 1.05f, sa[0], sa[1] - 1.05f, SIGNAL_Z - 0.36f, SIGNAL_Z + 0.36f, HOUSING, 0.92f * a);
        disc(sa[0] - 0.05f, sa[1] + at, SIGNAL_Z, 0.95f, c, 0.45f * a, 0f);   // 번짐
        disc(sa[0] - 0.10f, sa[1] + at, SIGNAL_Z, 0.28f, c, a, a);
      }
      flushFlat();
    }
    useLit();
  }

  /** 뒤(자차 쪽)를 보는 세로 원판. 가운데 투명도 in, 가장자리 out. */
  private void disc(float x, float y, float z, float r, float[] c, float in, float out) {
    final int seg = 18;
    for (int k = 0; k < seg; k++) {
      double p = 2 * Math.PI * k / seg, q = 2 * Math.PI * (k + 1) / seg;
      vert(x, y, z, c, in);
      vert(x, y + r * (float) Math.cos(p), z + r * (float) Math.sin(p), c, out);
      vert(x, y + r * (float) Math.cos(q), z + r * (float) Math.sin(q), c, out);
    }
  }

  private void useLit() {
    GLES20.glUseProgram(litProg);
    GLES20.glUniform3f(lLight, LIGHT[0], LIGHT[1], LIGHT[2]);
    GLES20.glUniform3f(lEye, eye[0], eye[1], eye[2]);
    GLES20.glUniform3fv(lFog, 1, HORIZON, 0);
    GLES20.glUniform2f(lFogRange, fogNear, fogFar);
  }

  /** 주변 차 모형. x 는 뒤 범퍼(레이더 거리)라 메시 중심을 길이/2 만큼 앞에 둔다. 사각지대 경고 차는 빨갛게(테슬라처럼), 나머지는 회백색. */
  private void drawCar(World.Obj o, float x, float alpha) {
    Meshes.Mesh m = meshFor(o);
    float hd = heading(o);
    // 사각지대 경고 차는 빨강, 끼어드는 차(radard leadsCutIn)는 호박색, 나머지는 회백색
    float[] paint = o.danger > 0.01f ? mix(CLAY, DANGER_PAINT, o.danger)
        : (o.cut > 0.02f ? mix(CLAY, CUTIN_PAINT, 0.85f * o.cut) : CLAY);
    if (m == car) {
      Matrix.setIdentityM(model, 0);
      Matrix.translateM(model, 0, x + clay.length / 2, -o.y, 0f);
      Matrix.rotateM(model, 0, (float) Math.toDegrees(hd), 0, 0, 1);
      Matrix.multiplyMM(mvp, 0, vp, 0, model, 0);
      if (clay.draw(mvp, model, eye, LIGHT, HORIZON, fogNear, fogFar, o.brake, false, false, paint, 0f, true, alpha)) return;
      GLES20.glUseProgram(litProg);
    }
    drawMesh(m, x + m.length / 2, -o.y, hd, paint, alpha, o.brake, false, false);
  }

  private void drawEgo() {
    // 자차: 모델 원점은 카메라(앞 유리). 앞 범퍼가 x=+1.52 이므로 차 중심은 1.52 - 길이/2.
    Frame lf = world.last;
    boolean blinkOn = blinkPhase < 0.4f;
    float brake = lf != null && lf.brake ? 1f : 0f;
    boolean bl = lf != null && lf.blinkL && blinkOn, br = lf != null && lf.blinkR && blinkOn;
    // 자차 모형. 앞 범퍼를 x=+1.52 에 맞춘다. 아직 못 읽었으면 단순 차체로 대신 그린다.
    Matrix.setIdentityM(model, 0);
    Matrix.translateM(model, 0, Frame.RADAR_TO_CAMERA - id4.length / 2, 0f, 0f);
    Matrix.multiplyMM(mvp, 0, vp, 0, model, 0);
    // 밤엔 가로등 빛 줄이 도장 위로 흘러간다(주행거리 위상이라 서면 멈춘다). 주차 중엔 끈다.
    id4.sweepPos = mod(odo, 9f);
    id4.sweepAmt = Math.max(0f, 1f - world.daylight * 1.4f) * 0.85f * (1f - world.park);
    if (!id4.draw(mvp, model, eye, LIGHT, HORIZON, fogNear, fogFar, brake, bl, br, ID4_PAINT, ID4_PAINT_MIX)) {
      GLES20.glUseProgram(litProg);
      drawMesh(car, EGO_CX, 0f, 0f, EGO_PAINT, 1f, brake, bl, br);
    }
  }

  // ------------------------------------------------------------------ 리얼리티뷰(3D 장면, Scene3D)

  // 선형 밝기(반사율)
  private static final float[] M_ASPHALT = {0.112f, 0.115f, 0.121f}, M_WHITE = {0.80f, 0.80f, 0.78f}, M_YELLOW = {0.80f, 0.47f, 0.05f};
  private static final float[] M_CURB = {0.42f, 0.42f, 0.40f}, M_WALK = {0.30f, 0.295f, 0.28f}, M_GROUND = {0.17f, 0.175f, 0.15f}, M_GRASS = {0.115f, 0.135f, 0.065f};
  /** 색을 모르는 주변 차의 도장색, 사각지대 경고 색, 끼어드는 차 색(선형). */
  private static final float[] CAR_SILVER = {0.44f, 0.455f, 0.475f}, CAR_DANGER = {0.80f, 0.03f, 0.02f}, CAR_CUTIN = {0.88f, 0.19f, 0.005f};
  private static final float[] V15_BLUE = {0.07f, 0.45f, 0.93f};
  private static final float[] CHEVRON = {0.45f, 0.83f, 1.00f}, CHEVRON_CORE = {0.88f, 0.97f, 1.00f}, CHEVRON_WAIT = {1.00f, 0.94f, 0.74f};
  private static final float[] GLOW_RED = {1.00f, 0.10f, 0.05f}, GLOW_WHITE = {1.00f, 0.96f, 0.88f}, GLOW_AMBER = {1.00f, 0.55f, 0.08f}, BLACK = {0f, 0f, 0f};
  /** 바닥에 얹는 그림(경로·정지선)이 보이는 앞 거리[m]. */
  private static final float MARKS = 90f;
  /** 추적 카메라: 평소, 옆·뒤에 차가 있을 때. 세로 화각 32°(가로가 넓은 창). */
  private static final float[] CAM = {-13.5f, 0f, 5.3f}, CAM_REAR = {-22f, 0f, 10.5f};
  private final float[] projReal = new float[16];
  private final float[] roadX = new float[96], roadL = new float[96], roadR = new float[96];
  private int roadN;

  /**
   * 콤마가 잰 도로·차선·차를 3D 장면으로 다시 세워 차 뒤 위에서 본다. 모두 같은 좌표와 카메라라 크기·방향·원근이 맞는다.
   * 영상 인식 결과가 함께 오면(Frame.seen·cells) 차의 색·모양, 레이더에 안 잡힌 차와 사람, 길가 건물·담·나무를 더한다.
   * 사진을 붙이지 않고 색·크기·자리만 쓴다. 인식하지 않은 것은 그리지 않는다.
   */
  private void drawReality(long now, float dt) {
    Frame f = world.last;
    float cloud = Math.min(1f, shownCloud), day = shownDay * (1f - 0.15f * cloud), night = 1f - Math.min(1f, shownDay * 1.6f);
    scene.move(world.speed, f == null ? 0f : f.yaw, dt);
    scene.light(day, cloud, shownFog);
    java.util.List<World.Obj> objs = new java.util.ArrayList<>(world.objs);
    java.util.Collections.sort(objs, FAR_FIRST);
    float[] drawX = separate(objs);
    around.update(f, source.visionOverlay(now), objs, dt);

    if (Scene3D.quality < 2) {
      scene.shadows();
      for (int i = 0; i < objs.size(); i++) {
        World.Obj o = objs.get(i);
        if (o.alpha > 0.3f) scene.caster(bodyFor(o), drawX[i] + lengthOf(o) / 2, -o.y, heading(o));
      }
      seenShadows();
      scene.caster(body, EGO_CX, 0f, 0f);
      scene.endShadows(width, height);
    }

    rearHold = world.rearPresence() > 0.3f ? 2f : Math.max(0f, rearHold - dt);
    if (!stepOrbit(dt)) rearView += ((rearHold > 0f ? 1f : 0f) - rearView) * (1f - (float) Math.exp(-dt / 0.8f));   // 손으로 보는 동안은 저절로 물러나지 않는다
    float rv = rearView * rearView * (3f - 2f * rearView);
    for (int i = 0; i < 3; i++) eye[i] = CAM[i] + (CAM_REAR[i] - CAM[i]) * rv;
    look3[0] = 11f - 4f * rv;
    look3[1] = Math.max(-4f, Math.min(4f, world.steer * 0.03f));
    look3[2] = 0.35f;
    centerOnEgo(look3);
    orbit(eye);
    orbit(look3);
    Matrix.setLookAtM(view, 0, eye[0], eye[1], eye[2], look3[0], look3[1], look3[2], 0f, 0f, 1f);
    Matrix.multiplyMM(vp, 0, projReal, 0, view, 0);

    if (filamentNew) { filamentNew = false; filament.init(); }
    filament.resize(width, height);
    listCars(objs, drawX, filament.ready());
    if (filament.ready()) {   // 다른 차는 Filament 가 따로 그리는 동안 우리는 길을 그린다
      scene.lightTo(filament, projReal, view);
      boolean any = false;
      for (Car c : cars) if (!c.plain) { filament.put(c.shape, c.x, c.y, c.yaw, c.paint, c.brake, night); any = true; }
      if (!filament.render() && any) for (Car c : cars) c.plain = true;   // 그리다 문제가 생겼으면 이번 장면부터 우리가 그린다
    }

    openView(dt);
    scene.begin(vp, eye);
    stepCurbs(dt);
    final boolean known = world.edgeX[0] != null && world.edgeX[1] != null;
    around.widen(new Surround.Edge() {
      @Override public float at(int side, float x) { return known ? -roadEdge(side, x) : -side * 8f; }
    }, dt);
    buildRoad();
    scene.flushGround();

    // 바닥에 얹는 그림: 차 밑 그늘, 등화가 비친 빛, 경로, 사각지대, 정지 지점
    for (int i = 0; i < objs.size(); i++) {
      World.Obj o = objs.get(i);
      Meshes.Mesh m = meshFor(o);
      float len = lengthOf(o), cx = drawX[i] + len / 2, h = heading(o);
      scene.pool(cx, -o.y, h, len * 0.60f, m.width * 0.78f, 0.02f, BLACK, 0.72f * o.alpha, false);
      float red = o.alpha * (0.16f * night + 0.35f * o.brake);
      if (!o.oncoming && !o.facing && red > 0.02f) scene.pool(drawX[i] - 1.1f, -o.y, o.heading, 2.0f, 1.5f, 0.025f, GLOW_RED, red, true);
      if (o.cut > 0.02f) {   // 끼어드는 차: 바닥 호박색 빛이 깜빡이 박자로 맥박친다(버드아이뷰와 같다)
        float pulse = 0.65f + 0.35f * (float) Math.cos(blinkPhase / 0.8f * 2.0 * Math.PI);
        scene.pool(cx, -o.y, h, len * 0.85f, m.width * 1.5f, 0.026f, GLOW_AMBER, 0.75f * pulse * o.cut * o.alpha, true);
      }
    }
    seenPools(night);
    scene.pool(EGO_CX, 0f, 0f, 2.75f, 1.45f, 0.02f, BLACK, 0.78f, false);
    if (f != null && f.brake) scene.pool(Frame.REAR_BUMPER - 1.2f, 0f, 0f, 2.2f, 1.7f, 0.025f, GLOW_RED, 0.28f + 0.25f * night, true);
    scene.flushGlow(true);
    fogNear = 1e4f;
    fogFar = 2e4f;
    beginFlat();
    bsdZones();
    navMarks();
    realityPath(night);
    if (world.pathX != null) {   // 주행 모델의 계획: 감속 구간, 앞차가 있을 곳(정지 지점은 아래 장막)
      slowMarks(1.02f, 1.22f);
      leadMarks(NAV_WHITE, 0.5f, 1.5f);   // 진한 파란 경로 위라 희고 굵게
    }
    stopCurtain();
    flushFlat();

    buildSides(night);
    scene.flushSolid();
    scene.beginCars();
    boolean blinkOn = blinkPhase < 0.4f, bl = f != null && f.blinkL && blinkOn, br = f != null && f.blinkR && blinkOn;
    float brake = f != null && f.brake ? 1f : 0f;
    // 밤엔 가로등 빛 줄이 도장 위로 흘러간다(주행거리 위상이라 서면 멈춘다)
    scene.gloss(mod(odo, 9f), 0.30f * night, 1f, night);
    if (!scene.car(id4, Frame.RADAR_TO_CAMERA - id4.length / 2, 0f, 0f, ID4_PAINT, ID4_PAINT_MIX, 1f, brake, bl, br, night))
      scene.car(body, EGO_CX, 0f, 0f, CAR_SILVER, 1f, 1f, brake, bl, br, night);
    scene.gloss(0f, 0f, 0f, 0f);
    filament.await();
    boolean plain = true;
    for (int pass = 0; pass < 2; pass++) for (int i = 0; i < cars.size(); i++) {   // 다 보이는 차는 가까운 것부터, 비치는 차는 먼 것부터
      Car c = cars.get(pass == 0 ? i : cars.size() - 1 - i);
      if (c.alpha > 0.995f != (pass == 0)) continue;
      if (plain != c.plain) { if (c.plain) scene.beginCars(); else scene.beginSkins(filament.colorTex); plain = c.plain; }
      if (c.plain) scene.car(c.body, c.x, c.y, c.yaw, c.paint, 1f, c.alpha, c.brake, false, false, night);
      else scene.skin(c.body, c.x, c.y, c.yaw, c.alpha);
    }
    if (!plain) scene.beginCars();
    drawSeen(night);

    // 등화 번짐(그 등이 비추는 쪽에서 볼 때만)
    for (int i = 0; i < objs.size(); i++) {
      World.Obj o = objs.get(i);
      if (o.kind == 4 || o.kind == 5) continue;
      Meshes.Mesh m = meshFor(o);
      int fwd = o.oncoming || o.facing ? -1 : 1;
      float len = lengthOf(o), cx = drawX[i] + len / 2, half = m.width * 0.40f, z = len > 6f ? 0.82f : 0.95f;
      for (int s = -1; s <= 1; s += 2) {
        lampGlow(cx - fwd * len / 2, -o.y + s * half, z, 0.50f + 0.25f * o.brake, GLOW_RED, o.alpha * (0.28f * night + 0.45f * o.brake), -fwd);
        lampGlow(cx + fwd * len / 2, -o.y + s * half, 0.72f, 0.95f, GLOW_WHITE, 0.75f * night * o.alpha, fwd);
      }
    }
    for (int s = -1; s <= 1; s += 2) {
      lampGlow(Frame.REAR_BUMPER, s * 0.72f, 1.0f, 0.45f + 0.25f * brake, GLOW_RED, 0.22f * night + 0.42f * brake, -1);
      lampGlow(Frame.RADAR_TO_CAMERA, s * 0.72f, 0.80f, 0.80f, GLOW_WHITE, 0.6f * night, 1);
      if (s > 0 ? bl : br) lampGlow(Frame.REAR_BUMPER, s * 0.80f, 1.0f, 0.55f, GLOW_AMBER, 0.6f, -1);
    }
    scene.flushGlow(false);
    GLES20.glDisable(GLES20.GL_DEPTH_TEST);
    beginFlat();
    chevrons();
    flushFlat();
    weatherOverlay(dt);
  }

  /** 도장색: 사각지대 경고(빨강)가 끼어들기(주황)보다 먼저다. */
  private float[] paintOf(World.Obj o) {
    float[] c = o.paint == null ? CAR_SILVER : o.paint;
    if (o.cut > 0.02f) c = mix(c, CAR_CUTIN, 0.85f * o.cut);
    return mix(c, CAR_DANGER, o.danger);
  }

  /** 이번 장면에 설 다른 차 한 대(레이더·빅모델 쪽과 영상 쪽을 한데 모은 것). */
  private static final class Car {
    Id4Model body;
    String shape;
    float[] paint;
    float x, y, yaw, len, alpha, brake, dist;
    final float[] box = new float[4];   // 화면에서 차지하는 자리: 왼쪽, 아래, 오른쪽, 위
    boolean plain;                      // Filament 대신 우리가 그린다
  }

  private final List<Car> cars = new ArrayList<>(), spare = new ArrayList<>();
  private final float[] corner = new float[8];

  /** 설 차를 모아 가까운 것부터 늘어놓는다. Filament 는 화소마다 맨 앞 차의 색 하나만 주므로, 비치는 차가 다른 차와 겹치면 더 흐린 쪽을 우리가 그린다. */
  private void listCars(List<World.Obj> objs, float[] drawX, boolean fila) {
    spare.addAll(cars);
    cars.clear();
    for (int i = 0; i < objs.size(); i++) {
      World.Obj o = objs.get(i);
      if (o.alpha > 0.02f) addCar(bodyFor(o), o.kind == 4 || o.kind == 5 ? "rider" : shapeOf(o), drawX[i] + lengthOf(o) / 2, -o.y, heading(o), lengthOf(o), paintOf(o), o.alpha, o.brake, fila);
    }
    for (Surround.Seen o : around.objs) {
      float a = o.shown * o.clear;
      if (a < 0.02f || !Surround.vehicle(o) && !"rider".equals(o.kind)) continue;
      seenAt(o);
      boolean car = Surround.vehicle(o);
      addCar(seenBody(o), car ? o.shape : "rider", sa[0], sa[1], seenYaw(o), car ? Surround.length(o.shape) : 2f, o.color == null ? CAR_SILVER : o.color, a, 0f, fila);
    }
    Collections.sort(cars, new Comparator<Car>() { @Override public int compare(Car a, Car b) { return Float.compare(a.dist, b.dist); } });
    for (int i = 0; i < cars.size(); i++) for (int j = i + 1; j < cars.size(); j++) {
      Car a = cars.get(i), b = cars.get(j);
      if (Math.min(a.alpha, b.alpha) > 0.995f || a.box[0] > b.box[2] || b.box[0] > a.box[2] || a.box[1] > b.box[3] || b.box[1] > a.box[3]) continue;
      (a.alpha < b.alpha ? a : b).plain = true;
    }
  }

  private void addCar(Id4Model body, String shape, float x, float y, float yaw, float len, float[] paint, float alpha, float brake, boolean fila) {
    Car c = spare.isEmpty() ? new Car() : spare.remove(spare.size() - 1);
    c.body = body; c.shape = shape; c.x = x; c.y = y; c.yaw = yaw; c.len = len; c.paint = paint; c.alpha = alpha; c.brake = brake;
    c.plain = !fila;
    c.dist = (float) Math.hypot(x - eye[0], y - eye[1]);
    float ch = (float) Math.cos(yaw) * len / 2, sh = (float) Math.sin(yaw) * len / 2, w = (len > 6f ? 2.9f : 2.3f) / len, top = len > 6f ? 3.4f : 2.1f;
    c.box[0] = c.box[1] = 9f;
    c.box[2] = c.box[3] = -9f;
    for (int i = 0; i < 8; i++) {
      float f = (i & 1) == 0 ? 1f : -1f, s = (i & 2) == 0 ? w : -w;
      corner[0] = x + ch * f - sh * s; corner[1] = y + sh * f + ch * s; corner[2] = (i & 4) == 0 ? 0f : top; corner[3] = 1f;
      Matrix.multiplyMV(corner, 4, vp, 0, corner, 0);
      if (corner[7] < 0.1f) { c.box[0] = c.box[1] = -9f; c.box[2] = c.box[3] = 9f; break; }   // 눈 옆이나 뒤에 걸친 차
      float u = corner[4] / corner[7], v = corner[5] / corner[7];
      c.box[0] = Math.min(c.box[0], u); c.box[1] = Math.min(c.box[1], v); c.box[2] = Math.max(c.box[2], u); c.box[3] = Math.max(c.box[3], v);
    }
    cars.add(c);
  }

  /** 화면이 물러날 때(GL 스레드). 다음에 그릴 때 다시 연다. */
  void release() {
    filament.close();
    filamentNew = true;
  }

  // 손으로 돌려 보기: 평소 시점에서 더 돈 각도[rad]와 거리 배율. 화면 스레드가 목표(want)를 바꾸고 그리는 쪽이 따라간다.
  private static final float ORBIT_HOLD = 4f, PITCH_MIN = -0.24f, PITCH_MAX = 1.08f, ZOOM_MIN = 0.45f, ZOOM_MAX = 2.4f, ORBIT_Z = 0.7f;
  private final float[] orbitWant = {0f, 0f, 1f}, orbitNow = {0f, 0f, 1f};
  private boolean orbitTouch;
  private float orbitIdle = ORBIT_HOLD;

  /** 손가락이 닿아 있는 동안 true. 떼고 4초 지나면 원래 시점으로 돌아간다. */
  synchronized void orbitTouch(boolean down) {
    orbitTouch = down;
    orbitIdle = 0f;
  }

  /** 끌기와 벌리기. dx, dy 는 화면 짧은 변에 대한 비율(오른쪽·아래 +), scale 은 손가락 사이가 벌어진 비율. */
  synchronized void orbitBy(float dx, float dy, float scale) {
    orbitWant[0] -= dx * 2.6f;
    orbitWant[1] = Math.max(PITCH_MIN, Math.min(PITCH_MAX, orbitWant[1] + dy * 1.6f));
    orbitWant[2] = Math.max(ZOOM_MIN, Math.min(ZOOM_MAX, orbitWant[2] / scale));
  }

  synchronized void orbitReset() {
    orbitTouch = false;
    orbitIdle = ORBIT_HOLD;
  }

  /** 한 프레임 진행. 손으로 보는 중(떼고 4초까지)이면 true. */
  private synchronized boolean stepOrbit(float dt) {
    if (!orbitTouch) orbitIdle += dt;
    boolean held = orbitTouch || orbitIdle < ORBIT_HOLD;
    if (!held && (orbitWant[0] != 0f || orbitWant[1] != 0f || orbitWant[2] != 1f)) {
      float turn = (float) (2 * Math.PI), full = Math.round(orbitWant[0] / turn) * turn;   // 여러 바퀴 돌렸어도 가까운 쪽으로 돌아온다
      orbitNow[0] -= full;
      orbitWant[0] = 0f;
      orbitWant[1] = 0f;
      orbitWant[2] = 1f;
    }
    float k = 1f - (float) Math.exp(-dt / (held ? 0.05f : 0.45f));
    for (int i = 0; i < 3; i++) orbitNow[i] += (orbitWant[i] - orbitNow[i]) * k;
    return held;
  }

  /** 앞(dir 1)이나 뒤(dir -1)로 비추는 등의 번짐. 옆으로 갈수록 옅어지고 반대쪽에서는 안 보인다. */
  private void lampGlow(float x, float y, float z, float r, float[] c, float a, int dir) {
    float dx = eye[0] - x, dy = eye[1] - y, dz = eye[2] - z;
    float facing = dir * dx / (float) Math.sqrt(dx * dx + dy * dy + dz * dz + 1e-3f);
    scene.glow(x, y, z, r, c, a * Math.max(0f, Math.min(1f, facing * 2f)));
  }

  /** 돌리거나 위에서 볼수록 바라보는 점을 내 차로 옮겨, 차가 화면 가운데로 오고 앞뒤가 함께 보이게 한다. */
  private void centerOnEgo(float[] look) {
    float turn = (float) Math.abs(Math.IEEEremainder(orbitNow[0], 2 * Math.PI)) / 1.0f, tilt = Math.max(0f, orbitNow[1]) / 0.7f;
    float c = Math.min(1f, (float) Math.hypot(turn, tilt));
    c = c * c * (3f - 2f * c);
    look[0] += (EGO_CX - look[0]) * c;
    look[1] += -look[1] * c;
    look[2] += (ORBIT_Z - look[2]) * c;
  }

  /** 점 p 를 내 차 중심 둘레로 돌리고 당긴다. */
  private void orbit(float[] p) {
    float x = (p[0] - EGO_CX) * orbitNow[2], y = p[1] * orbitNow[2], z = (p[2] - ORBIT_Z) * orbitNow[2];
    float cb = (float) Math.cos(orbitNow[1]), sb = (float) Math.sin(orbitNow[1]), ca = (float) Math.cos(orbitNow[0]), sa = (float) Math.sin(orbitNow[0]);
    float h = x * cb + z * sb;
    p[0] = EGO_CX + h * ca - y * sa;
    p[1] = h * sa + y * ca;
    p[2] = ORBIT_Z + z * cb - x * sb;
  }

  private Id4Model bodyFor(World.Obj o) {
    return o.kind == 4 || o.kind == 5 ? riderBody : shapeBody(shapeOf(o));
  }

  /** 영상으로 안 모양. 레이더에만 잡힌 차는 종류 안에서 무작위로 고른 것. */
  private static String shapeOf(World.Obj o) { return o.shape != null ? o.shape : Surround.anyShape(o.kind == 2, o.look); }

  private Id4Model shapeBody(String shape) {
    switch (shape) {
      case "mini": return mini;
      case "sedan": return sedan;
      case "suv": return suv;
      case "van": return van;
      case "pickup": return pickup;
      case "bus": return bus;
      case "truck": return truckBody;
      case "rider": return riderBody;
      default: return body;
    }
  }

  private float lengthOf(World.Obj o) {
    return o.kind == 4 || o.kind == 5 ? meshFor(o).length : Surround.length(shapeOf(o));
  }

  // ---- 영상에서 알아낸 주변(Surround) ----
  private static final float[] SIDE_NIGHT = {0.20f, 0.20f, 0.21f}, POLE_C = {0.24f, 0.245f, 0.25f}, HOUSING = {0.03f, 0.03f, 0.032f};
  private static final float[] SIGNAL_R = {1f, 0.07f, 0.04f}, SIGNAL_Y = {1f, 0.62f, 0.06f}, SIGNAL_G = {0.10f, 1f, 0.55f};
  private static final float SIGNAL_Z = 5.4f;
  private final float[] sa = new float[2], sb = new float[2];

  private float seenYaw(Surround.Seen o) { return around.th - o.wh + (o.oncoming ? (float) Math.PI : 0f); }

  private Id4Model seenBody(Surround.Seen o) {
    return "person".equals(o.kind) ? person : shapeBody(o.shape);
  }

  /** 그릴 자리(자차 기준)를 sa 에. 모형 길이만큼 길 방향으로 맞춘다. */
  private void seenAt(Surround.Seen o) {
    around.toCar(o.wx, o.wy, sa);
    if (!Surround.vehicle(o)) return;
    float d = Surround.shift(o), h = around.th - o.wh;
    sa[0] += d * (float) Math.cos(h);
    sa[1] += d * (float) Math.sin(h);
  }

  private void seenShadows() {
    for (Surround.Seen o : around.objs) {
      if (o.shown * o.clear < 0.3f || "light".equals(o.kind)) continue;
      seenAt(o);
      scene.caster(seenBody(o), sa[0], sa[1], seenYaw(o));
    }
    for (Surround.Cell c : around.cells()) {
      if (c.kind != Surround.GREEN || !c.plant) continue;
      around.toCar(c.x, c.y, sa);
      if (onRoad(sa[0], sa[1])) continue;
      float h = plantHeight(c), w = plantWidth(h);
      scene.caster(h > 2.2f ? tree : bush, sa[0], sa[1], plantTurn(c), w, w, h);
    }
  }

  private void seenPools(float night) {
    for (Surround.Seen o : around.objs) {
      float a = o.shown * o.clear;
      if (a < 0.02f || "light".equals(o.kind)) continue;
      seenAt(o);
      boolean car = Surround.vehicle(o);
      float len = car ? Surround.length(o.shape) : ("rider".equals(o.kind) ? 2.0f : 0.8f), yaw = seenYaw(o);
      scene.pool(sa[0], sa[1], yaw, len * 0.60f, car ? 1.45f : 0.5f, 0.02f, BLACK, (car ? 0.72f : 0.5f) * a, false);
      if (car && !o.oncoming) scene.pool(sa[0] - len / 2 - 1.1f, sa[1], yaw, 2.0f, 1.5f, 0.025f, GLOW_RED, 0.16f * night * a, true);
    }
  }

  private void drawSeen(float night) {
    for (Surround.Cell c : around.cells()) {
      if (c.kind != Surround.GREEN || !c.plant || c.alpha < 0.02f) continue;
      around.toCar(c.x, c.y, sa);
      if (onRoad(sa[0], sa[1])) continue;
      float h = plantHeight(c), w = plantWidth(h);
      scene.car(h > 2.2f ? tree : bush, sa[0], sa[1], plantTurn(c), w, w, h, CAR_SILVER, 0f, 1f, 0f, false, false, 0f);
    }
    for (Surround.Seen o : around.objs) {
      float a = o.shown * o.clear;
      if (a < 0.02f) continue;
      seenAt(o);
      if ("light".equals(o.kind)) {
        float[] c = "r".equals(o.signal) ? SIGNAL_R : ("y".equals(o.signal) ? SIGNAL_Y : ("g".equals(o.signal) ? SIGNAL_G : null));
        float off = "r".equals(o.signal) ? 0.42f : ("y".equals(o.signal) ? 0.14f : -0.42f);
        if (c != null) { lampGlow(sa[0] - 0.2f, sa[1] + off, SIGNAL_Z, 0.20f, GLOW_WHITE, 0.5f * a, -1); lampGlow(sa[0] - 0.2f, sa[1] + off, SIGNAL_Z, 0.75f, c, a, -1); }
        continue;
      }
      float yaw = seenYaw(o);
      if ("person".equals(o.kind)) {
        float k = Math.max(0.65f, Math.min(1.12f, o.height / 1.72f));
        scene.car(person, sa[0], sa[1], yaw, k, k, k, CAR_SILVER, 0f, a, 0f, false, false, 0f);
        continue;
      }
      if (!Surround.vehicle(o)) continue;
      int fwd = o.oncoming ? -1 : 1;
      float half = Surround.length(o.shape) / 2, side = half > 3f ? 0.95f : 0.72f;
      for (int s = -1; s <= 1; s += 2) {
        lampGlow(sa[0] - fwd * half, sa[1] + s * side, half > 3f ? 0.85f : 0.95f, 0.50f, GLOW_RED, 0.28f * night * a, -fwd);
        lampGlow(sa[0] + fwd * half, sa[1] + s * side, 0.72f, 0.95f, GLOW_WHITE, 0.75f * night * a, fwd);
      }
    }
  }

  /** 연석이 보이는 쪽에서 노면 안쪽인가(경계를 조금 잘못 잰 나무·덤불이 차로에 서지 않게). */
  private boolean onRoad(float x, float y) {
    if (world.edgeX[0] == null || world.edgeX[1] == null || x < -20f || x > 80f) return false;
    float l = -roadEdge(-1, x), r = -roadEdge(1, x);
    return y > (l + r) / 2 ? curbOn[0] && y < l + 0.3f : curbOn[1] && y > r - 0.3f;
  }

  private static float plantHeight(Surround.Cell c) { return (c.top > 2.4f ? Math.min(13f, c.top) : Math.max(0.5f, 0.7f * c.top)) * grow(Math.min(c.alpha, 1f - c.low)); }

  private static float plantWidth(float h) { return h > 2.2f ? Math.min(h, 3.2f + 0.25f * h) * 1.15f : Math.max(0.8f, h); }

  /** 나무마다 다르게 돌려 세운다(자리로 정해 흔들리지 않는다). */
  private float plantTurn(Surround.Cell c) { return around.th + (float) (Math.floor(c.x / 3f) * 1.7 + Math.floor(c.y / 3f) * 2.9); }

  /** 손으로 돌려 볼 때 시점과 내 차 사이에 드는 나무·건물을 낮춘다. */
  private void openView(float dt) {
    float dx = EGO_CX - eye[0], dy = -eye[1], l2 = dx * dx + dy * dy + 0.01f;
    for (Surround.Cell c : around.cells()) {
      boolean green = c.kind == Surround.GREEN;
      around.toCar(c.sx, c.sy, sa);
      float far = (float) Math.hypot(sa[0] - EGO_CX, sa[1]) + 0.01f;
      boolean hide = false;
      for (int i = 0; i < (Surround.group(c.kind) == Surround.BUILDING ? 2 : 1) && !hide; i++) {   // 건물은 안쪽(길 바깥)까지 본다
        float k = 1f + i * 4.5f / far, x = EGO_CX + (sa[0] - EGO_CX) * k, y = sa[1] * k, r = green ? plantWidth(c.top) * 0.6f + 0.8f : 4f + i * 1.5f;
        float t = Math.max(0f, Math.min(1f, ((x - eye[0]) * dx + (y - eye[1]) * dy) / l2));
        float px = eye[0] + dx * t - x, py = eye[1] + dy * t - y;
        hide = px * px + py * py < r * r && eye[2] + (1f - eye[2]) * t < c.top + 0.6f && t < 0.97f;
      }
      c.low = Math.max(0f, Math.min(1f, c.low + (hide ? dt : -dt) / 0.25f));
    }
  }

  private static float grow(float a) { return Math.max(0.02f, a * a * (3f - 2f * a)); }

  /** 길가에 서 있는 것: 이웃 칸을 이어 건물·담을 세우고 기둥과 신호등 틀을 더한다. */
  private void buildSides(float night) {
    float[] col = new float[3];
    for (Surround.Cell c : around.cells()) {
      int kind = Surround.group(c.kind);
      if (kind == Surround.GREEN) continue;
      around.toCar(c.sx, c.sy, sa);
      if (onRoad(sa[0], sa[1])) continue;
      float lum = c.r + c.g + c.b;
      if (kind == Surround.POLE) { box(sa[0], sa[1], 0.11f, 0.11f, 0f, Math.max(1f, Math.min(9f, c.h)) * grow(c.alpha), POLE_C); continue; }
      col[0] = lum < 0.02f ? SIDE_NIGHT[0] : c.r; col[1] = lum < 0.02f ? SIDE_NIGHT[1] : c.g; col[2] = lum < 0.02f ? SIDE_NIGHT[2] : c.b;
      boolean building = kind == Surround.BUILDING && c.top > 4.5f;
      float ax = sa[0], ay = sa[1];
      for (Surround.Cell d : c.next) {
        around.toCar(d.sx, d.sy, sb);
        if (onRoad(sb[0], sb[1]) || onRoad((ax + sb[0]) / 2, (ay + sb[1]) / 2)) continue;
        float h = Math.max(c.top, d.top), k = grow(Math.min(Math.min(c.alpha, d.alpha), 1f - Math.max(c.low, d.low)));
        side(ax, ay, sb[0], sb[1], c, d, (building ? h : (c.top + d.top) / 2) * k, building ? 9f : 0.25f, col, building ? Scene3D.FACADE : Scene3D.WALL);
      }
    }
    for (Surround.Seen o : around.objs) {
      if (!"light".equals(o.kind) || o.shown < 0.3f || o.signal.isEmpty()) continue;
      around.toCar(o.wx, o.wy, sa);
      box(sa[0], sa[1], 0.14f, 0.66f, SIGNAL_Z - 0.2f, SIGNAL_Z + 0.2f, HOUSING);
    }
  }

  /** 두 점을 잇는 벽 한 칸: 길 쪽 앞면, 지붕, 양옆. 두께는 길 바깥쪽으로. */
  private void side(float ax, float ay, float bx, float by, Surround.Cell a, Surround.Cell b, float h, float deep, float[] c, float mat) {
    float dx = bx - ax, dy = by - ay, l = (float) Math.hypot(dx, dy);
    if (l < 0.3f) return;
    dx /= l; dy /= l;
    float nx = dy, ny = -dx, mx = (ax + bx) / 2, my = (ay + by) / 2;
    if (nx * (mx - EGO_CX) + ny * my < 0) { nx = -nx; ny = -ny; }   // 내 차 반대쪽
    // 창문 무늬는 땅에 고정한다: 벽을 따라 잰 거리
    float wx = b.sx - a.sx, wy = b.sy - a.sy, wl = (float) Math.hypot(wx, wy), s0 = (a.sx * wx + a.sy * wy) / Math.max(0.1f, wl), s1 = s0 + wl;
    float ox = nx * deep, oy = ny * deep;
    wall(ax, ay, bx, by, h, -nx, -ny, c, s0, s1, mat);
    wall(ax, ay, ax + ox, ay + oy, h, -dx, -dy, c, 0f, deep, mat);
    wall(bx, by, bx + ox, by + oy, h, dx, dy, c, 0f, deep, mat);
    wall(ax + ox, ay + oy, bx + ox, by + oy, h, nx, ny, c, s0, s1, mat);
    scene.quad(ax, ay, h, bx, by, h, bx + ox, by + oy, h, ax + ox, ay + oy, h, 0f, 0f, 1f, c, 1f, Scene3D.WALL);
  }

  private void wall(float ax, float ay, float bx, float by, float h, float nx, float ny, float[] c, float s0, float s1, float mat) {
    scene.wall(ax, ay, bx, by, 0f, h, nx, ny, c, s0, s1, mat);
  }

  private void box(float x, float y, float hx, float hy, float z0, float z1, float[] c) {
    scene.wall(x - hx, y - hy, x - hx, y + hy, z0, z1, -1f, 0f, c, 0f, 1f, Scene3D.WALL);
    scene.wall(x + hx, y - hy, x + hx, y + hy, z0, z1, 1f, 0f, c, 0f, 1f, Scene3D.WALL);
    scene.wall(x - hx, y - hy, x + hx, y - hy, z0, z1, 0f, -1f, c, 0f, 1f, Scene3D.WALL);
    scene.wall(x - hx, y + hy, x + hx, y + hy, z0, z1, 0f, 1f, c, 0f, 1f, Scene3D.WALL);
    scene.quad(x - hx, y - hy, z1, x + hx, y - hy, z1, x + hx, y + hy, z1, x - hx, y + hy, z1, 0f, 0f, 1f, c, 1f, Scene3D.WALL);
  }

  /** FAR 너머까지 잇는다: 모델 값이 흔들리는 먼 곳은 그 앞 기울기로 곧게 편다. */
  private float roadEdge(int side, float x) {
    final float cut = 95f;
    if (x <= cut) return side < 0 ? leftBound(x) : rightBound(x);
    float a = side < 0 ? leftBound(cut - 25f) : rightBound(cut - 25f), b = side < 0 ? leftBound(cut) : rightBound(cut);
    return b + Math.max(-0.35f, Math.min(0.35f, (b - a) / 25f)) * (x - cut);
  }

  /** 노면, 연석, 보도, 노면 표시를 만든다. 도로 경계를 못 믿는 쪽은 연석 없이 노면만 넓게 둔다. */
  private void buildRoad() {
    final float back = -220f;   // 앞에서 뒤를 돌아볼 때도 길이 이어지게. 자차 뒤는 모델이 모르므로 곧게 편다
    scene.patch(-1400f, 900f, -900f, back, 120f, -120f, -0.02f, M_GROUND, 1f, Scene3D.PLAIN);
    scene.patch(back, 120f, -120f, 1400f, 900f, -900f, -0.02f, M_GROUND, 1f, Scene3D.PLAIN);
    boolean known = world.edgeX[0] != null && world.edgeX[1] != null;
    roadN = 0;
    for (float x = back; x <= Scene3D.FAR + 0.1f && roadN < roadX.length; x += x < -40f ? 20f : (x < 40f ? 3f : (x < 100f ? 5f : 20f))) {
      roadX[roadN] = x;
      roadL[roadN] = (known ? -roadEdge(-1, x) : 8f) + around.widen[0];
      roadR[roadN++] = (known ? -roadEdge(1, x) : -8f) - around.widen[1];
    }
    float kl = known ? curbShown[0] : 0f, kr = known ? curbShown[1] : 0f;
    for (int i = 0; i + 1 < roadN; i++) {
      float x0 = roadX[i], x1 = roadX[i + 1], l0 = roadL[i], l1 = roadL[i + 1], r0 = roadR[i], r1 = roadR[i + 1];
      scene.patch(x0, l0 + 4f * (1f - kl), r0 - 4f * (1f - kr), x1, l1 + 4f * (1f - kl), r1 - 4f * (1f - kr), 0f, M_ASPHALT, 1f, Scene3D.ASPHALT);
    }
    for (int i = roadN - 2; i >= 0; i--) {   // 먼 곳부터(깊이를 보지 않고 겹친다)
      curb(roadX[i], roadL[i], roadX[i + 1], roadL[i + 1], 1f, kl);
      curb(roadX[i], roadR[i], roadX[i + 1], roadR[i + 1], -1f, kr);
    }
    Frame f = world.last;
    for (int i = 0; i < 4; i++) {
      if (world.laneX[i] == null) continue;
      float a = Math.min(1f, world.laneConf[i] * 1.3f);
      if (a < 0.05f) continue;
      int type = f == null ? 0 : (i == 1 ? f.laneTypeL : (i == 2 ? f.laneTypeR : 0));   // 1 실선, 8 중앙선(황색 복선), 나머지 점선
      if (i < 2 && around.yellowAt(i) > 0f) type = 8;   // 영상에서 본 노란 중앙선(내장·비동기 합성)
      stripe(i, type == 8 ? M_YELLOW : M_WHITE, a, type == 8 ? Scene3D.DOUBLE : (type == 1 ? Scene3D.LINE : Scene3D.DASH));
    }
  }

  /** 연석을 보일까(0~1). 모델의 경계 오차가 1.3 m 아래면 보이고 1.6 m 위면 감추며, 그 사이에서는 그대로 둬 깜빡이지 않게 한다. */
  private final float[] curbShown = new float[2];
  private final boolean[] curbOn = new boolean[2];

  private void stepCurbs(float dt) {
    for (int i = 0; i < 2; i++) {
      if (world.edgeX[i] == null || world.edgeStd[i] > 1.6f) curbOn[i] = false;
      else if (world.edgeStd[i] < 1.3f) curbOn[i] = true;
      curbShown[i] += ((curbOn[i] ? 1f : 0f) - curbShown[i]) * (1f - (float) Math.exp(-dt / 0.6f));
    }
  }

  /** 연석(높이 15 cm)과 그 바깥 보도·풀. side 는 바깥쪽 방향(GL Y, 왼쪽 +). */
  private void curb(float x0, float y0, float x1, float y1, float side, float k) {
    if (k < 0.02f) return;
    float h = 0.15f * k, w = side * 0.20f, p = side * 2.6f, g = side * 9f;
    scene.quad(x0, y0, 0f, x0, y0, h, x1, y1, h, x1, y1, 0f, 0f, -side, 0f, M_CURB, 1f, Scene3D.PLAIN);
    scene.patch(x0, y0, y0 + w, x1, y1, y1 + w, h, M_CURB, 1f, Scene3D.PLAIN);
    scene.patch(x0, y0 + w, y0 + p, x1, y1 + w, y1 + p, h - 0.01f, M_WALK, k, Scene3D.PLAIN);
    scene.patch(x0, y0 + p, y0 + g, x1, y1 + p, y1 + g, h - 0.015f, M_GRASS, k, Scene3D.GRASS);
  }

  /** 차선 하나. 이어진 띠만 만들고 굵기·점선·복선은 셰이더가 만든다({@link Scene3D#line}). 점선은 땅에 고정된 위상으로 흘러간다. */
  private void stripe(int lane, float[] c, float a, float kind) {
    float[] xs = world.laneX[lane], ys = world.laneY[lane];
    final float back = -110f, end = 110f, hw = kind == Scene3D.DOUBLE ? 0.24f : 0.12f, ph = mod(odo, 10f);
    for (float x = back; x < end - 0.01f; ) {
      float x1 = Math.min(end, x + (x < -10f ? 5f : 2f));
      offsetPoint(xs, ys, x, -hw, pa);
      offsetPoint(xs, ys, x, hw, pb);
      offsetPoint(xs, ys, x1, hw, pc);
      offsetPoint(xs, ys, x1, -hw, pd);
      scene.line(pa[0], -pa[1], pb[0], -pb[1], pc[0], -pc[1], pd[0], -pd[1], 0.012f, hw, x + ph, x1 + ph, c, a, kind);
      x = x1;
    }
  }

  /** 경로 띠: 가장자리가 녹고 가운데 은은한 광택과 앞으로 흐르는 물결(ST_PATH), 양옆 가는 선. 롱컨까지 작동 파랑, 조향만 초록, 꺼짐은 옅은 회색. */
  private void realityPath(float night) {
    if (world.pathX == null) return;
    float on = world.pathAlpha, gr = Math.min(1f, world.green), lit = Math.min(1f, on * 1.5f);
    float[] c = mix(PATH_OFF, mix(V15_BLUE, PATH_GREEN, gr), lit), edge = mix(PATH_EDGE, PATH_GREEN_EDGE, gr);
    float end = Math.min(world.pathEnd, MARKS), a = 0.16f + 0.70f * on;
    for (float x = Frame.RADAR_TO_CAMERA; x < end; x += 1.5f) {
      float x1 = Math.min(end, x + 1.5f), f0 = pathFade(x, end), f1 = pathFade(x1, end);
      if (night * on > 0.02f) bandS(world.pathX, world.pathY, x, x1, -2.2f, 2.2f, 0.018f, c, 0.22f * night * on * f0 * glowIn(x), 0.22f * night * on * f1 * glowIn(x1), ST_GLOW);   // 밤엔 노면에 번진다
      bandS(world.pathX, world.pathY, x, x1, -1.10f, 1.10f, 0.02f, c, a * f0, a * f1, ST_PATH);
      if (on > 0.02f) for (int s = -1; s <= 1; s += 2)
        bandS(world.pathX, world.pathY, x, x1, s * 0.88f - 0.06f, s * 0.88f + 0.06f, 0.022f, edge, 0.75f * on * f0, 0.75f * on * f1, ST_LINE);
    }
  }

  /** 경로 번짐은 앞 범퍼에서 6 m 에 걸쳐 켜진다(차 옆에서 뚝 끊긴 자국이 남지 않게). */
  private static float glowIn(float x) { return Math.min(1f, (x - Frame.RADAR_TO_CAMERA) / 6f); }

  private static float pathFade(float x, float end) { return Math.max(0f, Math.min(1f, (end - x) / 12f)); }

  /** 모델 정지 지점(앞차 뒤가 아닐 때): 흰 정지선과 그 위에 세운 붉은 장막. */
  private void stopCurtain() {
    float a = world.stopAlpha, x = world.stopX;
    if (a < 0.02f || world.stopWhy == World.STOP_LEAD || x <= 2f || x > MARKS || world.pathX == null) return;
    float c = pathY(x), yl = -laneAt(1, x, c - 1.75f), yr = -laneAt(2, x, c + 1.75f), top = 1.3f;
    tri4(x, yl, x + 0.5f, yl, x + 0.5f, yr, x, yr, 0.025f, NAV_WHITE, 0.95f * a, 0.95f * a);
    vert(x, yl, 0.02f, CAM_RED, 0.6f * a); vert(x, yr, 0.02f, CAM_RED, 0.6f * a); vert(x, yr, top, CAM_RED, 0f);
    vert(x, yl, 0.02f, CAM_RED, 0.6f * a); vert(x, yr, top, CAM_RED, 0f); vert(x, yl, top, CAM_RED, 0f);
  }

  /**
   * V15 처럼 세워진 하늘색 갈매기 화살표. 깜빡이 뜻이 회전이면(또는 내비 회전이 250 m 안이면) 꺾이는 곳에서
   * 도는 쪽으로 늘어서고, 차선 변경이면 앞 22 m 에서 옆 차로 쪽으로 세 개가 늘어선다.
   */
  private void chevrons() {
    Guide.Tbt t = world.last == null ? null : world.last.tbt;
    for (int s = 0; s < 2; s++) {
      int side = s == 0 ? -1 : 1;
      float[] shape = world.blinkShape[s];
      float lane = shape[World.LANE], turn = Math.max(shape[World.TURN], shape[World.UTURN]), at = world.turnAt[s];
      if (t != null && t.dist > 0 && t.dist < 250 && turnSide(t.type) == side) {
        float near = Math.min(1f, (250f - t.dist) / 40f);
        if (near > turn) { turn = near; at = t.dist + Frame.RADAR_TO_CAMERA; }
        lane *= 1f - near;
      }
      if (turn > 0.02f) {
        float x = Math.max(16f, Math.min(46f, at)), y = pathY(x);
        for (int i = 0; i < 5; i++) chevron(x, -(y + side * (1.2f + i * 2.6f)), side, 2.6f, turn * chevronPulse(i), CHEVRON, CHEVRON_CORE);
      }
      if (lane > 0.02f) {
        // 차선변경 상태(버드아이뷰와 같다): 준비(운전자 확인·사각지대 대기)면 천천히 숨쉬는 호박색, 핸들을 돌리는 중이면 경로색
        final float x = 22f;
        float run = world.lcRun[s], wait = world.lcWait[s] * (1f - run), breathe = 1f - wait * 0.45f * (0.5f + 0.5f * (float) Math.cos(lcClock * 2.0 * Math.PI / 1.6));
        float[] c = mix(mix(CHEVRON, BLINK_AMBER, wait), mix(V15_BLUE, PATH_GREEN, Math.min(1f, world.green)), run), core = mix(CHEVRON_CORE, CHEVRON_WAIT, wait);
        for (int i = 0; i < 3; i++) chevron(x, -(pathY(x) + side * (0.9f + i * 1.7f)), side, 1.7f, lane * breathe * chevronPulse(i), c, core);
      }
    }
  }

  private static int turnSide(int type) {
    switch (Guide.kind(type)) {
      case LEFT: case SHARP_LEFT: case SLIGHT_LEFT: case UTURN: return -1;
      case RIGHT: case SHARP_RIGHT: case SLIGHT_RIGHT: return 1;
      default: return 0;
    }
  }

  /** 안쪽부터 바깥으로 차례로 밝아진다. */
  private float chevronPulse(int i) { return 0.55f + 0.45f * (float) Math.max(0.0, Math.cos((clock * 1.1f - i * 0.16f) * 2 * Math.PI)); }

  /** x 에 세운 갈매기(side 쪽을 가리킨다). 번짐, 색, 밝은 심 순서로 겹친다. */
  private void chevron(float x, float y, int side, float h, float a, float[] c, float[] core) {
    float z = 0.5f + h / 2;
    chevronLayer(x, y, z, side, h * 1.25f, h * 0.48f, c, 0.18f * a);
    chevronLayer(x, y, z, side, h, h * 0.30f, c, 0.80f * a);
    chevronLayer(x, y, z, side, h * 0.86f, h * 0.10f, core, 0.95f * a);
  }

  private void chevronLayer(float x, float y, float z, int side, float h, float w, float[] c, float a) {
    float d = -side * h * 0.36f, t = w / 2;   // GL Y 는 왼쪽 + 라 오른쪽(side 1)은 -
    for (int k = -1; k <= 1; k += 2) {
      float ze = z + k * h / 2, e = y - d / 2, m = y + d / 2;
      vert(x, e - t, ze, c, a); vert(x, e + t, ze, c, a); vert(x, m + t, z, c, a);
      vert(x, e - t, ze, c, a); vert(x, m + t, z, c, a); vert(x, m - t, z, c, a);
    }
  }

  // ------------------------------------------------------------------ 바닥 레이어

  private final float[] identity = new float[16];

  /** 화면 전체 하늘 그라데이션(클립 좌표). 위는 거의 검정, 아래는 지평선 색. */
  private void sky() {
    Matrix.setIdentityM(identity, 0);
    beginFlat();
    float far = 0.999f;
    vert(-1, -1, far, HORIZON, 1f); vert(1, -1, far, HORIZON, 1f); vert(1, 1, far, SKY_TOP, 1f);
    vert(-1, -1, far, HORIZON, 1f); vert(1, 1, far, SKY_TOP, 1f); vert(-1, 1, far, SKY_TOP, 1f);
    skyExtras(far);
    flushFlat(identity, false);
  }

  // ------------------------------------------------------------------ 시간대·날씨

  /** 구름 덩어리는 하늘 띠가 좁아 얼룩처럼 보여서 끈다(흐림은 하늘색만 회색으로). */
  private static final boolean DRAW_CLOUDS = false;
  private float shownDay = -1f, shownCloud, shownRain, shownSnow, shownFog, cloudDrift;
  private static final int RAIN_N = 280, SNOW_N = 200;
  private final float[] rainX = new float[RAIN_N], rainY = new float[RAIN_N], snowX = new float[SNOW_N], snowY = new float[SNOW_N];
  private final java.util.Random rnd = new java.util.Random(7);
  private boolean particlesInit;

  /** Ambience 의 밝기·날씨를 몇 초에 걸쳐 따라가고, 색과 안개 거리를 정한다. */
  private void updateAmbience(float dt) {
    float k = 1f - (float) Math.exp(-dt / 3f);
    Ambience.Weather w = amb == null ? Ambience.Weather.CLEAR : amb.weather();
    float day = amb == null ? 0f : amb.daylight();
    if (shownDay < 0) shownDay = day;
    shownDay += (day - shownDay) * k;
    float cloud = amb == null ? 0f : Math.max(amb.cloudCover(), w == Ambience.Weather.CLEAR ? 0f : 0.75f);
    shownCloud += (cloud - shownCloud) * k;
    shownRain += ((w == Ambience.Weather.RAIN ? 1f : 0f) - shownRain) * k;
    shownSnow += ((w == Ambience.Weather.SNOW ? 1f : 0f) - shownSnow) * k;
    shownFog += ((w == Ambience.Weather.FOG ? 1f : (w == Ambience.Weather.RAIN || w == Ambience.Weather.SNOW ? 0.45f : 0f)) - shownFog) * k;
    // 흐리거나 비·눈이면 낮도 조금 어둡고 회색빛
    float d = shownDay * (1f - 0.25f * shownCloud);
    float[] skyDay = mix(SKY_TOP_D, SKY_TOP_GREY, Math.min(1f, shownCloud));
    world.daylight = d;
    mixInto(BG, BG_N, BG_D, d);
    mixInto(HORIZON, HORIZON_N, HORIZON_D, d);
    mixInto(SKY_TOP, SKY_TOP_N, skyDay, d);
    mixInto(GROUND, GROUND_N, GROUND_D, d);
    mixInto(ROAD, ROAD_N, ROAD_D, d);
    fogNear = FAR * (0.45f - 0.33f * shownFog);
    fogFar = FAR * (1f - 0.45f * shownFog);
    cloudDrift = (cloudDrift + dt * 0.012f) % 2f;
  }

  private static void mixInto(float[] out, float[] a, float[] b, float t) {
    for (int i = 0; i < 3; i++) out[i] = a[i] + (b[i] - a[i]) * t;
  }

  /** 지평선의 화면 y(-1~1). 아주 먼 앞 지점을 투영. */
  private float horizonNdc() {
    float[] p = {FAR * 3f, 0f, 0f, 1f}, o = new float[4];
    Matrix.multiplyMV(o, 0, vp, 0, p, 0);
    return o[3] > 0 ? Math.max(-1f, Math.min(1f, o[1] / o[3])) : 0f;
  }

  /** 하늘의 해(낮·맑음), 구름(흐림·비·눈). 화면(클립) 좌표로 하늘 띠 위에 그린다. */
  private void skyExtras(float z) {
    float hy = horizonNdc(), aspect = (float) width / Math.max(1, height);
    float sunA = shownDay * (1f - Math.min(1f, shownCloud * 1.1f));
    if (sunA > 0.02f) {
      float cx = 0.62f, cy = Math.min(0.92f, hy + 0.38f);
      float[] glow = {1.00f, 0.95f, 0.78f};
      softDisc(cx, cy, 0.30f, aspect, z, glow, 0.35f * sunA);
      softDisc(cx, cy, 0.08f, aspect, z, new float[]{1f, 1f, 0.94f}, 0.95f * sunA);
    }
    if (DRAW_CLOUDS && shownCloud > 0.05f) {
      float[] cc = mix(new float[]{0.20f, 0.21f, 0.24f}, new float[]{0.95f, 0.96f, 0.98f}, shownDay);
      for (int i = 0; i < 7; i++) {
        float bx = -1.3f + mod(i * 0.41f + cloudDrift * (0.6f + 0.1f * (i % 3)), 2.6f);
        float by = hy + 0.08f + 0.06f * (i % 4) + 0.03f * (float) Math.sin(i * 1.7f);
        float a = 0.55f * shownCloud;
        softDisc(bx, by, 0.16f, aspect, z, cc, a, 0.55f);
        softDisc(bx + 0.11f, by + 0.03f, 0.12f, aspect, z, cc, a, 0.55f);
        softDisc(bx - 0.12f, by + 0.015f, 0.10f, aspect, z, cc, a * 0.9f, 0.55f);
      }
    }
  }

  /** 화면 좌표의 가운데 진한 원(가장자리 투명). r 은 세로 기준 반지름. */
  private void softDisc(float cx, float cy, float r, float aspect, float z, float[] c, float a) {
    softDisc(cx, cy, r, aspect, z, c, a, 1f);
  }

  /** squash 1 이면 화면에서 둥근 원, 1 보다 작으면 위아래로 납작(구름). */
  private void softDisc(float cx, float cy, float r, float aspect, float z, float[] c, float a, float squash) {
    final int SEG = 24;
    float px = 0, py = 0;
    for (int k = 0; k <= SEG; k++) {
      double th = 2 * Math.PI * k / SEG;
      float x = cx + r / aspect * (float) Math.cos(th), y = cy + r * squash * (float) Math.sin(th);
      if (k > 0) { vert(cx, cy, z, c, a); vert(px, py, z, c, 0f); vert(x, y, z, c, 0f); }
      px = x; py = y;
    }
  }

  /** 화면 앞쪽 빗줄기·눈송이(클립 좌표, 깊이 무시). */
  private void weatherOverlay(float dt) {
    if (shownRain < 0.02f && shownSnow < 0.02f) return;
    if (!particlesInit) {
      for (int i = 0; i < RAIN_N; i++) { rainX[i] = rnd.nextFloat() * 2.4f - 1.2f; rainY[i] = rnd.nextFloat() * 2f - 1f; }
      for (int i = 0; i < SNOW_N; i++) { snowX[i] = rnd.nextFloat() * 2.4f - 1.2f; snowY[i] = rnd.nextFloat() * 2f - 1f; }
      particlesInit = true;
    }
    GLES20.glDisable(GLES20.GL_DEPTH_TEST);
    Matrix.setIdentityM(identity, 0);
    beginFlat();
    float aspect = (float) width / Math.max(1, height);
    if (shownRain > 0.02f) {
      float[] c = mix(new float[]{0.55f, 0.60f, 0.70f}, new float[]{0.85f, 0.88f, 0.95f}, shownDay);
      int n = (int) (RAIN_N * Math.min(1f, shownRain));
      for (int i = 0; i < n; i++) {
        rainY[i] -= dt * (2.4f + 0.6f * ((i * 37) % 10) / 10f);
        rainX[i] -= dt * 0.35f;
        if (rainY[i] < -1.1f) { rainY[i] = 1.1f; rainX[i] = rnd.nextFloat() * 2.4f - 1.0f; }
        float x0 = rainX[i], y0 = rainY[i], x1 = x0 + 0.012f, y1 = y0 + 0.085f, hw = 0.0018f;
        vert(x0 - hw, y0, 0f, c, 0f); vert(x0 + hw, y0, 0f, c, 0f); vert(x1 + hw, y1, 0f, c, 0.32f * shownRain);
        vert(x0 - hw, y0, 0f, c, 0f); vert(x1 + hw, y1, 0f, c, 0.32f * shownRain); vert(x1 - hw, y1, 0f, c, 0.32f * shownRain);
      }
    }
    if (shownSnow > 0.02f) {
      float[] c = {0.96f, 0.97f, 1.0f};
      int n = (int) (SNOW_N * Math.min(1f, shownSnow));
      for (int i = 0; i < n; i++) {
        snowY[i] -= dt * (0.18f + 0.12f * ((i * 53) % 10) / 10f);
        snowX[i] += dt * 0.05f * (float) Math.sin(snowY[i] * 6f + i);
        if (snowY[i] < -1.1f) { snowY[i] = 1.1f; snowX[i] = rnd.nextFloat() * 2.4f - 1.2f; }
        float r = 0.006f + 0.006f * ((i * 17) % 10) / 10f;
        softDisc(snowX[i], snowY[i], r * 1.6f, aspect, 0f, c, 0.85f * shownSnow);
      }
    }
    flushFlat(identity, false);
  }

  private static final float[] STALL = {0.86f, 0.88f, 0.92f};

  /**
   * 주차(P) 중 바닥의 주차 칸: 자차 칸(2.5 × 5.2 m)과 좌우 칸들, 앞쪽에 마주 보는 줄.
   * 자차가 칸 가운데에 서 있는 모습으로 그린다(실제 칸 위치를 아는 것은 아니다).
   */
  private void parkingStalls() {
    float a = world.park;
    if (a < 0.01f) return;
    float front = Frame.RADAR_TO_CAMERA + 0.25f, back = front - 5.2f, far = front + 5.2f, w = 0.14f;
    float lineA = 0.70f * a;
    for (int k = -4; k <= 3; k++) {
      float y = 1.25f + 2.5f * k;   // 칸 경계(GL Y, 왼쪽 +). 자차 칸은 -1.25 ~ +1.25
      float fade = 1f - Math.abs(y) / 12f;
      quad(back, y - w / 2, far, y + w / 2, 0.004f, STALL, lineA * fade, STALL, lineA * fade);
    }
    // 칸 끝선(자차 앞)과 마주 보는 줄의 끝선
    for (float x : new float[]{front, far}) {
      for (int k = -4; k < 3; k++) {
        float y0 = 1.25f + 2.5f * k, y1 = y0 + 2.5f;
        float fade = 1f - Math.abs((y0 + y1) / 2) / 12f;
        quad(x - w / 2, y0, x + w / 2, y1, 0.004f, STALL, lineA * fade, STALL, lineA * fade);
      }
    }
    // 자차 칸 바닥을 조금 밝게
    quad(back, -1.18f, front - 0.08f, 1.18f, 0.003f, STALL, 0.05f * a, STALL, 0.05f * a);
  }

  /** 자차 주변 노면을 살짝 밝힌다(차가 빛을 받는 느낌). */
  private void egoPool() {
    ellipse(EGO_CX + 4f, 0f, 0f, 16f, 7.5f, 0.001f, new float[]{0.30f, 0.33f, 0.40f}, 0.10f);
  }

  private void roadSurface() {
    if (world.edgeX[0] == null || world.edgeX[1] == null) return;
    // 도로 경계 두 줄 사이를 노면 색으로 채운다(경계를 못 믿으면 바깥 차선 기준).
    float step = 2f;
    for (float x = BEHIND; x < FAR; x += step) {
      float yl0 = leftBound(x), yr0 = rightBound(x), yl1 = leftBound(x + step), yr1 = rightBound(x + step);
      tri(x, -yl0, 0, x + step, -yl1, 0, x, -yr0, 0, ROAD, 1f);
      tri(x + step, -yl1, 0, x + step, -yr1, 0, x, -yr0, 0, ROAD, 1f);
    }
  }

  /**
   * 노면 왼쪽·오른쪽 끝(모델 y). 도로 경계가 불확실(std 큼)하면 가까운 곳의 도로 폭을 경로 모양을 따라 이어 쓰고,
   * 어느 쪽이든 경로 중심에서 ±12 m 를 넘지 않게 한다. 예전엔 y 를 ±12 m 로 잘라 급커브에서 노면이 부채꼴로 벌어졌다.
   */
  private float leftBound(float x) { return bound(0, 0, -1f, x); }

  private float rightBound(float x) { return bound(1, 3, 1f, x); }

  private float bound(int edge, int outerLane, float side, float x) {
    float xs = Math.max(0, x);
    float c = pathY(xs);
    float e = World.sample(world.edgeX[edge], world.edgeY[edge], xs);
    // 경계 신뢰도: std 1 이하면 그대로, 2.5 이상이면 가까운 폭을 경로 따라 이어 쓴다
    float wEdge = Math.max(0f, Math.min(1f, (2.5f - world.edgeStd[edge]) / 1.5f));
    float near = World.sample(world.edgeX[edge], world.edgeY[edge], 5f) - pathY(5f);
    near = side < 0 ? Math.max(-12f, Math.min(-1.8f, near)) : Math.min(12f, Math.max(1.8f, near));
    e = (c + near) + (e - (c + near)) * wEdge;
    if (world.laneX[outerLane] != null && world.laneConf[outerLane] > 0.3f) {
      float l = World.sample(world.laneX[outerLane], world.laneY[outerLane], xs) + side * 0.6f;
      e = side < 0 ? Math.min(e, l) : Math.max(e, l);
    }
    return side < 0 ? Math.max(e, c - 12f) : Math.min(e, c + 12f);
  }

  /** 경로 중심 y(경로가 없으면 0). */
  private float pathY(float x) {
    return world.pathX == null ? 0f : World.sample(world.pathX, world.pathY, Math.max(0, x));
  }

  /** 선 위 x 지점의 기울기 dy/dx. */
  private static float slopeAt(float[] xs, float[] ys, float x) {
    float a = World.sample(xs, ys, Math.max(0, x - 0.75f)), b = World.sample(xs, ys, Math.max(0, x + 0.75f));
    return x + 0.75f <= 0 ? 0f : (b - a) / (Math.max(0, x + 0.75f) - Math.max(0, x - 0.75f) + 1e-3f);
  }

  /** 선 (xs, ys) 의 x 지점에서 법선(오른쪽 +) 방향으로 d 만큼 민 점을 out 에 (x, y). */
  private static void offsetPoint(float[] xs, float[] ys, float x, float d, float[] out) {
    float y = World.sample(xs, ys, Math.max(0, x));
    float sl = slopeAt(xs, ys, x);
    float k = 1f / (float) Math.sqrt(1 + sl * sl);
    out[0] = x - sl * k * d;
    out[1] = y + k * d;
  }

  private final float[] pa = new float[2], pb = new float[2], pc = new float[2], pd = new float[2];

  /** 선을 따라 x0~x1 구간에 법선 방향 d0~d1 폭의 띠(앞뒤 투명도 따로). */
  private void band(float[] xs, float[] ys, float x0, float x1, float d0, float d1, float z, float[] c, float aBack, float aFront) {
    offsetPoint(xs, ys, x0, d0, pa);
    offsetPoint(xs, ys, x1, d0, pb);
    offsetPoint(xs, ys, x1, d1, pc);
    offsetPoint(xs, ys, x0, d1, pd);
    tri4(pa[0], -pa[1], pb[0], -pb[1], pc[0], -pc[1], pd[0], -pd[1], z, c, aBack, aFront);
  }

  private void edges() {
    for (int i = 0; i < 2; i++) {
      if (world.edgeX[i] == null) continue;
      float a = Math.max(0f, Math.min(0.6f, 0.9f - world.edgeStd[i]));
      // 연석: 넓고 옅은 번짐 + 가장자리가 부드러운 밝은 선
      ribbonS(world.edgeX[i], world.edgeY[i], 0f, 0.80f, 0.003f, CURB, a * 0.22f, ST_GLOW);
      ribbonS(world.edgeX[i], world.edgeY[i], 0f, 0.16f * AA_WIDEN, 0.004f, CURB, a * 0.80f, ST_LINE);
    }
  }

  private void lanes() {
    Frame f = world.last;
    for (int i = 0; i < 4; i++) {
      if (world.laneX[i] == null) continue;
      float a = Math.min(1f, world.laneConf[i] * 1.3f);
      if (a < 0.05f) continue;
      int type = f == null ? 0 : (i == 1 ? f.laneTypeL : (i == 2 ? f.laneTypeR : 0));
      if (i < 2 && around.yellowAt(i) > 0f) type = 8;   // 영상에서 본 노란 중앙선
      // MEB_Camera_01 종류: 1 실선, 2 점선, 8 복선(국내 중앙선 = 황색). 나머지는 점선으로 둔다.
      // 은은한 번짐(넓고 옅은 띠)을 먼저 깔고 선을 그린다
      float[] glowC = type == 8 ? LINE_Y : LINE_W;
      boolean solid = type == 1 || type == 8;
      // 번짐은 가운데가 진하고 바깥으로 녹는 가우스 띠(예전 평평한 옅은 띠 대신)
      ribbonS(world.laneX[i], world.laneY[i], 0f, type == 8 ? 1.10f : 0.85f, 0.006f, glowC, a * 0.16f, solid ? ST_GLOW : ST_GLOW_DASH);
      if (type == 8) {
        // 황색 복선: 띠 하나 안에 선 두 개(각 약 0.13 m, 사이 0.1 m)
        ribbonS(world.laneX[i], world.laneY[i], 0f, 0.40f, 0.008f, LINE_Y, a, ST_DOUBLE);
      } else if (type == 1) {
        ribbonS(world.laneX[i], world.laneY[i], 0f, 0.15f * AA_WIDEN, 0.008f, LINE_W, a, ST_LINE);
      } else {
        ribbonS(world.laneX[i], world.laneY[i], 0f, 0.15f * AA_WIDEN, 0.008f, LINE_W, a * 0.95f, ST_DASH);
      }
    }
  }

  private void bsdZones() {
    for (int side = 0; side < 2; side++) {
      float k = side == 0 ? world.bsdL() : world.bsdR();
      if (k < 0.02f) continue;
      int li = side == 0 ? 1 : 2;
      float sign = side == 0 ? -1f : 1f;
      // 테슬라처럼 차는 빨갛게 칠하고(World.Obj.danger), 바닥은 옆 차로에 옅은 붉은 기운만 깐다(x -11 ~ +2).
      float step = 1f;
      for (float x = -11f; x < 2f; x += step) {
        float y0 = laneAt(li, x, sign * 1.6f), y1 = laneAt(li, x + step, sign * 1.6f);
        float a0 = k * 0.18f * fadeEnds(x), a1 = k * 0.18f * fadeEnds(x + step);
        float o0 = y0 + sign * 3.3f, o1 = y1 + sign * 3.3f;
        tri4(x, -y0, x + step, -y1, x + step, -o1, x, -o0, 0.012f, BSD, a0, a1);
      }
      // 그쪽 차선을 빨간 선으로. 그쪽으로 깜빡이를 켜면(넘어가려 하면) 진하고 굵게, 뒤 -11 m ~ 앞 30 m.
      Frame f = world.last;
      boolean toward = f != null && (side == 0 ? f.blinkL : f.blinkR);
      float lk = k * (toward ? 1f : 0.55f), w = toward ? 0.30f : 0.20f;
      for (float x = -11f; x < 30f; x += step) {
        float x1 = x + step;
        float y0 = laneAt(li, x, sign * 1.75f), y1 = laneAt(li, x1, sign * 1.75f);
        float a0 = lk * lineFade(x), a1 = lk * lineFade(x1);
        // 번짐(넓고 옅게) + 선
        tri4(x, -(y0 - 0.45f), x1, -(y1 - 0.45f), x1, -(y1 + 0.45f), x, -(y0 + 0.45f), 0.013f, BSD, a0 * 0.25f, a1 * 0.25f);
        tri4(x, -(y0 - w / 2), x1, -(y1 - w / 2), x1, -(y1 + w / 2), x, -(y0 + w / 2), 0.014f, BSD, a0 * 0.95f, a1 * 0.95f);
      }
    }
  }

  /** 빨간 차선 투명도: 뒤 끝(-11 m)과 앞 끝(30 m)으로 갈수록 옅게. */
  private static float lineFade(float x) {
    if (x < -5f) return Math.max(0f, (x + 11f) / 6f);
    if (x > 12f) return Math.max(0f, (30f - x) / 18f);
    return 1f;
  }

  // ------------------------------------------------------------------ 내비(폰 내비 → naviData)

  /** 도로 폭 전체(경계 기준)를 가로지르는 바닥 띠. x0~x1 앞뒤 범위. */
  private void roadBand(float x0, float x1, float[] c, float a0, float a1, float z) {
    if (world.edgeX[0] == null || world.edgeX[1] == null) {
      tri4(x0, 7f, x1, 7f, x1, -7f, x0, -7f, z, c, a0, a1);
      return;
    }
    tri4(x0, -leftBound(x0), x1, -leftBound(x1), x1, -rightBound(x1), x0, -rightBound(x0), z, c, a0, a1);
  }

  /** 단속 카메라 지점의 빨간 띠, 신호 정지선. 내비 거리는 자차(카메라) 기준[m]. */
  private void navMarks() {
    Frame f = world.last;
    Frame.Nav n = f == null ? null : f.navShown();
    if (n == null) return;
    if (n.camDist > 0 && n.camDist < FAR) {
      float x = n.camDist;
      roadBand(x - 10f, x, CAM_RED, 0f, 0.35f, 0.010f);    // 다가가는 쪽으로 옅어지는 빨간 기운
      roadBand(x, x + 1.2f, CAM_RED, 0.85f, 0.85f, 0.011f); // 단속 지점 선
    }
    if (!n.light.isEmpty() && n.lightDist > 2 && n.lightDist < FAR) {
      float x = n.lightDist;
      float[] c = lightColor(n.light);
      // 자차로 폭의 굵은 흰 정지선 + 신호 색 기운
      float yl = laneAt(1, x, -1.75f), yr = laneAt(2, x, 1.75f);
      tri4(x, -yl, x + 0.5f, -yl, x + 0.5f, -yr, x, -yr, 0.012f, NAV_WHITE, 0.9f, 0.9f);
      roadBand(x - 5f, x, c, 0f, 0.30f, 0.010f);
    }
  }

  private static final float[] ROUTE_TEAL = {0.22f, 0.78f, 0.88f};
  private static final float[] PLAN_AMBER = {1.00f, 0.66f, 0.14f};

  /** 지금 속도 v0 보다 계획 속도 v 가 얼마나 낮은가(0~1). 3 m/s 또는 지금 속도의 60% 만큼 낮으면 1. */
  private static float slowdown(float v0, float v) {
    return Math.max(0f, Math.min(1f, (v0 - v) / Math.max(3f, 0.6f * v0)));
  }

  /**
   * 주행 모델 계획(Frame.Model). 모델에는 신호등 종류가 없고, 서야 할 곳 앞에서 계획 속도를 0 까지 낮춘다.
   * - 감속 구간: 경로 양옆 줄. 지금보다 느리게 계획한 만큼 주황 → 빨강.
   * - 정지 지점: 앞차 뒤가 아니면 자차로 폭의 흰 정지선 + 앞쪽 빨간 기운(바닥 글씨는 modelTexts).
   *   앞차 뒤에 서는 것은 경로가 그 차 뒤에서 끝나는 것으로 이미 보인다.
   * - 앞차 예측: 모델이 본 앞차가 2·4·6 초 뒤 있을 곳에 옅은 파란 가로 막대.
   */
  private void modelMarks() {
    if (world.pathX == null) return;
    slowMarks(0.97f, 1.15f);
    float[] xs = world.pathX, ys = world.pathY;
    float sa = world.stopAlpha;
    if (sa > 0.02f && world.stopWhy != World.STOP_LEAD && world.stopX > 2f && world.stopX < FAR) {
      float x = world.stopX, xb = Math.max(Frame.RADAR_TO_CAMERA, x - 7f);
      float c0 = World.sample(xs, ys, x), cb = World.sample(xs, ys, xb);
      float yl = laneAt(1, x, c0 - 1.75f), yr = laneAt(2, x, c0 + 1.75f);
      float ylb = laneAt(1, xb, cb - 1.75f), yrb = laneAt(2, xb, cb + 1.75f);
      tri4(xb, -ylb, x, -yl, x, -yr, xb, -yrb, 0.024f, CAM_RED, 0f, 0.38f * sa);
      tri4(x, -yl, x + 0.6f, -yl, x + 0.6f, -yr, x, -yr, 0.025f, NAV_WHITE, 0.95f * sa, 0.95f * sa);
    }
    leadMarks(PATH_EDGE, 0.35f, 1f);
  }

  /** 모델의 감속 구간: 경로 양옆(가운데에서 in~out[m]) 줄. */
  private void slowMarks(float in, float out) {
    float[] xs = world.pathX, ys = world.pathY, pv = world.planV;
    if (pv != null && pv.length == xs.length) {
      float v0 = Math.max(world.speed, pv[0]);
      float end = Math.min(world.pathEnd, FAR);
      if (v0 > 1.5f) {
        for (int i = 0; i + 1 < pv.length; i++) {
          float x0 = Math.max(xs[i], Frame.RADAR_TO_CAMERA), x1 = Math.min(xs[i + 1], end);
          if (x1 <= x0) continue;
          float d0 = slowdown(v0, pv[i]), d1 = slowdown(v0, pv[i + 1]);
          if (d0 < 0.04f && d1 < 0.04f) continue;
          float[] c = mix(PLAN_AMBER, CAM_RED, Math.min(1f, (d0 + d1) / 2f));
          band(xs, ys, x0, x1, -out, -in, 0.023f, c, 0.85f * d0, 0.85f * d1);
          band(xs, ys, x0, x1, in, out, 0.023f, c, 0.85f * d0, 0.85f * d1);
        }
      }
    }
  }

  /** 모델이 본 앞차가 2·4·6 초 뒤 있을 곳에 가로 막대(앞뒤 굵기 w[m], 진하기 배율 k). */
  private void leadMarks(float[] c, float w, float k) {
    float la = world.leadPredAlpha;
    if (la > 0.02f && world.leadPredX != null) {
      float[] lx = world.leadPredX, ly = world.leadPredY;
      for (int i = 1; i <= 3 && i < lx.length; i++) {
        float x = lx[i];
        if (x < 2f || x > FAR) continue;
        float a = la * k * (0.55f - 0.13f * i);
        tri4(x, -(ly[i] - 0.9f), x + w, -(ly[i] - 0.9f), x + w, -(ly[i] + 0.9f), x, -(ly[i] + 0.9f), 0.021f, c, a, a);
      }
    }
  }

  /** 모델 정지 지점 바닥 글씨: 내비 적색 신호 근처면 "신호", 아니면 "정지"(앞차 뒤면 안 쓴다). */
  private void modelTexts() {
    float sa = world.stopAlpha;
    if (sa < 0.02f || world.stopWhy == World.STOP_LEAD || world.pathX == null) return;
    float x = world.stopX - 5f;
    if (x < 5f || x > FAR) return;
    float y = World.sample(world.pathX, world.pathY, x);
    String t = world.stopWhy == World.STOP_LIGHT ? "신호" : "정지";
    groundText.draw(vp, t, x, -y, world.laneHeading(x), 2.6f, 6.0f, NAV_WHITE, 0.9f * sa, HORIZON, fogNear, FAR);
  }

  /**
   * CarrotNavi 경로선: 옅은 청록 띠(폭 3.2 m), 자차 앞 6 m 부터.
   * Tmap 경로는 도로 가운데 선이라 그대로 그리면 3차로 도로에선 가운데 차로에 깔린다. 그래서 자차 앞 8 m 에서
   * 경로가 자차 경로(모델)에 오도록 경로의 법선 방향으로 밀고(내 차로), Tmap 이 권장 차로를 주면 10~40 m 사이에
   * 가장 가까운 권장 차로로 옮겨 간다(바꿔야 할 차로가 보이게).
   */
  private void routeLine() {
    Frame f = world.last;
    Guide.Tbt t = f == null ? null : f.tbt;
    if (t == null || t.routeX.length < 2) return;
    float[] xs = t.routeX.clone(), ys = t.routeY.clone();
    laneAlignRoute(xs, ys, t);
    for (int i = 0; i + 1 < xs.length; i++) {
      float sx = xs[i], sy = ys[i], ex = xs[i + 1], ey = ys[i + 1];
      float dx = ex - sx, dy = ey - sy, len = (float) Math.hypot(dx, dy);
      if (len < 0.1f || (Math.max(sx, ex) < 6f) || Math.min(sx, ex) > FAR) continue;
      float nx = -dy / len * 1.6f, ny = dx / len * 1.6f;   // 법선(폭 3.2 m: 경로 띠보다 넓어 직진에서도 테두리로 보인다)
      int pieces = Math.max(1, (int) Math.ceil(len / 5f));  // 긴 구간을 5 m 씩(투명도가 구간 전체로 번지지 않게)
      for (int k = 0; k < pieces; k++) {
        float u0 = (float) k / pieces, u1 = (float) (k + 1) / pieces;
        float x0 = sx + dx * u0, y0 = sy + dy * u0, x1 = sx + dx * u1, y1 = sy + dy * u1;
        if (Math.max(x0, x1) < 6f || Math.min(x0, x1) > FAR) continue;
        float a0 = Math.max(0f, 0.34f * Math.min(1f, (x0 - 6f) / 8f)), a1 = Math.max(0f, 0.34f * Math.min(1f, (x1 - 6f) / 8f));
        tri4(x0 + nx, -(y0 + ny), x1 + nx, -(y1 + ny), x1 - nx, -(y1 - ny), x0 - nx, -(y0 - ny), 0.009f, ROUTE_TEAL, a0, a1);
      }
    }
  }

  /** 경로선을 내 차로·권장 차로로 민다(routeLine 설명). xs, ys 를 고친다. */
  private void laneAlignRoute(float[] xs, float[] ys, Guide.Tbt t) {
    int n = xs.length;
    final float x0 = 8f;
    float ry = Float.NaN;
    for (int i = 0; i + 1 < n; i++) {
      if ((xs[i] - x0) * (xs[i + 1] - x0) <= 0f && xs[i] != xs[i + 1]) {
        ry = ys[i] + (ys[i + 1] - ys[i]) * (x0 - xs[i]) / (xs[i + 1] - xs[i]);
        break;
      }
    }
    if (Float.isNaN(ry) || world.pathX == null) return;
    float ego = pathY(x0) - ry;
    if (Math.abs(ego) > 8f) return;   // 경로가 지금 도로가 아니다(갈림길 직전 등)
    // 권장 차로로 옮길 폭: (가장 가까운 권장 차로 - 지금 차로) × 차로 폭
    float laneShift = 0f;
    int nl = t.laneTurn.length;
    if (nl > 0) {
      int cur = t.laneCurrent >= 1 && t.laneCurrent <= nl ? t.laneCurrent : -1;
      int[] est = world.estimateLane();
      if (cur < 0 && est != null && est[1] == nl) cur = est[0];
      int rec = -1;
      for (int i = 1; cur >= 1 && i <= nl; i++) if (t.laneRec[i - 1] && (rec < 0 || Math.abs(i - cur) < Math.abs(rec - cur))) rec = i;
      if (rec >= 1) {
        float w = 3.4f;
        if (world.laneX[1] != null && world.laneX[2] != null && world.laneConf[1] > 0.5f && world.laneConf[2] > 0.5f) {
          w = Math.max(2.8f, Math.min(4.2f, World.sample(world.laneX[2], world.laneY[2], x0) - World.sample(world.laneX[1], world.laneY[1], x0)));
        }
        laneShift = (rec - cur) * w;   // 차로 번호는 왼쪽부터, 모델 y 는 오른쪽 +
      }
    }
    // 점마다 경로 법선(오른쪽 +)으로 민다. 호 길이 s 는 자차 앞 x0 부터 잰다.
    float[] ox = new float[n], oy = new float[n];
    float sAlong = 0f;
    for (int i = 0; i < n; i++) {
      if (i > 0 && xs[i] > x0) sAlong += (float) Math.hypot(xs[i] - xs[i - 1], ys[i] - ys[i - 1]);
      int a = Math.max(0, i - 1), b = Math.min(n - 1, i + 1);
      float tx = xs[b] - xs[a], ty = ys[b] - ys[a], l = (float) Math.hypot(tx, ty);
      float nx = l < 1e-3f ? 0f : -ty / l, ny = l < 1e-3f ? 1f : tx / l;
      float u = Math.max(0f, Math.min(1f, (sAlong - 2f) / 30f));
      u = u * u * (3f - 2f * u);
      float d = ego + laneShift * u;
      ox[i] = xs[i] + nx * d;
      oy[i] = ys[i] + ny * d;
    }
    System.arraycopy(ox, 0, xs, 0, n);
    System.arraycopy(oy, 0, ys, 0, n);
  }

  private static float[] lightColor(String light) {
    return "green".equals(light) ? LIGHT_GREEN : ("left".equals(light) ? LIGHT_LEFT : LIGHT_RED);
  }

  /** 자차로 바닥의 제한속도 숫자(땅에 고정돼 뒤로 흘러간다), 단속 지점 앞의 단속 속도. */
  private void navTexts() {
    Frame f = world.last;
    Frame.Nav n = f == null ? null : f.navShown();
    if (n == null || world.pathX == null) return;
    float fogNear = this.fogNear;
    if (n.limit > 0) {
      String t = String.valueOf(n.limit);
      final float spacing = 28f;
      for (float x = 9f + mod(-odo, spacing); x < 100f; x += spacing) {
        // 단속 띠와 겹치는 자리는 건너뛴다
        if (n.camDist > 0 && Math.abs(x - (n.camDist - 9f)) < 11f) continue;
        float a = 0.72f * Math.min(1f, (x - 5f) / 8f);
        float y = World.sample(world.pathX, world.pathY, x);
        groundText.draw(vp, t, x, -y, world.laneHeading(x), 2.9f, 8.5f, NAV_WHITE, a, HORIZON, fogNear, FAR);
      }
    }
    if (n.camDist > 0 && n.camDist < FAR && n.camLimit > 0) {
      float x = n.camDist - 9f;
      if (x > 6f) {
        float y = World.sample(world.pathX, world.pathY, x);
        groundText.draw(vp, String.valueOf(n.camLimit), x, -y, world.laneHeading(x), 3.0f, 9.0f, CAM_RED, 0.95f, HORIZON, fogNear, FAR);
      }
    }
  }

  private float fadeEnds(float x) {
    float back = Math.min(1f, (x + 11f) / 4f), front = Math.min(1f, (2f - x) / 2f);
    return Math.max(0f, Math.min(back, front));
  }

  private float laneAt(int i, float x, float fallback) {
    if (world.laneX[i] == null || world.laneConf[i] < 0.2f) return fallback;
    return World.sample(world.laneX[i], world.laneY[i], Math.max(0, x));
  }

  /**
   * 경로 띠. 꺼짐 회색, 상시조향(조향만) 초록, 롱컨까지 작동하면 앞으로 흐르는 무지개.
   * 자차 앞 범퍼부터 경로 끝까지 멀수록 옅어지고, 작동 중엔 가장자리를 밝게 긋는다.
   */
  private void path() {
    if (world.pathX == null) return;
    float on = world.pathAlpha, rb = world.rainbow, gr = world.green;
    float[] base = mix(PATH_OFF, PATH_GREEN, Math.min(1f, gr));
    float[] edge = mix(PATH_EDGE, PATH_GREEN_EDGE, Math.min(1f, gr));
    float a = 0.08f + 0.40f * on;
    float cut = world.pathEnd;
    // 몸통은 가장자리가 녹고 가운데 광택·물결이 있는 띠(ST_PATH). 셰이더가 바깥 20 % 를 녹이므로 조금 넓게.
    ribbonFade(world.pathX, world.pathY, 1.75f * 1.12f, 0.02f, base, a * 1.15f * (1f - rb), 0f, false, cut, ST_PATH);
    if (rb > 0.02f) ribbonFade(world.pathX, world.pathY, 1.75f * 1.12f, 0.02f, base, a * rb * 1.3f, 0f, true, cut, ST_PATH);
    if (on > 0.02f) {
      ribbonFade(world.pathX, world.pathY, 0.12f * AA_WIDEN, 0.022f, edge, 0.80f * on * (1f - rb), -0.82f, false, cut, ST_LINE);
      ribbonFade(world.pathX, world.pathY, 0.12f * AA_WIDEN, 0.022f, edge, 0.80f * on * (1f - rb), 0.82f, false, cut, ST_LINE);
      if (rb > 0.02f) {
        ribbonFade(world.pathX, world.pathY, 0.12f * AA_WIDEN, 0.022f, edge, 0.95f * rb, -0.82f, true, cut, ST_LINE);
        ribbonFade(world.pathX, world.pathY, 0.12f * AA_WIDEN, 0.022f, edge, 0.95f * rb, 0.82f, true, cut, ST_LINE);
      }
    }
  }

  /** 무지개 색(거리와 시간에 따라 흐른다). */
  private final float[] rainbowC = new float[3];

  private float[] rainbowAt(float x) {
    float h = mod(x / 45f - rainbowPhase, 1f) * 6f;
    int i = (int) h;
    float f = h - i, s = 0.70f, v = 1.0f;
    float p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
    switch (i % 6) {
      case 0: rainbowC[0] = v; rainbowC[1] = t; rainbowC[2] = p; break;
      case 1: rainbowC[0] = q; rainbowC[1] = v; rainbowC[2] = p; break;
      case 2: rainbowC[0] = p; rainbowC[1] = v; rainbowC[2] = t; break;
      case 3: rainbowC[0] = p; rainbowC[1] = q; rainbowC[2] = v; break;
      case 4: rainbowC[0] = t; rainbowC[1] = p; rainbowC[2] = v; break;
      default: rainbowC[0] = v; rainbowC[1] = p; rainbowC[2] = q;
    }
    return rainbowC;
  }

  /**
   * 깜빡이 화살표. 뜻(World.blinkIntent)에 따라 세 가지:
   * 차선 변경 - 옆 차로 중앙으로 부드럽게 옮겨 가는 화살표,
   * 회전 - 꺾이는 곳(turnAt)까지 곧게 가다가 90° 로 도는 화살표,
   * 유턴 - 앞으로 갔다가 반원을 그리며 돌아오는 화살표.
   * 모두 띠 위로 갈매기 무늬가 앞으로 흐르고 끝에 화살촉이 있다. 회전 중엔 이미 돈 만큼 덜 꺾는다.
   */
  private final float[] arrowX = new float[32], arrowY = new float[32];
  private static final int POLY_MAX = 160;
  private final float[] polyX = new float[POLY_MAX], polyY = new float[POLY_MAX], polyS = new float[POLY_MAX];
  private int polyN;
  private final float[] shownTurnAt = {-1f, -1f};

  private void blinkerArrows() {
    for (int side = -1; side <= 1; side += 2) {
      int s = side < 0 ? 0 : 1;
      float[] shape = world.blinkShape[s];
      float lane = shape[World.LANE], turn = shape[World.TURN], uturn = shape[World.UTURN];
      // 꺾이는 곳은 부드럽게 따라간다(내비 거리가 1초마다 바뀌어도 튀지 않게)
      float ta = world.turnAt[s];
      shownTurnAt[s] = shownTurnAt[s] < 0 ? ta : shownTurnAt[s] + (ta - shownTurnAt[s]) * 0.08f;
      if (lane > 0.02f) {
        // openpilot 이 핸들을 돌리는 중(진행·마무리)이면 경로색, 운전자 확인·사각지대 대기(준비)면 천천히 숨쉬는 호박색.
        float run = world.lcRun[s], wait = world.lcWait[s];
        float[] c = run > 0.02f ? mix(BLINK_AMBER, mix(PATH_ON, PATH_GREEN, Math.min(1f, world.green)), run) : BLINK_AMBER;
        float breathe = 1f - wait * 0.45f * (0.5f + 0.5f * (float) Math.cos(lcClock * 2.0 * Math.PI / 1.6));
        laneChangeArrow(side, lane * breathe, c);
      }
      if (turn > 0.02f) {
        float rem = Math.max(0f, (float) Math.PI / 2 - world.turned[s]);
        turnArrow(side, shownTurnAt[s], side < 0 ? 9f : 7f, rem, 10f, turn);
      }
      if (uturn > 0.02f) {
        float rem = Math.max(0f, (float) Math.PI - world.turned[s]);
        turnArrow(side, shownTurnAt[s], 4.2f, rem, 9f, uturn);
      }
    }
  }

  /** 차선 변경: 자차로 중앙에서 옆 차로 중앙으로 휘어 들어가는 화살표. */
  private void laneChangeArrow(int side, float a, float[] color) {
    final float x0 = 4f, x1 = 32f;
    for (int i = 0; i < arrowX.length; i++) {
      float x = x0 + (x1 - x0) * i / (arrowX.length - 1);
      float t = Math.max(0f, Math.min(1f, (x - 7f) / 20f));
      t = t * t * (3 - 2 * t);
      float c = pathY(x);
      arrowX[i] = x;
      arrowY[i] = c + (world.laneCenter(side, x) - c) * t;
    }
    polyN = 0;
    for (int i = 0; i < arrowX.length; i++) polyAdd(arrowX[i], arrowY[i]);
    polyArrow(a, 1.0f, color);
  }

  /**
   * 회전·유턴: 경로를 따라 at 까지 곧게, 그 뒤 반지름 r 로 angle 만큼 side 쪽으로 돌고 tail 만큼 곧게.
   * 모델 좌표(y 오른쪽 +)로 점을 만든다.
   */
  private void turnArrow(int side, float at, float r, float angle, float tail, float a) {
    polyN = 0;
    float x = 4f;
    at = Math.max(x + 1f, at);
    for (; x < at; x += 1.5f) polyAdd(x, pathY(x));
    float px = at, py = pathY(at);
    polyAdd(px, py);
    // 꺾이기 시작하는 곳의 진행 방향(경로 기울기)
    float sl = world.pathX == null ? 0f : slopeAt(world.pathX, world.pathY, at);
    double h = Math.atan(sl);           // 모델 y 오른쪽 + 기준 방향각(오른쪽으로 돌면 +)
    double dir = side < 0 ? -1 : 1;     // 왼쪽 회전은 방향각이 줄어든다
    int n = Math.max(2, (int) Math.ceil(angle * r / 1.0f));
    // 원 중심은 진행 방향의 side 쪽 r
    double cx = px - dir * r * Math.sin(h), cy = py + dir * r * Math.cos(h);
    for (int i = 1; i <= n; i++) {
      double th = h + dir * angle * i / n;
      polyAdd((float) (cx + dir * r * Math.sin(th)), (float) (cy - dir * r * Math.cos(th)));
    }
    double he = h + dir * angle;
    float ex = polyX[polyN - 1], ey = polyY[polyN - 1];
    for (float d = 1.5f; d <= tail; d += 1.5f) polyAdd(ex + d * (float) Math.cos(he), ey + d * (float) Math.sin(he));
    polyArrow(a, 1.0f, BLINK_AMBER);
  }

  private void polyAdd(float x, float y) {
    if (polyN >= POLY_MAX) return;
    if (polyN > 0) {
      float d = (float) Math.hypot(x - polyX[polyN - 1], y - polyY[polyN - 1]);
      if (d < 0.05f) return;
      polyS[polyN] = polyS[polyN - 1] + d;
    } else polyS[0] = 0f;
    polyX[polyN] = x; polyY[polyN] = y;
    polyN++;
  }

  /** polyX/Y 를 따라 color 색 띠 + 흐르는 갈매기 무늬 + 끝 화살촉. scale 은 무늬 크기. */
  private void polyArrow(float a, float scale, float[] color) {
    if (polyN < 2) return;
    float total = polyS[polyN - 1];
    for (int i = 0; i + 1 < polyN; i++) {
      float fa0 = a * 0.30f * Math.min(1f, polyS[i] / 4f), fa1 = a * 0.30f * Math.min(1f, polyS[i + 1] / 4f);
      polyNormal(i, pa); polyNormal(i + 1, pb);
      float hw = 0.55f;
      tri4(polyX[i] - pa[0] * hw, -(polyY[i] - pa[1] * hw), polyX[i + 1] - pb[0] * hw, -(polyY[i + 1] - pb[1] * hw),
          polyX[i + 1] + pb[0] * hw, -(polyY[i + 1] + pb[1] * hw), polyX[i] + pa[0] * hw, -(polyY[i] + pa[1] * hw),
          0.024f, color, fa0, fa1);
    }
    float phase = mod(blinkPhase / 0.8f, 1f);
    int count = Math.max(2, Math.min(5, Math.round(total / 9f)));
    for (int k = 0; k < count; k++) {
      float u = (k + phase) / count;
      float sAt = 4f + (total - 8f) * u;
      polyChevron(sAt, 0.9f * scale, 1.1f * scale, color, a * 0.85f * (float) Math.sin(Math.PI * u));
    }
    polyChevron(total, 1.6f, 1.8f, color, a * 0.9f);
  }

  /** 점 i 의 오른쪽 법선(모델 좌표)을 out 에. */
  private void polyNormal(int i, float[] out) {
    int i0 = Math.max(0, i - 1), i1 = Math.min(polyN - 1, i + 1);
    float tx = polyX[i1] - polyX[i0], ty = polyY[i1] - polyY[i0];
    float l = (float) Math.hypot(tx, ty);
    if (l < 1e-4f) { out[0] = 0f; out[1] = 1f; return; }
    out[0] = -ty / l; out[1] = tx / l;
  }

  /** 호 길이 s 지점의 점과 진행 방향(단위 벡터)을 out = {x, y, tx, ty} 에. */
  private final float[] polyAt = new float[4];

  private void polyPoint(float s, float[] out) {
    int i = 1;
    while (i < polyN - 1 && polyS[i] < s) i++;
    float seg = Math.max(1e-4f, polyS[i] - polyS[i - 1]);
    float t = Math.max(0f, Math.min(1f, (s - polyS[i - 1]) / seg));
    float tx = polyX[i] - polyX[i - 1], ty = polyY[i] - polyY[i - 1], l = (float) Math.hypot(tx, ty);
    out[0] = polyX[i - 1] + tx * t; out[1] = polyY[i - 1] + ty * t;
    out[2] = l < 1e-4f ? 1f : tx / l; out[3] = l < 1e-4f ? 0f : ty / l;
  }

  /** 띠 위 호 길이 s 지점에 진행 방향을 향한 ∧ 모양. */
  private void polyChevron(float s, float w, float len, float[] c, float a) {
    if (a < 0.01f) return;
    polyPoint(s, polyAt);
    float x = polyAt[0], y = polyAt[1], tx = polyAt[2], ty = polyAt[3], nx = -ty, ny = tx;
    float bx = x - tx * len, by = y - ty * len, ix = x - tx * len * 0.55f, iy = y - ty * len * 0.55f;
    float lx = bx - nx * w, ly = by - ny * w, rx = bx + nx * w, ry = by + ny * w;
    vert(x, -y, 0.026f, c, a); vert(lx, -ly, 0.026f, c, a); vert(ix, -iy, 0.026f, c, a);
    vert(x, -y, 0.026f, c, a); vert(ix, -iy, 0.026f, c, a); vert(rx, -ry, 0.026f, c, a);
  }

  /** 그릴 방향: 차로 방향, 마주 오는 차는 반대로. */
  private static float heading(World.Obj o) {
    return o.oncoming || o.facing ? o.heading + (float) Math.PI : o.heading;
  }

  private Meshes.Mesh meshFor(World.Obj o) {
    return o.kind == 2 ? truck : (o.kind == 4 || o.kind == 5 ? moto : car);
  }

  /**
   * 같은 차로에서 앞뒤 차가 차 길이보다 가깝게 잡히면(레이더 2번째 물체·비전 거리 오차) 겹쳐 그려진다.
   * 그릴 때만 먼 차를 앞으로 밀어 최소 간격을 둔다. objs 는 먼 차부터 정렬돼 있다.
   */
  private float[] separate(java.util.List<World.Obj> objs) {
    float[] xs = new float[objs.size()];
    for (int i = 0; i < xs.length; i++) xs[i] = objs.get(i).x;
    for (int i = xs.length - 1; i >= 0; i--) {          // 가까운 차부터
      World.Obj near = objs.get(i);
      float minX = xs[i] + meshFor(near).length + 0.8f;
      for (int j = i - 1; j >= 0; j--) {
        if (Math.abs(objs.get(j).y - near.y) < 1.5f && xs[j] < minX && xs[j] >= xs[i]) xs[j] = minX;
      }
    }
    return xs;
  }

  /** 차 아래 부드러운 그림자, 그리고 작동 중일 때 선행차 아래 파란 빛. */
  private void shadows() {
    java.util.List<World.Obj> objs = new java.util.ArrayList<>(world.objs);
    java.util.Collections.sort(objs, FAR_FIRST);
    float[] drawX = separate(objs);
    for (int i = 0; i < objs.size(); i++) {
      World.Obj o = objs.get(i);
      Meshes.Mesh m = meshFor(o);
      float cx = drawX[i] + m.length / 2, cy = -o.y;
      if (o.lead && world.pathAlpha > 0.05f) {
        float[] glow = world.rainbow > 0.5f ? rainbowAt(o.x) : mix(PATH_ON, PATH_GREEN, Math.min(1f, world.green));
        ellipse(cx, cy, o.heading, m.length * 0.95f, m.width * 1.25f, 0.025f, glow, 0.45f * world.pathAlpha * o.alpha);
      }
      if (o.danger > 0.02f)   // 사각지대 차 아래 붉은 기운
        ellipse(cx, cy, o.heading, m.length * 0.85f, m.width * 1.1f, 0.026f, BSD, 0.40f * o.danger * o.alpha);
      if (o.cut > 0.02f) {
        // 끼어드는 차: 바닥에 호박색 빛이 깜빡이 박자로 맥박친다.
        float pulse = 0.65f + 0.35f * (float) Math.cos(blinkPhase / 0.8f * 2.0 * Math.PI);
        ellipse(cx, cy, o.heading, m.length * 1.05f, m.width * 1.45f, 0.026f, CUTIN_PAINT, 0.55f * pulse * o.cut * o.alpha);
      }
      ellipse(cx, cy, o.heading, m.length * 0.62f, m.width * 0.72f, 0.03f, new float[]{0f, 0f, 0f}, 0.55f * o.alpha);
    }
    ellipse(EGO_CX, 0f, 0f, car.length * 0.62f, car.width * 0.72f, 0.03f, new float[]{0f, 0f, 0f}, 0.55f);
  }

  /** 가운데 진하고 가장자리 투명한 타원(반지름 rx, ry). */
  private void ellipse(float cx, float cy, float heading, float rx, float ry, float z, float[] c, float a) {
    final int SEG = 28;
    float ch = (float) Math.cos(heading), sh = (float) Math.sin(heading);
    float px = 0, py = 0;
    for (int k = 0; k <= SEG; k++) {
      double th = 2 * Math.PI * k / SEG;
      float lx = rx * (float) Math.cos(th), ly = ry * (float) Math.sin(th);
      float wx = cx + lx * ch - ly * sh, wy = cy + lx * sh + ly * ch;
      if (k > 0) {
        vert(cx, cy, z, c, a); vert(px, py, z, c, 0f); vert(wx, wy, z, c, 0f);
      }
      px = wx; py = wy;
    }
  }

  // ------------------------------------------------------------------ 차량

  private void drawMesh(Meshes.Mesh m, float x, float y, float heading, float[] paint, float alpha,
                        float brake, boolean blinkL, boolean blinkR) {
    if (alpha < 0.01f) return;
    GLES20.glUseProgram(litProg);
    // 자차 대체 그리기(EGO_PAINT)만 유리·검정을 살리고, 주변 차는 한 가지 색
    GLES20.glUniform1f(lMono, paint == EGO_PAINT ? 0f : 1f);
    GLES20.glUniform3f(lLamp, brake, blinkL ? 1f : 0f, blinkR ? 1f : 0f);
    GLES20.glUniform1f(lHalfW, m.width / 2);
    Matrix.setIdentityM(model, 0);
    Matrix.translateM(model, 0, x, y, 0);
    Matrix.rotateM(model, 0, (float) Math.toDegrees(heading), 0, 0, 1);
    Matrix.multiplyMM(mvp, 0, vp, 0, model, 0);
    GLES20.glUniformMatrix4fv(lMvp, 1, false, mvp, 0);
    GLES20.glUniformMatrix4fv(lModel, 1, false, model, 0);
    GLES20.glUniform3fv(lPaint, 1, paint, 0);
    GLES20.glUniform1f(lAlpha, alpha);
    m.verts.position(0);
    GLES20.glVertexAttribPointer(lPos, 3, GLES20.GL_FLOAT, false, Meshes.STRIDE * 4, m.verts);
    GLES20.glEnableVertexAttribArray(lPos);
    m.verts.position(3);
    GLES20.glVertexAttribPointer(lNrm, 3, GLES20.GL_FLOAT, false, Meshes.STRIDE * 4, m.verts);
    GLES20.glEnableVertexAttribArray(lNrm);
    m.verts.position(6);
    GLES20.glVertexAttribPointer(lMat, 4, GLES20.GL_FLOAT, false, Meshes.STRIDE * 4, m.verts);
    GLES20.glEnableVertexAttribArray(lMat);
    m.verts.position(10);
    GLES20.glVertexAttribPointer(lRim, 1, GLES20.GL_FLOAT, false, Meshes.STRIDE * 4, m.verts);
    GLES20.glEnableVertexAttribArray(lRim);
    m.idx.position(0);
    GLES20.glDrawElements(GLES20.GL_TRIANGLES, m.count, GLES20.GL_UNSIGNED_SHORT, m.idx);
  }

  // ------------------------------------------------------------------ 기하 도우미

  private void beginFlat() { stageLen = 0; dynCount = 0; }

  private void flushFlat() { flushFlat(vp, true); }

  private void flushFlat(float[] matrix, boolean fog) {
    if (fog) flushFlat(matrix, fogNear, fogFar);
    else flushFlat(matrix, 1e5f, 2e5f);
  }

  private void flushFlat(float[] matrix, float fogFrom, float fogTo) {
    if (dynCount == 0) return;
    dyn.position(0);
    dyn.put(stage, 0, stageLen);
    GLES20.glUseProgram(flatProg);
    GLES20.glUniformMatrix4fv(fMvp, 1, false, matrix, 0);
    GLES20.glUniform3fv(fFog, 1, HORIZON, 0);
    GLES20.glUniform2f(fFogRange, fogFrom, fogTo);
    dyn.position(0);
    GLES20.glVertexAttribPointer(fPos, 3, GLES20.GL_FLOAT, false, FLAT_STRIDE * 4, dyn);
    GLES20.glEnableVertexAttribArray(fPos);
    dyn.position(3);
    GLES20.glVertexAttribPointer(fCol, 4, GLES20.GL_FLOAT, false, FLAT_STRIDE * 4, dyn);
    GLES20.glEnableVertexAttribArray(fCol);
    dyn.position(7);
    GLES20.glVertexAttribPointer(fUv, 3, GLES20.GL_FLOAT, false, FLAT_STRIDE * 4, dyn);
    GLES20.glEnableVertexAttribArray(fUv);
    // 경로 물결 시계: 20π 마다 되돌려도 sin(… - 3t) 가 이어진다(3 × 20π = 30 주기)
    GLES20.glUniform1f(fTime, clock % (float) (20.0 * Math.PI));
    GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, dynCount);
    GLES20.glDisableVertexAttribArray(fUv);
    dynCount = 0;
    stageLen = 0;
  }

  private void vert(float x, float y, float z, float[] c, float a) {
    int i = stageLen;
    if (i + FLAT_STRIDE > stage.length) return;
    float[] b = stage;
    b[i] = x; b[i + 1] = y; b[i + 2] = z; b[i + 3] = c[0]; b[i + 4] = c[1]; b[i + 5] = c[2]; b[i + 6] = a * aMul;
    b[i + 7] = 0.5f; b[i + 8] = 0f; b[i + 9] = ST_PLAIN;
    stageLen = i + FLAT_STRIDE;
    dynCount++;
  }

  /** 무늬 있는 꼭짓점. u 띠 폭 방향 0~1, v 땅에 고정된 앞뒤 거리[m](점선 위상), st 스타일(ST_*). */
  private void vertS(float x, float y, float z, float[] c, float a, float u, float v, float st) {
    int i = stageLen;
    if (i + FLAT_STRIDE > stage.length) return;
    float[] b = stage;
    b[i] = x; b[i + 1] = y; b[i + 2] = z; b[i + 3] = c[0]; b[i + 4] = c[1]; b[i + 5] = c[2]; b[i + 6] = a * aMul;
    b[i + 7] = u; b[i + 8] = v; b[i + 9] = st;
    stageLen = i + FLAT_STRIDE;
    dynCount++;
  }

  /**
   * 선(xs, ys)에서 옆으로 d0~d1 떨어진 띠 조각(앞뒤 x0~x1)을 스타일 st 로. u 는 d0 쪽 0 → d1 쪽 1.
   * v 는 x + (주행거리 mod 10): 점선 위상이 땅에 고정되고(주행하면 뒤로 흐름), 값이 작아 셰이더 정밀도도 충분하다.
   */
  private void bandS(float[] xs, float[] ys, float x0, float x1, float d0, float d1, float z, float[] c, float aBack, float aFront, float st) {
    offsetPoint(xs, ys, x0, d0, pa);
    offsetPoint(xs, ys, x1, d0, pb);
    offsetPoint(xs, ys, x1, d1, pc);
    offsetPoint(xs, ys, x0, d1, pd);
    float ph = mod(odo, 10f), v0 = x0 + ph, v1 = x1 + ph;
    vertS(pa[0], -pa[1], z, c, aBack, 0f, v0, st); vertS(pb[0], -pb[1], z, c, aFront, 0f, v1, st); vertS(pc[0], -pc[1], z, c, aFront, 1f, v1, st);
    vertS(pa[0], -pa[1], z, c, aBack, 0f, v0, st); vertS(pc[0], -pc[1], z, c, aFront, 1f, v1, st); vertS(pd[0], -pd[1], z, c, aBack, 1f, v0, st);
  }

  /** 연속 띠(자차 뒤 BEHIND ~ 앞 FAR)를 스타일 st 로. 점선도 셰이더가 자르므로 기하는 연속이다. */
  private void ribbonS(float[] xs, float[] ys, float offset, float w, float z, float[] c, float a, float st) {
    float step = 1.5f, h = w / 2;
    for (float x = BEHIND; x < FAR; x += step)
      bandS(xs, ys, x, Math.min(FAR, x + step), offset - h, offset + h, z, c, a, a, st);
  }

  private void tri(float x0, float y0, float z0, float x1, float y1, float z1, float x2, float y2, float z2, float[] c, float a) {
    vert(x0, y0, z0, c, a); vert(x1, y1, z1, c, a); vert(x2, y2, z2, c, a);
  }

  /** 바닥 사각형(GL 좌표). 앞쪽(x1)과 뒤쪽(x0) 색을 따로 줄 수 있다. */
  private void quad(float x0, float y0, float x1, float y1, float z, float[] c0, float a0, float[] c1, float a1) {
    vert(x0, y0, z, c0, a0); vert(x1, y0, z, c1, a1); vert(x1, y1, z, c1, a1);
    vert(x0, y0, z, c0, a0); vert(x1, y1, z, c1, a1); vert(x0, y1, z, c0, a0);
  }

  /** 네 점 바닥 사각형. 앞뒤 투명도 따로. (p0,p3) 뒤쪽, (p1,p2) 앞쪽. */
  private void tri4(float x0, float y0, float x1, float y1, float x2, float y2, float x3, float y3, float z,
                    float[] c, float aBack, float aFront) {
    vert(x0, y0, z, c, aBack); vert(x1, y1, z, c, aFront); vert(x2, y2, z, c, aFront);
    vert(x0, y0, z, c, aBack); vert(x2, y2, z, c, aFront); vert(x3, y3, z, c, aBack);
  }

  /** 세로 면(램프). 두 점 (x,y) 사이, 높이 z0~z1. */
  private void vquad(float xa, float ya, float xb, float yb, float z0, float z1, float[] c, float a) {
    vert(xa, ya, z0, c, a); vert(xb, yb, z0, c, a); vert(xb, yb, z1, c, a);
    vert(xa, ya, z0, c, a); vert(xb, yb, z1, c, a); vert(xa, ya, z1, c, a);
  }

  /** 경로 띠: 자차 앞에서 진하고 멀어질수록 옅어진다. */
  private void ribbonFade(float[] xs, float[] ys, float w, float z, float[] c, float a, float offset) {
    ribbonFade(xs, ys, w, z, c, a, offset, false);
  }

  private void ribbonFade(float[] xs, float[] ys, float w, float z, float[] c, float a, float offset, boolean rainbow) {
    ribbonFade(xs, ys, w, z, c, a, offset, rainbow, 999f);
  }

  private void ribbonFade(float[] xs, float[] ys, float w, float z, float[] c, float a, float offset, boolean rainbow, float cut) {
    ribbonFade(xs, ys, w, z, c, a, offset, rainbow, cut, ST_PLAIN);
  }

  /**
   * cut: 띠가 끝나는 앞 거리[m](선행차 뒤). 옅어지는 정도는 경로 전체 길이 기준이라 선행차가 바뀌어도 색이 튀지 않는다.
   * st: 셰이더 무늬(ST_*).
   */
  private void ribbonFade(float[] xs, float[] ys, float w, float z, float[] c, float a, float offset, boolean rainbow, float cut, float st) {
    if (a < 0.005f) return;
    float full = Math.min(FAR, xs[xs.length - 1]);
    float end = Math.min(full, cut);
    float start = Frame.RADAR_TO_CAMERA;
    if (end < start + 0.5f || full < 3f) return;
    float step = 1f, h = w / 2, taper = Math.min(2.5f, (end - start) * 0.5f);
    for (float x = start; x < end; x += step) {
      float x1 = Math.min(end, x + step);
      float t0 = (x - start) / (full - start), t1 = (x1 - start) / (full - start);
      float a0 = a * (1 - t0) * (1 - t0), a1 = a * (1 - t1) * (1 - t1);
      if (end < full) {   // 선행차 앞에서 짧게 사라진다
        a0 *= Math.min(1f, (end - x) / taper);
        a1 *= Math.min(1f, (end - x1) / taper);
      }
      if (st == ST_PLAIN) band(xs, ys, x, x1, offset - h, offset + h, z, rainbow ? rainbowAt(x) : c, a0, a1);
      else bandS(xs, ys, x, x1, offset - h, offset + h, z, rainbow ? rainbowAt(x) : c, a0, a1, st);
    }
  }

  private static float mod(float v, float m) {
    float r = v % m;
    return r < 0 ? r + m : r;
  }

  private static float[] mix(float[] a, float[] b, float t) {
    return new float[]{a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t};
  }
}
