package kr.geniu.id4bev;

/**
 * KovaLink 버드아이뷰에 더 얹는 것(이 폰에서 하는 카메라 영상 인식 등). KovaBevSource 가 이름으로 찾고, 없으면 콤마가 보낸
 * 것만 그린다. 공개 KovaLink 에는 구현이 없다.
 */
interface KovaBevAddon {
  /** 화면에 보이고 설정이 켜졌는가. */
  void setShown(boolean on);

  /** 영상에서 알아낸 주변. 없으면 null. */
  Surround.Overlay overlay(long nowMs);

  /** 콤마를 거치지 않고 받은 내비 안내. 없으면 null. */
  Guide.Tbt guide(long nowMs);

  /** 짧은 상태 문구. 쉬고 있으면 빈 글자. */
  String status(long nowMs);
}
