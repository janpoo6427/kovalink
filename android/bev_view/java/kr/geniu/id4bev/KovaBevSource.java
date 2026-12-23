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
  private final KovaBevAddon addon;
  private final Frame empty = new Frame();
  private volatile Guide.Tbt guide;
  private boolean on, seen, recognize = true;

  private KovaBevSource(Context c) {
    udp = new UdpSource(c, true);
    udp.setOn(false);
    addon = addon(c, udp);
  }

  private static KovaBevAddon addon(Context c, UdpSource udp) {
    try {
      return (KovaBevAddon) Class.forName("kr.geniu.id4bev.KovaBevVision")
          .getDeclaredConstructor(Context.class, UdpSource.class).newInstance(c, udp);
    } catch (ClassNotFoundException e) {
      return null;
    } catch (ReflectiveOperationException e) {
      Log.w("id4bev", "addon: " + e);
      return null;
    }
  }

  /** 이 앱에 카메라 영상 인식이 들어 있는가. */
  boolean canRecognize() { return addon != null; }

  /** KovaLink 가 게이트웨이에서 받은 내비 안내. 안내가 없으면 null. */
  void setGuide(Guide.Tbt t) { guide = t; }

  /** 앱이 앞에 있고 버드아이뷰를 쓰는가: 콤마 데이터를 받는다. */
  synchronized void setOn(boolean v) { on = v; apply(); }

  /** 버드아이뷰가 화면에 보이는가: 그때만 카메라 영상을 받아 알아본다. */
  synchronized void setSeen(boolean v) { seen = v; apply(); }

  synchronized void setRecognize(boolean v) { recognize = v; apply(); }

  private void apply() {
    udp.setOn(on);
    if (addon != null) addon.setShown(on && seen && recognize);
  }

  boolean live() {
    long s = udp.silenceMs(SystemClock.uptimeMillis());
    return s >= 0 && s < 1500;
  }

  String visionStatus() { return addon == null ? "" : addon.status(SystemClock.uptimeMillis()); }

  Frame latest() { return udp.current(SystemClock.uptimeMillis()); }

  @Override public Frame current(long nowMs) {
    Frame f = udp.current(nowMs);
    if (f == null && udp.everReceived()) f = empty;   // 끊기면 차·차선이 서서히 사라지게
    return withGuide(f, nowMs);
  }

  @Override public Frame currentFor(long nowMs, long id) { return withGuide(udp.byId(id), nowMs); }

  @Override public Surround.Overlay visionOverlay(long nowMs) { return addon == null ? null : addon.overlay(nowMs); }

  private Frame withGuide(Frame f, long nowMs) {
    if (f == null) return null;
    Guide.Tbt own = addon == null ? null : addon.guide(nowMs);
    f.tbt = own != null ? own : guide;
    f.navPhone = own != null ? own.nav : null;   // 제한속도·단속은 콤마가 보낸 것을 먼저 쓴다
    return f;
  }

  @Override public boolean healthy() { return live(); }

  @Override public String status() {
    long now = SystemClock.uptimeMillis(), s = udp.silenceMs(now);
    if (s < 0) return "콤마 연결 대기 중";
    if (s >= 1500) return String.format(Locale.US, "콤마 연결 끊김 %d초", s / 1000);
    String v = visionStatus();
    return udp.status() + (v.isEmpty() ? "" : " · " + v);
  }
}
