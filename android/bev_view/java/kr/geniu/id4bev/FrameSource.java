package kr.geniu.id4bev;

/** 프레임 공급원: 녹화 리플레이 또는 콤마 실시간 수신. */
interface FrameSource {
  /** nowMs(단조 시각) 기준 그릴 프레임. 아직 없으면 null. */
  Frame current(long nowMs);

  /** 카메라 프레임 번호 id 와 같은 순간의 프레임(리얼리티뷰). 없으면 null. */
  default Frame currentFor(long nowMs, long id) { return null; }

  /** 비동기 영상 인식 결과(사람·건물·나무·노란 중앙선 등). 없으면 null. */
  default Surround.Overlay visionOverlay(long nowMs) { return null; }

  /** 지금 실시간 데이터가 잘 들어오는가. 리얼리티뷰는 이때 상태 줄을 감춘다. */
  default boolean healthy() { return false; }

  /** 화면 구석에 보일 짧은 상태 문구. */
  String status();
}
