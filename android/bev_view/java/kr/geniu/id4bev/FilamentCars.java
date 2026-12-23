package kr.geniu.id4bev;

import android.content.Context;
import android.opengl.EGL14;
import android.opengl.GLES30;
import android.opengl.Matrix;
import android.util.Log;

import com.google.android.filament.Box;
import com.google.android.filament.Camera;
import com.google.android.filament.Engine;
import com.google.android.filament.EntityManager;
import com.google.android.filament.Fence;
import com.google.android.filament.Filament;
import com.google.android.filament.IndexBuffer;
import com.google.android.filament.IndirectLight;
import com.google.android.filament.LightManager;
import com.google.android.filament.Material;
import com.google.android.filament.MaterialInstance;
import com.google.android.filament.RenderTarget;
import com.google.android.filament.RenderableManager;
import com.google.android.filament.Renderer;
import com.google.android.filament.Scene;
import com.google.android.filament.Texture;
import com.google.android.filament.TextureSampler;
import com.google.android.filament.TransformManager;
import com.google.android.filament.VertexBuffer;
import com.google.android.filament.View;
import com.google.android.filament.Viewport;
import com.google.android.filament.gltfio.Gltfio;
import com.google.android.filament.gltfio.MaterialProvider;
import com.google.android.filament.gltfio.UbershaderProvider;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 내 차를 뺀 차들을 구글 Filament 로 그린다(도장 겉칠, 유리, 금속을 물리 기반으로). 도로·건물·내 차는 Scene3D 그대로다.
 *
 * Filament 는 자기 스레드·GL 컨텍스트에서 우리와 나눠 쓰는 텍스처에 같은 카메라로 색만 그린다. 우리 장면은 같은 모형을 한 번 더 그리며
 * 그 색을 화소 그대로 입힌다({@link Scene3D#skin}). 그래서 앞뒤 가림, 가장자리, 나타나고 사라지기, 안개와 색 변환은 우리 식 그대로다.
 * 순서(모두 GL 스레드): {@link #init} → 매 장면 {@link #begin} → {@link #put} 여러 번 → {@link #render} → (우리 장면) → {@link #await} → skin.
 * Filament 를 못 여는 기기에서는 {@link #ready} 가 거짓이고 예전처럼 Scene3D 가 차도 그린다.
 */
final class FilamentCars {
  /** 시험용(adb --ez filament false): Scene3D 로만 그린다. */
  static volatile boolean enabled = true;
  /** 차 안쪽 가장자리를 매끄럽게 하는 표본 수. S20 에서 차 8대일 때 GPU: Filament 없이 18 %, 1배 23 %, 4배 33 %(305 MHz). 시험은 adb --ei fsaa 4. */
  static volatile int samples = 1;

  private static final String[] SHAPES = {"mini", "sedan", "suv", "van", "pickup", "truck", "bus", "rider"};
  // 모형의 재질 번호(tools/pack_scene_cars.py)
  private static final int PLAIN = 0, GLASS = 1, HEAD = 2, TAIL = 3, TYRE = 4, METAL = 5, PAINT = 6, KINDS = 7;
  private static final int CUBE = 64, LEVELS = 5;

  private static final class Mesh {
    VertexBuffer vb;
    IndexBuffer ib;
    int[] kind, from, count;
    Box box;
  }

  private static final class Body {
    int entity;
    MaterialInstance[] mats;
    boolean used, shown;
  }

  private final Context ctx;
  private final Map<String, Mesh> meshes = new HashMap<>();
  private final Map<String, List<Body>> bodies = new HashMap<>();
  private Engine engine;
  private Renderer renderer;
  private Scene scene;
  private View view;
  private Camera camera;
  private int cameraEntity, sunEntity, headEntity;
  private UbershaderProvider provider;
  private RenderTarget target;
  private Texture color, depth, sky, blank;
  private IndirectLight ibl;
  private Fence fence;
  private boolean broken;
  int colorTex;
  private int width, height;
  private long owner;   // colorTex 를 만든 GL 컨텍스트
  private final float[] lit = new float[10];
  private final float[] m = new float[16];
  private int drawn;
  private long waited;
  private int waits;

  FilamentCars(Context c) { ctx = c; }

  boolean ready() { return enabled && !broken && engine != null && target != null; }

  /** GL 컨텍스트가 새로 생길 때마다. 앞의 것은 버린다. */
  void init() {
    close();
    if (!enabled) return;
    long t = System.nanoTime();
    try {
      Filament.init();
      Gltfio.init();
      engine = new Engine.Builder().backend(Engine.Backend.OPENGL).sharedContext(EGL14.eglGetCurrentContext()).build();
      renderer = engine.createRenderer();
      scene = engine.createScene();
      view = engine.createView();
      cameraEntity = EntityManager.get().create();
      camera = engine.createCamera(cameraEntity);
      camera.setExposure(1f);
      view.setCamera(camera);
      view.setScene(scene);
      view.setPostProcessingEnabled(false);
      view.setShadowingEnabled(false);
      view.setBlendMode(View.BlendMode.TRANSLUCENT);
      Renderer.ClearOptions co = new Renderer.ClearOptions();
      co.clear = true;
      co.setClearColor(0, 0, 0, 0);
      renderer.setClearOptions(co);
      provider = new UbershaderProvider(engine);
      blank = new Texture.Builder().width(1).height(1).levels(1).format(Texture.InternalFormat.RGBA8).usage(Texture.Usage.SAMPLEABLE | Texture.Usage.UPLOADABLE).build(engine);
      ByteBuffer white = direct(4);
      white.putInt(0, -1);
      blank.setImage(engine, 0, new Texture.PixelBufferDescriptor(white, Texture.Format.RGBA, Texture.Type.UBYTE));
      sunEntity = EntityManager.get().create();
      new LightManager.Builder(LightManager.Type.DIRECTIONAL).color(1f, 1f, 1f).intensity(1f).direction(0f, 0f, -1f).build(engine, sunEntity);
      scene.addEntity(sunEntity);
      for (String s : SHAPES) meshes.put(s, load(s));
      Log.i("id4bev", String.format(java.util.Locale.US, "filament: open %.0f ms", (System.nanoTime() - t) / 1e6));
    } catch (Throwable e) {   // 라이브러리가 없는 기기(UnsatisfiedLinkError)도 예전 그리기로
      Log.w("id4bev", "filament off: " + e);
      broken = true;
    }
  }

  void resize(int w, int h) {
    if (engine == null || broken || w == width && h == height && target != null) return;
    try {
      dropTarget();
      width = w;
      height = h;
      int[] id = new int[1];
      GLES30.glGenTextures(1, id, 0);
      colorTex = id[0];
      owner = EGL14.eglGetCurrentContext().getNativeHandle();
      GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, colorTex);
      GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_RGBA16F, w, h);
      GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST);
      GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST);
      GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, 0);
      GLES30.glFinish();   // 다른 컨텍스트에서 보이게
      color = new Texture.Builder().width(w).height(h).levels(1).format(Texture.InternalFormat.RGBA16F)
          .usage(Texture.Usage.COLOR_ATTACHMENT | Texture.Usage.SAMPLEABLE).importTexture(colorTex).build(engine);
      depth = new Texture.Builder().width(w).height(h).levels(1).format(Texture.InternalFormat.DEPTH24).usage(Texture.Usage.DEPTH_ATTACHMENT).build(engine);
      try {
        target = target(samples);
      } catch (RuntimeException e) {   // 이 기기에서 안 되는 표본 수
        Log.w("id4bev", "filament: no " + samples + " samples, " + e);
        target = target(1);
      }
      view.setRenderTarget(target);
      view.setViewport(new Viewport(0, 0, w, h));
    } catch (Throwable e) {
      Log.w("id4bev", "filament target: " + e);
      broken = true;
    }
  }

  private RenderTarget target(int samples) {
    return new RenderTarget.Builder().texture(RenderTarget.AttachmentPoint.COLOR, color).texture(RenderTarget.AttachmentPoint.DEPTH, depth).samples(samples).build(engine);
  }

  // ---- 모형 ----

  private Mesh load(String name) throws Exception {
    ByteArrayOutputStream bo = new ByteArrayOutputStream(1 << 18);
    try (InputStream in = Assets.gz(ctx, name + ".bin.gz")) {
      byte[] b = new byte[1 << 16];
      for (int n; (n = in.read(b)) > 0; ) bo.write(b, 0, n);
    }
    ByteBuffer a = ByteBuffer.wrap(bo.toByteArray()).order(ByteOrder.LITTLE_ENDIAN);
    a.position(8);
    int nv = a.getInt(), nc = a.getInt(), v0 = a.position();
    ByteBuffer pos = direct(nv * 12), tan = direct(nv * 8), col = direct(nv * 4);
    byte[] kind = new byte[nv];
    float[] lo = {9e9f, 9e9f, 9e9f}, hi = {-9e9f, -9e9f, -9e9f};
    for (int i = 0; i < nv; i++) {
      int o = v0 + i * 24;
      for (int j = 0; j < 3; j++) {
        float p = a.getFloat(o + j * 4);
        pos.putFloat(p);
        lo[j] = Math.min(lo[j], p);
        hi[j] = Math.max(hi[j], p);
      }
      // 법선 → 접선 틀의 쿼터니언(z 를 법선으로 돌리는 가장 짧은 회전). w 는 0 이면 안 된다
      float nx = a.get(o + 12) / 127f, ny = a.get(o + 13) / 127f, nz = a.get(o + 14) / 127f, l = (float) Math.sqrt(nx * nx + ny * ny + nz * nz) + 1e-9f;
      nx /= l; ny /= l; nz /= l;
      float qx = -ny, qy = nx, qw = 1f + nz;
      if (qw < 1e-3f) { qx = 1f; qy = 0f; qw = 1e-3f; }
      l = (float) Math.sqrt(qx * qx + qy * qy + qw * qw);
      tan.putShort((short) Math.round(qx / l * 32767)).putShort((short) Math.round(qy / l * 32767)).putShort((short) 0).putShort((short) Math.max(1, Math.round(qw / l * 32767)));
      for (int j = 0; j < 3; j++) col.put((byte) Math.round(255 * Math.pow((a.get(o + 16 + j) & 255) / 255.0, 2.2)));
      col.put((byte) 255);
      int k = a.get(o + 20) & 255;
      kind[i] = (byte) (k == GLASS || k < 1 && (a.get(o + 21) & 255) < 128 ? GLASS : Math.min(k, PAINT));
    }
    int o = v0 + nv * 24, total = 0;
    int[][] by = new int[KINDS][];
    int[] n = new int[KINDS];
    for (int pass = 0; pass < 2; pass++) {
      int at = o;
      for (int c = 0; c < nc; c++) {
        int base = a.getInt(at), cnt = a.getInt(at + 8);
        at += 12;
        for (int i = 0; i + 2 < cnt; i += 3) {
          int i0 = base + (a.getShort(at + i * 2) & 0xFFFF), k = kind[i0];
          if (pass == 1) {
            by[k][n[k]] = i0;
            by[k][n[k] + 1] = base + (a.getShort(at + i * 2 + 2) & 0xFFFF);
            by[k][n[k] + 2] = base + (a.getShort(at + i * 2 + 4) & 0xFFFF);
            outward(a, v0, by[k], n[k]);
          }
          n[k] += 3;
        }
        at += cnt * 2;
        at += (4 - at % 4) % 4;
      }
      if (pass == 0) for (int k = 0; k < KINDS; k++) { by[k] = new int[n[k]]; total += n[k]; n[k] = 0; }
    }
    ByteBuffer idx = direct(total * 2);
    Mesh r = new Mesh();
    int parts = 0, p = 0, start = 0;
    for (int[] q : by) if (q.length > 0) parts++;
    r.kind = new int[parts]; r.from = new int[parts]; r.count = new int[parts];
    for (int k = 0; k < KINDS; k++) {
      if (by[k].length == 0) continue;
      for (int i : by[k]) idx.putShort((short) i);
      r.kind[p] = k; r.from[p] = start; r.count[p++] = by[k].length;
      start += by[k].length;
    }
    for (ByteBuffer b : new ByteBuffer[]{pos, tan, col, idx}) b.rewind();
    r.vb = new VertexBuffer.Builder().vertexCount(nv).bufferCount(3)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 12)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 1, VertexBuffer.AttributeType.SHORT4, 0, 8).normalized(VertexBuffer.VertexAttribute.TANGENTS)
        .attribute(VertexBuffer.VertexAttribute.COLOR, 2, VertexBuffer.AttributeType.UBYTE4, 0, 4).normalized(VertexBuffer.VertexAttribute.COLOR)
        // 기본 재질이 무늬 좌표를 요구한다. 무늬는 안 쓰므로 아무 값이나 가리킨다
        .attribute(VertexBuffer.VertexAttribute.UV0, 2, VertexBuffer.AttributeType.UBYTE2, 0, 4).normalized(VertexBuffer.VertexAttribute.UV0)
        .attribute(VertexBuffer.VertexAttribute.UV1, 2, VertexBuffer.AttributeType.UBYTE2, 0, 4).normalized(VertexBuffer.VertexAttribute.UV1)
        .build(engine);
    r.vb.setBufferAt(engine, 0, pos);
    r.vb.setBufferAt(engine, 1, tan);
    r.vb.setBufferAt(engine, 2, col);
    r.ib = new IndexBuffer.Builder().indexCount(total).bufferType(IndexBuffer.Builder.IndexType.USHORT).build(engine);
    r.ib.setBuffer(engine, idx);
    r.box = new Box((lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2, (hi[0] - lo[0]) / 2, (hi[1] - lo[1]) / 2, (hi[2] - lo[2]) / 2);
    return r;
  }

  /** 모형의 면은 감은 방향이 섞여 있다. 법선 쪽이 앞면이 되게 맞춘다(뒷면을 건너뛸 수 있고 빛이 뒤집히지 않는다). */
  private static void outward(ByteBuffer a, int v0, int[] t, int i) {
    float[] p = new float[9], n = new float[3];
    for (int j = 0; j < 3; j++) for (int c = 0; c < 3; c++) {
      p[j * 3 + c] = a.getFloat(v0 + t[i + j] * 24 + c * 4);
      n[c] += a.get(v0 + t[i + j] * 24 + 12 + c);
    }
    float ax = p[3] - p[0], ay = p[4] - p[1], az = p[5] - p[2], bx = p[6] - p[0], by = p[7] - p[1], bz = p[8] - p[2];
    if ((ay * bz - az * by) * n[0] + (az * bx - ax * bz) * n[1] + (ax * by - ay * bx) * n[2] >= 0) return;
    int k = t[i + 1];
    t[i + 1] = t[i + 2];
    t[i + 2] = k;
  }

  private static ByteBuffer direct(int n) { return ByteBuffer.allocateDirect(n).order(ByteOrder.nativeOrder()); }

  private MaterialInstance material(int kind) {
    MaterialProvider.MaterialKey k = new MaterialProvider.MaterialKey();
    k.hasVertexColors = kind == PLAIN || kind == METAL;
    k.hasClearCoat = kind == PAINT || kind == TAIL;
    MaterialInstance i = provider.createMaterialInstance(k, new int[8], "car" + kind, null);
    if (i == null) throw new IllegalStateException("no material " + kind);
    float metal = kind == METAL ? 1f : (kind == PAINT ? 0.15f : 0f);
    float rough = new float[]{0.65f, 0.06f, 0.15f, 0.25f, 0.92f, 0.28f, 0.42f}[kind];
    set(i, "metallicFactor", metal);
    set(i, "roughnessFactor", rough);
    if (k.hasClearCoat) { set(i, "clearCoatFactor", 1f); set(i, "clearCoatRoughnessFactor", 0.06f); }
    float[] b = new float[][]{{1f, 1f, 1f}, {0.012f, 0.013f, 0.015f}, {0.75f, 0.75f, 0.75f}, {0.32f, 0.010f, 0.012f}, {0.018f, 0.018f, 0.019f}, {1f, 1f, 1f}, {0.6f, 0.6f, 0.62f}}[kind];
    i.setParameter("baseColorFactor", b[0], b[1], b[2], 1f);
    if (i.getMaterial().hasParameter("emissiveFactor")) i.setParameter("emissiveFactor", 0f, 0f, 0f);
    set(i, "emissiveStrength", 1f);
    for (Material.ParameterInfo p : i.getMaterial().getParameters()) {   // 안 쓰는 무늬 자리
      if (p.isSampler) i.setParameter(p.name, blank, new TextureSampler());
    }
    return i;
  }

  private static void set(MaterialInstance i, String name, float v) { if (i.getMaterial().hasParameter(name)) i.setParameter(name, v); }

  private Body body(String shape) {
    List<Body> l = bodies.get(shape);
    if (l == null) { l = new ArrayList<>(); bodies.put(shape, l); }
    for (Body b : l) if (!b.used) return b;
    Mesh g = meshes.get(shape);
    Body b = new Body();
    b.entity = EntityManager.get().create();
    b.mats = new MaterialInstance[g.kind.length];
    RenderableManager.Builder rb = new RenderableManager.Builder(g.kind.length).boundingBox(g.box).castShadows(false).receiveShadows(false);
    for (int i = 0; i < g.kind.length; i++) {
      b.mats[i] = material(g.kind[i]);
      rb.geometry(i, RenderableManager.PrimitiveType.TRIANGLES, g.vb, g.ib, g.from[i], g.count[i]).material(i, b.mats[i]);
    }
    rb.build(engine, b.entity);
    l.add(b);
    return b;
  }

  // ---- 매 장면 ----

  /** 카메라와 빛. skyT, skyH 는 하늘 위·지평선, sun 은 햇빛(밤에는 가로등), dir 은 해 쪽, floor 는 노면 밝기(모두 Scene3D 의 선형 값), night 는 내 차 전조등. */
  void begin(float[] proj, float[] viewM, float[] skyT, float[] skyH, float[] sun, float[] dir, float floor, float night) {
    try {
      aim(proj, viewM);
      light(skyT, skyH, sun, dir, floor, night);
    } catch (Throwable e) { fail(e); }
    for (List<Body> l : bodies.values()) for (Body b : l) b.used = false;
    drawn = 0;
  }

  /** 그리다 문제가 생기면 다음 장면부터 예전 그리기로 돌아간다(화면이 죽지 않게). */
  private void fail(Throwable e) {
    Log.w("id4bev", "filament off: " + Log.getStackTraceString(e));
    broken = true;
  }

  private void aim(float[] proj, float[] viewM) {
    double[] p = new double[16];
    for (int i = 0; i < 16; i++) p[i] = proj[i];
    // 우리 투영의 앞·뒤 거리
    double near = p[14] / (p[10] - 1), far = p[14] / (p[10] + 1);
    camera.setCustomProjection(p, near, far);
    Matrix.invertM(m, 0, viewM, 0);
    camera.setModelMatrix(m);
  }

  /** 차 한 대: x, y 는 중심, yaw 는 왼쪽 +, paint 는 선형 도장색, lights 는 켜진 등화(밤). */
  void put(String shape, float x, float y, float yaw, float[] paint, float brake, float lights) {
    if (broken || !meshes.containsKey(shape)) return;
    try { place(shape, x, y, yaw, paint, brake, lights); } catch (Throwable e) { fail(e); }
  }

  private void place(String shape, float x, float y, float yaw, float[] paint, float brake, float lights) {
    Body b = body(shape);
    b.used = true;
    drawn++;
    Matrix.setIdentityM(m, 0);
    Matrix.translateM(m, 0, x, y, 0f);
    Matrix.rotateM(m, 0, (float) Math.toDegrees(yaw), 0, 0, 1);
    TransformManager tm = engine.getTransformManager();
    tm.setTransform(tm.getInstance(b.entity), m);
    int[] kinds = meshes.get(shape).kind;
    for (int i = 0; i < kinds.length; i++) {
      MaterialInstance mi = b.mats[i];
      switch (kinds[i]) {
        case PAINT: mi.setParameter("baseColorFactor", paint[0], paint[1], paint[2], 1f); break;
        case TAIL: { float e = 0.02f + 0.30f * lights + 1.1f * brake; mi.setParameter("emissiveFactor", e, e * 0.04f, e * 0.05f); break; }
        case HEAD: { float e = 2.6f * lights; mi.setParameter("emissiveFactor", e, e, e * 0.96f); break; }
        default:
      }
    }
    if (!b.shown) { scene.addEntity(b.entity); b.shown = true; }
  }

  /** 그리기를 맡기고 바로 돌아온다. 그릴 차가 없으면 false. */
  boolean render() {
    for (List<Body> l : bodies.values()) for (Body b : l) if (!b.used && b.shown) { scene.remove(b.entity); b.shown = false; }
    if (drawn == 0 || broken) return false;
    try {
      renderer.renderStandaloneView(view);
      fence = engine.createFence();
      engine.flush();
      return true;
    } catch (Throwable e) { fail(e); return false; }
  }

  /** 다 그려질 때까지 기다린다. */
  void await() {
    if (fence == null) return;
    long t = System.nanoTime();
    Fence.waitAndDestroy(fence, Fence.Mode.FLUSH);
    fence = null;
    waited += System.nanoTime() - t;
    if (++waits == 300) {
      Log.i("id4bev", String.format(java.util.Locale.US, "filament: %d cars, waited %.1f ms a frame", drawn, waited / 300e6));
      waited = 0;
      waits = 0;
    }
  }

  // ---- 빛 ----

  private void light(float[] skyT, float[] skyH, float[] sun, float[] dir, float floor, float night) {
    float[] now = {skyT[0], skyT[1], skyT[2], skyH[0], skyH[1], skyH[2], sun[0], sun[1], sun[2], floor};
    float change = 0f;
    for (int i = 0; i < now.length; i++) change = Math.max(change, Math.abs(now[i] - lit[i]) / (Math.abs(lit[i]) + 0.01f));
    if (ibl != null && change < 0.04f) return;
    System.arraycopy(now, 0, lit, 0, now.length);
    LightManager lm = engine.getLightManager();
    int s = lm.getInstance(sunEntity);
    float top = Math.max(sun[0], Math.max(sun[1], sun[2]));
    lm.setColor(s, sun[0] / top, sun[1] / top, sun[2] / top);
    lm.setIntensity(s, top * (float) Math.PI);
    lm.setDirection(s, -dir[0], -dir[1], -dir[2]);

    if (ibl != null) { scene.setIndirectLight(null); engine.destroyIndirectLight(ibl); engine.destroyTexture(sky); }
    sky = new Texture.Builder().width(CUBE).height(CUBE).levels(LEVELS).sampler(Texture.Sampler.SAMPLER_CUBEMAP).format(Texture.InternalFormat.R11F_G11F_B10F)
        .usage(Texture.Usage.SAMPLEABLE | Texture.Usage.UPLOADABLE).build(engine);
    Env e = new Env(now, dir);
    float[] d = new float[3], c = new float[3], sh = new float[27];
    double area = 0;
    for (int lv = 0; lv < LEVELS; lv++) {
      int n = CUBE >> lv;
      ByteBuffer px = direct(n * n * 6 * 12);
      float lod = lv / (float) (LEVELS - 1), rough = (float) (1 - Math.sqrt(1 - lod));   // Filament 의 단계 ↔ 거칠기
      for (int f = 0; f < 6; f++) for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
        float u = 2 * (x + 0.5f) / n - 1, v = 2 * (y + 0.5f) / n - 1;
        face(f, u, v, d);
        e.blurred(d, rough, c);
        px.putFloat(c[0]).putFloat(c[1]).putFloat(c[2]);
        if (lv == 2) {   // 퍼진 빛(구면 조화 3단계)은 작은 단계 하나로 넉넉하다
          double w = Math.pow(1 + u * u + v * v, -1.5);
          area += w;
          float[] b = {0.282095f, 0.488603f * d[1], 0.488603f * d[2], 0.488603f * d[0], 1.092548f * d[0] * d[1], 1.092548f * d[1] * d[2],
              0.315392f * (3 * d[2] * d[2] - 1), 1.092548f * d[0] * d[2], 0.546274f * (d[0] * d[0] - d[1] * d[1])};
          for (int i = 0; i < 9; i++) for (int j = 0; j < 3; j++) sh[i * 3 + j] += (float) (c[j] * b[i] * w);
        }
      }
      px.rewind();
      sky.setImage(engine, lv, 0, 0, 0, n, n, 6, new Texture.PixelBufferDescriptor(px, Texture.Format.RGB, Texture.Type.FLOAT));
    }
    for (int i = 0; i < sh.length; i++) sh[i] *= (float) (4 * Math.PI / area);
    ibl = new IndirectLight.Builder().reflections(sky).radiance(3, sh).intensity(1f).build(engine);
    scene.setIndirectLight(ibl);

    if (night > 0.05f == (headEntity == 0)) {   // 내 차 전조등: 밤에만
      if (headEntity == 0) {
        headEntity = EntityManager.get().create();
        new LightManager.Builder(LightManager.Type.FOCUSED_SPOT).color(1f, 0.95f, 0.86f).intensityCandela(160f).position(1.4f, 0f, 0.75f).direction(1f, 0f, -0.02f)
            .falloff(70f).spotLightCone(0.12f, 0.55f).build(engine, headEntity);
        scene.addEntity(headEntity);
      } else {
        scene.remove(headEntity);
        engine.destroyEntity(headEntity);
        EntityManager.get().destroy(headEntity);
        headEntity = 0;
      }
    }
  }

  /** 큐브맵 면 f 의 (u, v) 방향(GL 규약). */
  private static void face(int f, float u, float v, float[] d) {
    switch (f) {
      case 0: d[0] = 1; d[1] = -v; d[2] = -u; break;
      case 1: d[0] = -1; d[1] = -v; d[2] = u; break;
      case 2: d[0] = u; d[1] = 1; d[2] = v; break;
      case 3: d[0] = u; d[1] = -1; d[2] = -v; break;
      case 4: d[0] = u; d[1] = -v; d[2] = 1; break;
      default: d[0] = -u; d[1] = -v; d[2] = -1;
    }
    float l = (float) Math.sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]);
    d[0] /= l; d[1] /= l; d[2] /= l;
  }

  /** 차에 비치는 둘레: 하늘, 지평선의 어두운 띠(건물·나무 자리), 노면, 해 둘레의 밝은 자리, 도장에 맺히는 조명 띠. */
  private static final class Env {
    final float[] s, dir;
    Env(float[] s, float[] dir) { this.s = s; this.dir = dir; }

    private void at(float x, float y, float z, float[] c) {
      float t = (float) Math.pow(Math.max(0f, z), 0.6), up = smooth(0.02f, 0.10f, z), band = 1f - 0.45f * smooth(0.22f, 0.04f, z);
      float g = Math.max(0f, x * dir[0] + y * dir[1] + z * dir[2]), halo = 0.35f * (float) Math.pow(g, 12) + 2.2f * (float) Math.pow(g, 180);
      // 내 차 도장과 같은 조명 띠(Scene3D box): 머리 위 긴 조명과 양옆 조명. 빛은 해·가로등 색이고, 하늘이 어두운 밤에 더 두드러진다
      float ay = Math.abs(y), top = smooth(0.25f, 0.70f, z) / (1f + 60f * ay * ay), side = 0.7f * smooth(0.05f, 0.45f, z) / (1f + 250f * (ay - 0.55f) * (ay - 0.55f));
      halo += (0.45f - 0.27f * Math.min(1f, s[9] / 0.17f)) * (top + side);   // 낮 0.18, 밤 0.40
      for (int i = 0; i < 3; i++) {
        float sky = (s[3 + i] + (s[i] - s[3 + i]) * t) * band + s[6 + i] * halo, road = s[9] * 0.62f;
        c[i] = road + (sky - road) * up;
      }
    }

    private static float smooth(float a, float b, float v) { float t = Math.max(0f, Math.min(1f, (v - a) / (b - a))); return t * t * (3 - 2 * t); }

    private final float[] t1 = new float[3];

    /** 거칠기만큼 둘레를 모아 본 값(GGX, 몇 방향만). */
    void blurred(float[] d, float rough, float[] c) {
      if (rough < 0.02f) { at(d[0], d[1], d[2], c); return; }
      float a = rough * rough, w = 0f, r = 0f, g = 0f, b = 0f;
      float ax = Math.abs(d[2]) < 0.9f ? 0f : 1f, az = 1f - ax;                 // 접선 두 개
      float ux = d[1] * az, uy = d[2] * ax - d[0] * az, uz = -d[1] * ax, l = (float) Math.sqrt(ux * ux + uy * uy + uz * uz);
      ux /= l; uy /= l; uz /= l;
      float vx = d[1] * uz - d[2] * uy, vy = d[2] * ux - d[0] * uz, vz = d[0] * uy - d[1] * ux;
      for (int i = 0; i < 24; i++) {
        float e = (i + 0.5f) / 24, ct = (float) Math.sqrt((1 - e) / (1 + (a * a - 1) * e)), st = (float) Math.sqrt(1 - ct * ct), ph = i * 2.39996f;
        float hx = st * (float) Math.cos(ph), hy = st * (float) Math.sin(ph), nl = 2 * ct * ct - 1;
        if (nl <= 0) continue;
        float lx = 2 * ct * hx, ly = 2 * ct * hy;
        at(ux * lx + vx * ly + d[0] * nl, uy * lx + vy * ly + d[1] * nl, uz * lx + vz * ly + d[2] * nl, t1);
        r += t1[0] * nl; g += t1[1] * nl; b += t1[2] * nl; w += nl;
      }
      c[0] = r / w; c[1] = g / w; c[2] = b / w;
    }
  }

  // ---- 닫기 ----

  private void dropTarget() {
    await();
    if (target != null) {
      view.setRenderTarget(null);
      engine.destroyRenderTarget(target);
      engine.destroyTexture(color);
      engine.destroyTexture(depth);
      engine.flushAndWait();
      GLES30.glDeleteTextures(1, new int[]{colorTex}, 0);
      colorTex = 0;
    }
    target = null;
  }

  /** 화면이 물러날 때와 GL 컨텍스트가 새로 생길 때(GL 스레드). 쓰던 것부터 치우고 재질, 엔진 순으로 닫는다(거꾸로면 Filament 가 앱을 죽인다). */
  void close() {
    if (engine != null) {
      try {
        await();
        for (List<Body> l : bodies.values()) for (Body b : l) {
          engine.destroyEntity(b.entity);
          EntityManager.get().destroy(b.entity);
          for (MaterialInstance i : b.mats) if (i != null) engine.destroyMaterialInstance(i);
        }
        if (provider != null) { provider.destroyMaterials(); provider.destroy(); }
      } catch (Throwable e) { Log.w("id4bev", "filament close: " + e); }
      try { engine.destroy(); } catch (Throwable e) { Log.w("id4bev", "filament close: " + e); }
      for (int i : new int[]{cameraEntity, sunEntity, headEntity}) if (i != 0) EntityManager.get().destroy(i);
      if (EGL14.eglGetCurrentContext() != EGL14.EGL_NO_CONTEXT && colorTex != 0 && owner == EGL14.eglGetCurrentContext().getNativeHandle()) GLES30.glDeleteTextures(1, new int[]{colorTex}, 0);
    }
    provider = null;
    fence = null;
    colorTex = cameraEntity = sunEntity = 0;
    engine = null;
    target = null;
    ibl = null;
    headEntity = 0;
    meshes.clear();
    bodies.clear();
  }
}
