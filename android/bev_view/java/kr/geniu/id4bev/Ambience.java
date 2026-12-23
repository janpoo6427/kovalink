package kr.geniu.id4bev;

import android.content.Context;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationManager;
import android.util.Log;

import org.json.JSONObject;

import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Calendar;
import java.util.Locale;
import java.util.TimeZone;

/**
 * 시간대 밝기와 날씨.
 * - 밝기(daylight 0 밤 ~ 1 낮): 폰 시각·위치로 해의 고도를 계산해 -6°(시민 박명)~+10° 사이를 부드럽게.
 * - 날씨: Open-Meteo(키 없음)에서 10분마다 현재 WMO 날씨 코드. 위치는 소수 한 자리(약 10 km)로 뭉개 보낸다.
 * 위치 권한이 없거나 위치를 모르면 서울 좌표를 쓴다.
 * 시험: adb ... --es weather clear|clouds|rain|snow|fog --ef daylight 0~1
 */
final class Ambience {
  enum Weather { CLEAR, CLOUDS, RAIN, SNOW, FOG }

  private static final double SEOUL_LAT = 37.57, SEOUL_LON = 126.98;
  private final Context ctx;
  private volatile Weather weather = Weather.CLEAR;
  private volatile float cloudCover = 0f;   // 0~1
  private volatile float daylight = 0f;
  private final String forceWeather;
  private final float forceDaylight;
  private volatile double lat = SEOUL_LAT, lon = SEOUL_LON;

  Ambience(Context c, String forceWeather, float forceDaylight) {
    ctx = c.getApplicationContext();
    this.forceWeather = forceWeather;
    this.forceDaylight = forceDaylight;
    Thread th = new Thread(new Runnable() { @Override public void run() { loop(); } }, "ambience");
    th.setDaemon(true);
    th.start();
  }

  float daylight() { return forceDaylight >= 0 ? forceDaylight : daylight; }

  Weather weather() {
    if (forceWeather != null) {
      try { return Weather.valueOf(forceWeather.toUpperCase(Locale.US)); } catch (Exception ignored) { }
    }
    return weather;
  }

  float cloudCover() { return forceWeather != null ? (weather() == Weather.CLEAR ? 0f : 0.8f) : cloudCover; }

  private void loop() {
    long nextWeather = 0;
    while (true) {
      try {
        updateLocation();
        daylight = daylightAt(System.currentTimeMillis(), lat, lon);
        long now = System.currentTimeMillis();
        if (forceWeather == null && now >= nextWeather) {
          nextWeather = now + (fetchWeather() ? 10 * 60_000L : 60_000L);
        }
        Thread.sleep(30_000);
      } catch (InterruptedException e) {
        return;
      } catch (Exception e) {
        Log.w("id4bev", "ambience: " + e);
        try { Thread.sleep(30_000); } catch (InterruptedException ie) { return; }
      }
    }
  }

  @SuppressWarnings("MissingPermission")
  private void updateLocation() {
    if (ctx.checkSelfPermission(android.Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) return;
    try {
      LocationManager lm = (LocationManager) ctx.getSystemService(Context.LOCATION_SERVICE);
      Location best = null;
      for (String p : lm.getProviders(true)) {
        Location l = lm.getLastKnownLocation(p);
        if (l != null && (best == null || l.getTime() > best.getTime())) best = l;
      }
      if (best != null) { lat = best.getLatitude(); lon = best.getLongitude(); }
    } catch (Exception ignored) { }
  }

  private boolean fetchWeather() {
    HttpURLConnection c = null;
    try {
      // 위치는 소수 한 자리로(약 10 km) 뭉갠다
      String url = String.format(Locale.US,
          "https://api.open-meteo.com/v1/forecast?latitude=%.1f&longitude=%.1f&current=weather_code,cloud_cover", lat, lon);
      c = (HttpURLConnection) new URL(url).openConnection();
      c.setConnectTimeout(8000);
      c.setReadTimeout(8000);
      if (c.getResponseCode() != 200) return false;
      InputStream in = c.getInputStream();
      byte[] buf = new byte[16384];
      int n, len = 0;
      while ((n = in.read(buf, len, buf.length - len)) > 0 && len < buf.length) len += n;
      JSONObject cur = new JSONObject(new String(buf, 0, len, "UTF-8")).getJSONObject("current");
      weather = fromWmo(cur.optInt("weather_code", 0));
      cloudCover = (float) cur.optDouble("cloud_cover", 0) / 100f;
      return true;
    } catch (Exception e) {
      Log.w("id4bev", "weather: " + e);
      return false;
    } finally {
      if (c != null) c.disconnect();
    }
  }

  /** WMO 날씨 코드 → 화면 효과 종류. */
  static Weather fromWmo(int code) {
    if (code == 45 || code == 48) return Weather.FOG;
    if ((code >= 71 && code <= 77) || code == 85 || code == 86) return Weather.SNOW;
    if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82) || code >= 95) return Weather.RAIN;
    if (code >= 2) return Weather.CLOUDS;
    return Weather.CLEAR;
  }

  /** 해 고도(NOAA 근사)로 밤 0 ~ 낮 1. */
  static float daylightAt(long millis, double lat, double lon) {
    Calendar cal = Calendar.getInstance(TimeZone.getTimeZone("UTC"));
    cal.setTimeInMillis(millis);
    int doy = cal.get(Calendar.DAY_OF_YEAR);
    double hour = cal.get(Calendar.HOUR_OF_DAY) + cal.get(Calendar.MINUTE) / 60.0 + cal.get(Calendar.SECOND) / 3600.0;
    double g = 2 * Math.PI / 365.0 * (doy - 1 + (hour - 12) / 24.0);
    double decl = 0.006918 - 0.399912 * Math.cos(g) + 0.070257 * Math.sin(g) - 0.006758 * Math.cos(2 * g)
        + 0.000907 * Math.sin(2 * g) - 0.002697 * Math.cos(3 * g) + 0.00148 * Math.sin(3 * g);
    double eqt = 229.18 * (0.000075 + 0.001868 * Math.cos(g) - 0.032077 * Math.sin(g) - 0.014615 * Math.cos(2 * g)
        - 0.040849 * Math.sin(2 * g));
    double tst = hour * 60 + eqt + 4 * lon;               // 진태양시[분]
    double ha = Math.toRadians(tst / 4 - 180);
    double la = Math.toRadians(lat);
    double cosZ = Math.sin(la) * Math.sin(decl) + Math.cos(la) * Math.cos(decl) * Math.cos(ha);
    double elev = 90 - Math.toDegrees(Math.acos(Math.max(-1, Math.min(1, cosZ))));
    double t = Math.max(0, Math.min(1, (elev + 6) / 16.0));
    return (float) (t * t * (3 - 2 * t));
  }
}
