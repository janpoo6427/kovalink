package kr.geniu.id4bev;

import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;
import androidx.lifecycle.DefaultLifecycleObserver;
import androidx.lifecycle.Lifecycle;
import androidx.lifecycle.LifecycleOwner;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.embedding.engine.plugins.lifecycle.HiddenLifecycleReference;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMessageCodec;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;

/**
 * KovaLink(Flutter)의 버드아이뷰 입구. MainActivity 가 붙인다.
 * 화면: 뷰 종류 "kovalink/bev-view". 부르기: "kovalink/bev" isAvailable, canRecognize, setRecognize(bool), setGuide(map 또는 null).
 * 상태: "kovalink/bev/status", 듣는 동안만 콤마 데이터를 받는다. {live, peer, park, vision, error}
 */
public final class KovaBevPlugin implements FlutterPlugin, ActivityAware, DefaultLifecycleObserver {
  private static final long STATUS_MS = 500;

  private final Handler main = new Handler(Looper.getMainLooper());
  private final List<KovaBevView> views = new ArrayList<>();
  private KovaBevSource source;
  private MethodChannel calls;
  private EventChannel status;
  private EventChannel.EventSink sink;
  private Lifecycle lifecycle;
  private boolean front;

  @Override public void onAttachedToEngine(@NonNull FlutterPluginBinding b) {
    final Context app = b.getApplicationContext();
    calls = new MethodChannel(b.getBinaryMessenger(), "kovalink/bev");
    calls.setMethodCallHandler((call, result) -> {
      if ("isAvailable".equals(call.method)) result.success(Build.VERSION.SDK_INT >= 26);
      else if ("setGatewayPeer".equals(call.method)) { source(app).setGatewayPeer(call.arguments instanceof String ? (String) call.arguments : ""); result.success(null); }
      else if ("setFrame".equals(call.method)) {
        try { source(app).setFrame(call.arguments instanceof String ? (String) call.arguments : null); result.success(null); }
        catch (Exception e) { result.error("invalid_frame", "Invalid gateway BEV frame", null); }
      }
      else if ("setPeer".equals(call.method)) { source(app).setPeer(call.arguments instanceof String ? (String) call.arguments : ""); result.success(null); }
      else if ("setRecognize".equals(call.method)) { source(app).setRecognize(Boolean.TRUE.equals(call.arguments)); result.success(null); }
      else if ("canRecognize".equals(call.method)) result.success(source(app).canRecognize());
      else if ("setGuide".equals(call.method)) { source(app).setGuide(guide(call.arguments)); result.success(null); }
      else result.notImplemented();
    });
    status = new EventChannel(b.getBinaryMessenger(), "kovalink/bev/status");
    status.setStreamHandler(new EventChannel.StreamHandler() {
      @Override public void onListen(Object args, EventChannel.EventSink s) {
        sink = s;
        source(app);
        apply();
        main.removeCallbacks(tick);
        main.post(tick);
      }
      @Override public void onCancel(Object args) {
        sink = null;
        main.removeCallbacks(tick);
        apply();
      }
    });
    b.getPlatformViewRegistry().registerViewFactory("kovalink/bev-view", new PlatformViewFactory(StandardMessageCodec.INSTANCE) {
      @NonNull @Override public PlatformView create(Context c, int id, Object args) {
        KovaBevView v = new KovaBevView(c, source(app), KovaBevPlugin.this);
        views.add(v);
        v.run(front);
        apply();
        return v;
      }
    });
  }

  /** KovaLink 의 안내(lib/src/services/bev_feed.dart)를 그리는 쪽 형식으로. 안내가 없으면 null. */
  private static Guide.Tbt guide(Object args) {
    if (!(args instanceof Map)) return null;
    Map<?, ?> m = (Map<?, ?>) args;
    Guide.Tbt t = new Guide.Tbt();
    t.type = num(m, "type", -1);
    t.dist = num(m, "dist", 0);
    t.nextType = num(m, "nextType", -1);
    t.nextDist = num(m, "nextDist", 0);
    t.goDist = num(m, "goDist", 0);
    t.goTime = num(m, "goTime", 0);
    if (m.get("text") instanceof String) t.main = (String) m.get("text");
    if (m.get("road") instanceof String) t.road = (String) m.get("road");
    Object turn = m.get("lanes"), rec = m.get("lanesRec");
    if (turn instanceof int[] && rec instanceof int[] && ((int[]) turn).length == ((int[]) rec).length) {
      t.laneTurn = (int[]) turn;
      t.laneRec = new boolean[t.laneTurn.length];
      for (int i = 0; i < t.laneRec.length; i++) t.laneRec[i] = ((int[]) rec)[i] != 0;
    }
    return t;
  }

  private static int num(Map<?, ?> m, String key, int none) {
    Object v = m.get(key);
    return v instanceof Number ? ((Number) v).intValue() : none;
  }

  private KovaBevSource source(Context app) {
    if (source == null) source = KovaBevSource.shared(app);
    return source;
  }

  private void apply() {
    if (source == null) return;
    source.setOn(front && sink != null);
    source.setSeen(front && !views.isEmpty());
  }

  void closed(KovaBevView v) {
    views.remove(v);
    apply();
  }

  private final Runnable tick = new Runnable() {
    @Override public void run() {
      if (sink == null) return;
      sink.success(state());
      main.postDelayed(this, STATUS_MS);
    }
  };

  private Map<String, Object> state() {
    Map<String, Object> m = new HashMap<>();
    Frame f = source.latest();
    m.put("live", source.live());
    m.put("peer", source.peer());
    m.put("error", source.udp.error());
    m.put("park", f != null && "P".equals(f.gear));
    m.put("vision", source.visionStatus());
    return m;
  }

  // ---- 앱이 앞에 있는가 ----

  @Override public void onStart(@NonNull LifecycleOwner o) { front(true); }

  @Override public void onStop(@NonNull LifecycleOwner o) { front(false); }

  private void front(boolean v) {
    front = v;
    for (KovaBevView q : new ArrayList<>(views)) q.run(v);
    apply();
  }

  @Override public void onAttachedToActivity(@NonNull ActivityPluginBinding b) {
    lifecycle = ((HiddenLifecycleReference) b.getLifecycle()).getLifecycle();
    lifecycle.addObserver(this);   // 이미 시작했으면 onStart 를 바로 부른다
  }

  @Override public void onDetachedFromActivity() {
    if (lifecycle != null) lifecycle.removeObserver(this);
    lifecycle = null;
    front(false);
  }

  @Override public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding b) { onAttachedToActivity(b); }

  @Override public void onDetachedFromActivityForConfigChanges() { onDetachedFromActivity(); }

  @Override public void onDetachedFromEngine(@NonNull FlutterPluginBinding b) {
    front(false);
    if (source != null) { source.setOn(false); source.setPeer(""); source.setGatewayPeer(""); }
    for (KovaBevView v : new ArrayList<>(views)) v.dispose();
    if (lifecycle != null) lifecycle.removeObserver(this);
    lifecycle = null;
    calls.setMethodCallHandler(null);
    status.setStreamHandler(null);
    main.removeCallbacks(tick);
    sink = null;
    apply();
  }
}
