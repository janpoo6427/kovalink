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
    System.out.println("PASS production Frame+World: lane slots, valid-to-empty/missing geometry, bumper/camera offset, nullable navigation/card text, pedestrian carrier");
  }
}
