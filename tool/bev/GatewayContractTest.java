package kr.geniu.id4bev;

/** Executes production Frame parser and World, not a Dart-only slot mock. */
public final class GatewayContractTest {
  static void check(boolean value) { if (!value) throw new AssertionError(); }
  static void close(float a, float b) { check(Math.abs(a-b)<0.001); }
  public static void main(String[] args) throws Exception {
    String line="{\"c\":1,\"p\":[[0,-1.8],[20,-1.8]]}";
    Frame f=Frame.parse("{\"gateway\":true,\"ego\":{\"spd\":3},\"lanes\":[{\"p\":[]},"+line+",null,"+line+"],\"edges\":[{\"s\":0.2,\"p\":[[0,4],[20,4]]}],\"path\":[[0,0],[20,0]],\"gatewayObjects\":[{\"x\":18,\"y\":2,\"lead\":true,\"kind\":3}]}");
    check(f.lanes.size()==4 && f.lanes.get(0)==null && f.lanes.get(2)==null);
    close(f.lanes.get(1).y[0],-1.8f); close(f.lanes.get(3).y[0],-1.8f);
    close(f.lead.x,19.52f); close(f.lead.x-Frame.RADAR_TO_CAMERA,18);
    close(f.path.x[0],0); // model geometry already camera-origin, no offset
    World w=new World(); w.update(f,0.05f);
    check(w.laneX[0]==null && w.laneX[1]!=null && w.laneX[2]==null && w.laneX[3]!=null);
    check(w.pathX!=null && w.edgeX[0]!=null);
    for(String payload:new String[]{"{\"gateway\":true,\"ego\":{},\"lanes\":[],\"edges\":[],\"path\":[]}","{\"gateway\":true,\"ego\":{}}"}) {
      w.update(f,0.05f);w.update(Frame.parse(payload),0.05f);
      check(w.pathX==null && w.pathY==null && w.edgeX[0]==null && w.edgeY[0]==null);
      for(int i=0;i<4;i++)check(w.laneX[i]==null && w.laneY[i]==null && w.laneConf[i]==0);
    }
    Frame n=Frame.parse("{\"gateway\":true,\"nav\":{\"gatewaySection\":{\"limitKph\":80,\"averageKph\":83.4,\"remainingM\":3000,\"elapsedS\":120,\"state\":\"cannotMeet\"},\"gatewaySignal\":{\"state\":\"yellow\",\"leftArrow\":true,\"remainingS\":null,\"distanceM\":0},\"gatewayAlerts\":[{\"kind\":\"speedCamera\",\"distanceM\":0},{\"kind\":\"sectionCamera\",\"limitKph\":80,\"distanceM\":300}]}}");
    GatewayNav nav=n.nav.gateway;
    check(nav.section.over()); check(nav.section.elapsed==120);check(n.nav.secTime==0);
    check(nav.section.detail().contains("83.4") && nav.section.detail().contains("3.0 km"));
    check(nav.signal.title().equals("황색 · 좌회전 화살표"));
    check(nav.signal.detail().contains("미수신초") && nav.signal.detail().contains("0 m"));
    check(nav.alerts.size()==2 && nav.alerts.get(0).limit==null);
    check(nav.alerts.get(0).title().contains("미수신"));
    check(nav.alerts.get(1).title().contains("구간단속"));
    Frame unknown=Frame.parse("{\"gateway\":true,\"nav\":{\"gatewaySection\":{\"limitKph\":80},\"gatewaySignal\":{\"state\":\"unknown\"}}}");
    check(unknown.nav.gateway.section.average==null);
    check(unknown.nav.gateway.section.detail().contains("미수신"));
    check(unknown.nav.gateway.signal.title().equals("신호 미확인"));
    Frame zero=Frame.parse("{\"gateway\":true,\"nav\":{\"gatewaySection\":{\"limitKph\":80,\"averageKph\":0,\"remainingM\":0},\"gatewaySignal\":{\"state\":\"red\",\"leftArrow\":true,\"remainingS\":0}}}");
    check(zero.nav.gateway.section.average==0 && zero.nav.gateway.section.remaining==0);
    check(zero.nav.gateway.signal.title().equals("적색 · 좌회전 화살표"));
    Frame pedestrian=Frame.parse("{\"gateway\":true,\"seen\":[{\"i\":9,\"k\":\"person\",\"x\":10,\"y\":-2}],\"ego\":{}}");
    check(pedestrian.vehicles.isEmpty() && pedestrian.seen.size()==1);
    check("person".equals(pedestrian.seen.get(0).kind));
    close(pedestrian.seen.get(0).x,11.52f);
    vehicleSignals();
    System.out.println("PASS production Frame+World: lane slots, valid-to-empty/missing geometry, bumper/camera offset, nullable navigation/card text, pedestrian carrier");
  }
  static Frame gateway(String ego) throws Exception {
    return Frame.parse("{\"gateway\":true,\"ego\":"+ego+"}");
  }
  static void vehicleSignals() throws Exception {
    for (String raw : new String[]{"null", "\"false\"", "[]", "{}"}) {
      Frame f=gateway("{\"lat\":"+raw+",\"lon\":"+raw+",\"acc\":"+raw+",\"gas\":"+raw+"}");
      unknownSignals(f);
    }
    for (String raw : new String[]{"0", "1", "-1", "\"true\""}) {
      Frame f=gateway("{\"lat\":"+raw+",\"lon\":"+raw+",\"gas\":"+raw+"}");
      check(!f.latActiveKnown && !f.longActiveKnown && !f.gasKnown);
    }
    // Real parser boundary: booleans, numeric strings, NaN/Infinity, overflow.
    for (String raw : new String[]{"true", "false", "\"0\"", "\"NaN\"", "\"Infinity\"", "NaN", "Infinity", "1e309", "1e40", "-1e40"}) {
      Frame f=gateway("{\"acc\":"+raw+"}");
      check(!f.accelKnown && Float.isNaN(f.accel));
      check(f.gatewayAccelerationText().contains("미수신"));
    }
    unknownSignals(gateway("{}"));
    unknownSignals(Frame.parse("{\"gateway\":true}"));
    Frame zero=gateway("{\"lat\":false,\"lon\":false,\"acc\":0,\"gas\":false}");
    check(zero.latActiveKnown && zero.longActiveKnown && zero.accelKnown && zero.gasKnown);
    check(!zero.latActive && !zero.longActive && !zero.gas); close(zero.accel,0);
    check(zero.gatewayControlText().equals("횡 꺼짐 · 종 꺼짐"));
    check(zero.gatewayAccelerationText().equals("차륜 가속 +0.0 m/s²"));
    check(zero.gatewayGasText().equals("가속페달 안 밟음"));
    Frame lateral=gateway("{\"eng\":0,\"lat\":true,\"lon\":false,\"acc\":-2.75,\"gas\":true}");
    check(!lateral.engaged && lateral.latActive && !lateral.longActive);
    check(lateral.accelKnown && lateral.gasKnown && lateral.gas); close(lateral.accel,-2.75f);
    check(lateral.gatewayAccelerationText().contains("-2.8"));
    check(lateral.gatewayGasText().equals("가속페달 밟음"));
    check(Float.isNaN(lateral.pedal) && !lateral.hasYaw && lateral.can==null);
    World w=new World(); w.update(lateral,0.05f);
    check(w.pathAlpha>0 && w.green>0 && w.rainbow==0);
    Frame noLong=gateway("{\"eng\":0,\"lat\":true}");
    check(noLong.latActiveKnown && !noLong.longActiveKnown);
    w.update(noLong,0.05f);check(w.pathAlpha>0 && w.green>0 && w.rainbow==0);
    check(noLong.gatewayControlText().equals("횡 켜짐 · 종 미수신"));
    Frame longitudinal=gateway("{\"eng\":1,\"lon\":true,\"aol\":1}");
    check(longitudinal.longActiveKnown && !longitudinal.latActiveKnown && !longitudinal.latActive);
    w.update(longitudinal,0.05f);
    check(w.pathAlpha==0 && w.green==0 && w.rainbow>0);
    check(longitudinal.gatewayControlText().equals("횡 미수신 · 종 켜짐"));
    Frame noGas=gateway("{\"lat\":true,\"lon\":true,\"acc\":1.25}");
    check(noGas.latActiveKnown && noGas.longActiveKnown && noGas.accelKnown && !noGas.gasKnown);
    Frame noAccel=gateway("{\"lat\":true,\"lon\":true,\"gas\":true}");
    check(noAccel.latActiveKnown && noAccel.longActiveKnown && noAccel.gasKnown && !noAccel.accelKnown);
    // Next-frame absence must clear active control immediately, not retain smoothing.
    w.update(noGas,0.05f);check(w.pathAlpha>0 && w.rainbow>0);
    Frame missing=gateway("{\"eng\":1}"); w.update(missing,0.05f);
    unknownSignals(w.last);check(w.pathAlpha==0 && w.green==0 && w.rainbow==0);
    // Do not add client-side D-only/vehicle eligibility gates.
    for (String gear:new String[]{"P","R","N","D","U"}) {
      Frame f=gateway("{\"gear\":\""+gear+"\",\"acc\":-1,\"gas\":true}");
      check(f.accelKnown && f.gasKnown && f.gas);close(f.accel,-1);
    }
    // Original non-gateway PR compatibility (integer/aol/eng fallback).
    Frame legacy=Frame.parse("{\"ego\":{\"eng\":1,\"lat\":0,\"acc\":-1,\"gas\":1}}");
    check(legacy.longActive && !legacy.latActive && legacy.gas);close(legacy.accel,-1);
    World old=new World();old.update(legacy,0.05f);check(old.pathAlpha>0 && old.rainbow>0);
    Frame aol=Frame.parse("{\"ego\":{\"eng\":0,\"aol\":1}}");
    check(aol.latActive && !aol.longActive);
    System.out.println("PASS production Frame+World: strict nullable control/motion, finite numbers, signed accel, zero/false, independent axes, next-frame clear, HUD text, legacy compatibility");
  }
  static void unknownSignals(Frame f) {
    check(!f.latActiveKnown && !f.longActiveKnown && !f.accelKnown && !f.gasKnown);
    check(!f.latActive && !f.longActive && !f.gas && Float.isNaN(f.accel));
    check(!f.lateralShown() && !f.longitudinalShown());
    check(f.gatewayControlText().equals("횡 미수신 · 종 미수신"));
    check(f.gatewayAccelerationText().equals("차륜 가속 미수신"));
    check(f.gatewayGasText().equals("가속페달 미수신"));
  }

}
