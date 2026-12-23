package kr.geniu.id4bev;

import android.content.Context;
import android.net.wifi.WifiManager;
import android.os.SystemClock;
import android.util.Log;

import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.zip.Inflater;

/**
 * 콤마 실시간 수신. 콤마(navdy_hud 안의 bev_udp)가 modelV2 마다(20Hz) UDP 5770 으로
 * "B1" + zlib(JSON 한 줄)을 보낸다. JSON 은 리플레이 파일 한 줄과 같은 형식(README).
 *
 * 콤마는 Wi-Fi 기본 게이트웨이로 보내므로 폰이 핫스팟이면 따로 설정할 것이 없다.
 * 폰과 콤마가 같은 공유기에 붙은 경우를 위해 2초마다 "ID4BEV-HELLO" 를 브로드캐스트·게이트웨이로 보내고,
 * 콤마는 그 주소로도 보낸다.
 */
final class UdpSource implements FrameSource {
  static final int PORT = 5770;
  private static final byte[] HELLO = "ID4BEV-HELLO".getBytes();
  private static final long FRESH_MS = 1500;

  private final Context ctx;
  private volatile Frame latest;
  private volatile long latestMs = -1;
  /** 최근 2초 프레임(리얼리티뷰가 영상 프레임 번호로 찾는다). recent 를 잠그고 쓴다. */
  private final java.util.ArrayDeque<Frame> recent = new java.util.ArrayDeque<>();
  private volatile long latestId = -1;
  private volatile String peer = "";
  private volatile String error = "";

  /**
   * 이 폰에서 5770 을 이미 BEV 앱이 쓸 수 있을 때(KovaLink 안): 아무 포트로 인사하고 거기로 받는다. 보낸 포트로 답하지 않는
   * 예전 콤마면 SWITCH_MS 뒤 5770 으로 바꿔 본다.
   */
  private final boolean own;
  private static final long SWITCH_MS = 5000;
  private volatile boolean on = false;
  private volatile String expectedPeer = "";
  private volatile DatagramSocket socket;
  private volatile long generation;

  UdpSource(Context c) { this(c, false); }

  UdpSource(Context c, boolean own) {
    ctx = c.getApplicationContext();
    this.own = own;
    Thread th = new Thread(new Runnable() { @Override public void run() { loop(); } }, "udp-recv");
    th.setDaemon(true);
    th.start();
  }

  /** 끄면 소켓을 닫는다(앱이 안 보이는 동안 BEV 앱이 5770 을 온전히 쓰게). */
  synchronized void setOn(boolean v) {
    if (on == v) return;
    on = v;
    if (!v) reset();
  }

  synchronized void setPeer(String value) {
    String valid = PeerPolicy.valid(value) ? value : "";
    if (expectedPeer.equals(valid)) return;
    expectedPeer = valid;
    reset();
  }

  private void reset() {
    generation++;
    latest = null; latestMs = -1; latestId = -1; peer = ""; error = "";
    Frame.laneLeadsSeen = false;
    synchronized (recent) { recent.clear(); }
    DatagramSocket s = socket;
    if (s != null) s.close();
  }

  String error() { return error; }

  private void loop() {
    byte[] buf = new byte[65536];
    byte[] out = new byte[1 << 16];
    Inflater inf = new Inflater();
    int port = own ? 0 : PORT;
    while (true) {
      while (!on || expectedPeer.isEmpty()) SystemClock.sleep(200);
      final long epoch;
      final String selected;
      synchronized (this) { epoch = generation; selected = expectedPeer; }
      try (DatagramSocket s = new DatagramSocket(null)) {
        s.setReuseAddress(true);
        socket = s;
        s.bind(new InetSocketAddress(port));
        s.setSoTimeout(500);
        error = "";
        long nextHello = 0, opened = SystemClock.uptimeMillis();
        while (on && epoch == generation && selected.equals(expectedPeer)) {
          long now = SystemClock.uptimeMillis();
          if (own && now - Math.max(opened, latestMs) > SWITCH_MS) { port = port == 0 ? PORT : 0; break; }
          if (now >= nextHello) { hello(s, selected); nextHello = now + 2000; }
          DatagramPacket p = new DatagramPacket(buf, buf.length);
          try { s.receive(p); } catch (java.net.SocketTimeoutException e) { continue; }
          if (!PeerPolicy.accepts(selected, p.getAddress().getHostAddress())) continue;
          int n = p.getLength();
          if (n < 3 || buf[0] != 'B' || buf[1] != '1') { error = "호환되지 않는 UDP 데이터"; continue; }
          int len;
          try { len = BevPacket.inflate(inf, buf, n, out); }
          catch (Exception malformed) { error = "호환되지 않는 B1 데이터"; continue; }
          Frame f;
          try {
            String json = new String(out, 0, len, "UTF-8");
            org.json.JSONObject payload = new org.json.JSONObject(json);
            if (payload.optJSONObject("ego") == null) throw new IllegalArgumentException("missing ego");
            f = Frame.parse(json);
          } catch (Exception e) { error = "호환되지 않는 B1 데이터"; continue; }
          synchronized (this) {
          if (!on || epoch != generation || !selected.equals(expectedPeer)) continue;
          error = "";
          long got = SystemClock.uptimeMillis();
          latest = f;
          latestMs = got;
          if (f.id >= 0) {
            synchronized (recent) {
              if (f.id < latestId) recent.clear();   // 콤마가 다시 시작해 번호가 처음부터
              recent.addLast(f);
              if (recent.size() > 40) recent.removeFirst();
            }
          }
          latestId = f.id;
          peer = p.getAddress().getHostAddress();
          }
        }
      } catch (Exception e) {
        if (!on || epoch != generation) continue;
        error = e.getClass().getSimpleName();
        Log.w("id4bev", "udp: " + e);
        try { Thread.sleep(2000); } catch (InterruptedException ie) { return; }
      }
    }
  }

  // Unicast only to the currently verified link address. No broadcast,
  // default gateway discovery, DNS resolution or unsolicited peers.
  private void hello(DatagramSocket s, String selected) {
    try {
      InetAddress a = InetAddress.getByName(selected);
      s.send(new DatagramPacket(HELLO, HELLO.length, a, PORT));
    } catch (Exception ignored) { }
  }

  /** 1.5초 안에 받은 프레임, 없으면 null. */
  @Override public Frame current(long nowMs) {
    return on && !expectedPeer.isEmpty() && latestMs >= 0 && nowMs - latestMs < FRESH_MS ? latest : null;
  }

  /** 마지막 프레임의 카메라 번호, 모르면 -1. */
  long latestId() { return latestId; }

  /** 카메라 프레임 번호 id 의 모델 출력. 없으면(UDP 유실) 1초 안의 바로 앞 것, 그것도 없으면 null. */
  Frame byId(long id) {
    synchronized (recent) {
      java.util.Iterator<Frame> it = recent.descendingIterator();
      while (it.hasNext()) {
        Frame f = it.next();
        if (f.id <= id) return id - f.id <= 20 ? f : null;
      }
    }
    return null;
  }

  /** 번호가 after 보다 크고 upto 이하인 최근 프레임들, 오래된 것부터. */
  List<Frame> after(long after, long upto) {
    List<Frame> out = new ArrayList<>();
    synchronized (recent) { for (Frame f : recent) if (f.id > after && f.id <= upto) out.add(f); }
    return out;
  }

  boolean everReceived() { return latestMs >= 0; }

  long silenceMs(long nowMs) { return latestMs < 0 ? -1 : Math.max(0, nowMs - latestMs); }

  String peer() { return peer; }

  /** 폰의 IPv4 주소들(핫스팟 포함). 연결 대기 화면에 보여 준다. */
  static String localAddresses() {
    StringBuilder sb = new StringBuilder();
    try {
      for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
        if (!ni.isUp() || ni.isLoopback()) continue;
        for (InetAddress a : Collections.list(ni.getInetAddresses())) {
          if (!(a instanceof Inet4Address)) continue;
          String ip = a.getHostAddress();
          if (!(ip.startsWith("192.168.") || ip.startsWith("10.") || ip.startsWith("172."))) continue;
          if (ni.getName().startsWith("rmnet") || ni.getName().startsWith("ccmni")) continue;   // 휴대폰 데이터망
          if (sb.length() > 0) sb.append(", ");
          sb.append(ip);
        }
      }
    } catch (Exception ignored) { }
    return sb.toString();
  }

  @Override public String status() {
    return error.isEmpty() ? "실시간 · 콤마 " + peer : "실시간 수신 오류 " + error;
  }
}
