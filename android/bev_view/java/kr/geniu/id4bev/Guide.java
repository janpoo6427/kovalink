package kr.geniu.id4bev;

/** 화면에 그릴 내비 안내 한 벌과 회전 종류. BEV 앱은 CarrotTbt 가, KovaLink 는 콤마 게이트웨이에서 받은 것으로 채운다. */
final class Guide {
  private Guide() { }

  /** 회전 종류 분류(Tmap 회전 코드, carrot_serv turn_type_mapping 과 같다). */
  enum Kind { LEFT, RIGHT, SHARP_LEFT, SHARP_RIGHT, SLIGHT_LEFT, SLIGHT_RIGHT, UTURN, ROTARY, STRAIGHT, ARRIVE, TOLLGATE, UNKNOWN }

  /** 화면에 그릴 안내 한 벌(바꾸지 않는다). 거리 m, 시간 s. 없는 값은 -1/0/"". */
  static final class Tbt {
    int type = -1, dist, nextType = -1, nextDist, goDist, goTime;
    String main = "", near = "", far = "", road = "";
    /** 차로 안내: 왼쪽부터, turnInfo 비트 1 유턴 2 좌 4 좌측 8 직진 16 우측 32 우, recommended 권장 차로. */
    int[] laneTurn = new int[0];
    boolean[] laneRec = new boolean[0];
    int laneCurrent = -1, laneDist, laneCount;
    /** 경로선(자차 기준 모델 좌표: x 앞, y 오른쪽 +, m). 없으면 길이 0. */
    float[] routeX = new float[0], routeY = new float[0];
    /** 속도·단속·신호·도로명(콤마 naviData 가 없을 때 쓴다). */
    Frame.Nav nav;
  }

  static Kind kind(int t) {
    switch (t) {
      case 12: return Kind.LEFT;
      case 16: return Kind.SHARP_LEFT;
      case 13: return Kind.RIGHT;
      case 19: return Kind.SHARP_RIGHT;
      case 102: case 105: case 112: case 115:              // 진출로 왼쪽
      case 7: case 44: case 17: case 75: case 76: case 118: // 갈림길 왼쪽
        return Kind.SLIGHT_LEFT;
      case 101: case 104: case 111: case 114:              // 진출로 오른쪽
      case 6: case 43: case 73: case 74: case 123: case 124: case 117:   // 갈림길 오른쪽
        return Kind.SLIGHT_RIGHT;
      case 14: return Kind.UTURN;
      case 201: return Kind.ARRIVE;
      case 153: case 154: case 249: return Kind.TOLLGATE;
      case 51: case 52: case 53: case 54: case 55: return Kind.STRAIGHT;
      default:
        if (t >= 131 && t <= 142) return Kind.ROTARY;
        return Kind.UNKNOWN;
    }
  }
}
