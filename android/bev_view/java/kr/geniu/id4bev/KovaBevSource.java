package kr.geniu.id4bev;

import android.content.Context;
import android.os.SystemClock;
import android.util.Log;

import java.util.Locale;

/**
 * KovaLink 안에서 쓰는 공급원: 콤마 실시간(UDP)과 KovaLink 가 게이트웨이에서 받은 내비 안내. 있으면 KovaBevAddon 을 더한다.
 * 화면이 안 보이면 소켓을 닫아, 같은 폰의 BEV 앱(상주 서비스)이 5770 을 온전히 쓰게 한다.
 */
final class KovaBevSource implements FrameSource {
  private static KovaBevSource shared;

  static synchronized KovaBevSource shared(Context c) {
    if (shared == null) shared = new KovaBevSource(c.getApplicationContext());
    return shared;
  }

  final UdpSource udp;
  private volatile Frame gatewayFrame;
  private volatile long gatewayMs = -1;
  private volatile String gatewayPeer = "";
  synchronized void setGatewayPeer(String peer) {
    udp.setOn(false); udp.setPeer("");
    gatewayPeer = peer == null ? "" : peer;
    gatewayFrame = null; gatewayMs = -1; guide = null;
  }
  synchronized void setFrame(String json) throws Exception {
    if (!on || gatewayPeer.isEmpty() || json == null) {
      gatewayFrame = null; gatewayMs = -1; guide = null; return;
    }
    Frame next = Frame.parse(json);
    if (!next.gatewayFrame) throw new IllegalArgumentException("gateway frame required");
    gatewayFrame = next;
    gatewayMs = SystemClock.uptimeMillis();
  }
  String peer() { return gatewayPeer; }
  private final KovaBevAddon addon;
  private volatile Guide.Tbt guide;
  private volatile boolean on;
  private boolean seen, recognize = false;

  private KovaBevSource(Context c) {
    udp = new UdpSource(c, true);
    udp.setOn(false);
    addon = addon(c, udp);
  }

  // This integration intentionally has no phone-camera recognition addon.
  private static KovaBevAddon addon(Context c, UdpSource udp) { return null; }

  synchronized void setPeer(String peer) {
    guide = null;
    udp.setPeer(peer);
  }

  /** 이 앱에 카메라 영상 인식이 들어 있는가. */
  boolean canRecognize() { return addon != null; }

  /** KovaLink 가 게이트웨이에서 받은 내비 안내. 안내가 없으면 null. */
  void setGuide(Guide.Tbt t) { guide = t; }

  /** 앱이 앞에 있고 버드아이뷰를 쓰는가: 콤마 데이터를 받는다. */
  synchronized void setOn(boolean v) { on = v; if (!v) { guide = null; gatewayFrame = null; gatewayMs = -1; } apply(); }

  /** 버드아이뷰가 화면에 보이는가: 그때만 카메라 영상을 받아 알아본다. */
  synchronized void setSeen(boolean v) { seen = v; apply(); }

  synchronized void setRecognize(boolean v) { recognize = v; apply(); }

  private void apply() {
    udp.setOn(false); // Native gateway bridge is the only active source.
    if (addon != null) addon.setShown(on && seen && recognize);
  }

  boolean live() {
    long age = SystemClock.uptimeMillis() - gatewayMs;
    return on && gatewayFrame != null && gatewayMs >= 0 && age >= 0 && age < 1500;
  }

  String visionStatus() { return addon == null ? "" : addon.status(SystemClock.uptimeMillis()); }

  Frame latest() { return live() ? gatewayFrame : null; }

  @Override public Frame current(long nowMs) {
    return withGuide(latest(), nowMs);
  }

  @Override public Frame currentFor(long nowMs, long id) { return current(nowMs); }

  @Override public Surround.Overlay visionOverlay(long nowMs) { return addon == null ? null : addon.overlay(nowMs); }

  private Frame withGuide(Frame f, long nowMs) {
    if (f == null) return null;
    Guide.Tbt own = addon == null ? null : addon.guide(nowMs);
    f.tbt = live() ? (own != null ? own : guide) : null;
    f.navPhone = own != null ? own.nav : null;   // 제한속도·단속은 콤마가 보낸 것을 먼저 쓴다
    return f;
  }

  @Override public boolean healthy() { return live(); }

  @Override public String status() {
    return live() ? "네이티브 BEV · 게이트웨이 " + gatewayPeer : "주행 데이터 대기 / 끊김";
  }
}
