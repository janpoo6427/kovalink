# 버드아이뷰

주행 화면의 버드아이뷰(OpenGL ES 3). `android/app/build.gradle.kts` 가 앱에 함께 묶고 `MainActivity` 가 `KovaBevPlugin` 을 붙인다. 플러터 쪽은 `lib/src/services/bev_feed.dart` 와 `lib/src/features/road_view/bev_drive_view.dart`.

- 기존 확인된 콤마 게이트웨이의 차선·경로·물체·차량 신호를 그린다. 차량 제어 명령이나 UDP 인사를 보내지 않는다.
- 내비 안내는 앱이 게이트웨이에서 받은 것을 `setGuide` 로 넘긴다.
- 두 번 두드리면 리얼리티뷰(3D 장면)로 바뀐다. 끌면 시점이 돈다.
- `assets/` 의 차·이륜차·사람·나무 모형은 특정 회사 차를 본뜨지 않고 직접 만든 것이다.

## KovaLink 통합 출처 / 제한

원본: janpoo6427/kovalink PR #4, commit `d930307147794714ac098f45662270212302947d`.
이 폴더의 원본 렌더러, 모형, JAR/JNI, LICENSE-filament.txt를 선택 통합했습니다.
PR의 CAN 설정·학습·네트워크 권한 삭제·WebRTC 변경은 가져오지 않았습니다.
원본 README의 모형 저작 설명을 위에 보존했습니다. 별도 모형 라이선스 파일은 원본 PR에 없었습니다.
이 빌드는 외부 KOVA_BEV_MODULE 대체와 KovaBevVision 로딩을 허용하지 않으며 휴대폰 영상 인식은 없습니다.

- 기본/유일한 활성 입력은 기존의 확인된 CommaLink와 동일 세션의 GatewayController/RoadScene입니다. 별도 UDP 송신기는 필요하지 않습니다.
- Flutter `native_bev_frame.dart`가 실제 PR Frame으로 변환하여 `setFrame`으로 전달합니다. 좌표는 전방/왼쪽에서 전방/오른쪽으로 한 번만 변환합니다. 조향각은 원본 openpilot 좌회전 양수 규약 그대로 유지합니다.
- 원본 UdpSource는 출처 보존과 호스트 회귀 검증용으로 남아 있지만 이 통합은 항상 off이며 브로드캐스트/수신/HELLO를 실행하지 않습니다.
- CAN 설정/학습/메뉴/동작은 없습니다. 기존 서버의 문 신호는 중립적인 gatewayDoor로 전달하며 CAN 학습 carrier를 사용하지 않습니다.
- 장치 변경·로그아웃·화면 숨김·백그라운드에서 프레임/가이드 초기화. 게이트웨이 freshness와 네이티브 1.5초 타임아웃을 모두 적용합니다.
- Android API 26 미만/플러그인 미지원은 사용 불가입니다. `BevDriveView`는 hybrid-composition AndroidViewSurface를 사용합니다.

## 현재 기존 데이터 매핑 / 추후 서버 보강

매핑: 속도, 설정속도(known 분리), 기어, engagement(known 분리), nullable 조향각/브레이크/좌우 깜빡이/문, fresh BSD 좌우, 차선/경로/도로경계, 차량/트럭/자전거 물체 및 선행차, 원본 person 모델의 보행자, 기존 TBT·차선 안내·차선변경·제한속도·도로명. 콘/unknown은 원본 native에 해당 종류 렌더링이 없어 차량으로 오표시하지 않고 생략합니다(서버 누락이 아닌 앱 렌더링 한계).
누락·알 수 없음은 OFF로 확정하지 않으며 `미수신`을 표시합니다. 원본 PR 내부의 중립 렌더링 기본값은 측정값으로 표시하지 않습니다.
서버 `janpoo6427/kovapilot@2587fa15acf840b8b75f0b50eb652f27c524ae6b`의 `/v1/telemetry` 최상위 선택 필드 `latActive`, `longActive`, `aEgo`, `gasPressed`를 추가 매핑합니다. 횡/종 bool은 engaged 및 서로와 독립(engaged=false+latActive=true도 유효)이며 누락을 다른 축으로 채우지 않습니다. aEgo는 m/s² 차륜 속도 기반 추정(양수 가속/음수 감속), D-only 유효성 판단은 서버가 합니다. gasPressed는 모든 기어의 밟음 bool이고 페달 개도/%가 아닙니다. 앱 자체 차종/기어 eligibility를 추가하지 않습니다.
생략/null/잘못된 타입/비유한 가속도는 각 필드별 unknown, 실제 false/0은 유효합니다. gateway ego.lat/lon/gas는 strict bool, acc는 숫자이며 Java known 플래그로 구분합니다(float overflow도 unknown). scene timestamp만 쓰고 다음 누락 프레임 및 기존 세션 수명주기에서 지웁니다. geometry copy는 관측을 유지합니다. HUD는 횡/종 상태, 차륜 가속, 가속페달을 폭 제한된 짧은 줄에 표시하고 unknown은 미수신으로 표시합니다. wheel/경로는 횡제어만, 종방향 강조는 종제어만 따릅니다. 비-gateway 원본 PR 정수/aol/eng fallback은 유지합니다.
아직 없는 yaw-rate, 가속페달 개도/%, 전조등, 동력/보조부하/SOC는 매핑하지 않습니다. 상세 계약/남은 한계는 `docs/PR4-NATIVE-BEV-DATA.md`를 참고합니다.
기존 서버의 구간평균·신호등·속도/구간단속 지점은 nullable gateway navigation 필드로 네이티브 HUD 카드에 표시합니다. secTime(남은 시간)에 elapsedS(경과 시간)를 넣지 않습니다. 황색/좌회전 화살표는 별개 신호입니다. PR 모델 예측/클러스터 세부 안내는 아직 네이티브 어댑터 매핑에 포함되지 않습니다. raw drivingModel 전체를 임의 추론해 채우지 않습니다.

## Filament

`libs/filament.jar` 와 `jniLibs/arm64-v8a/*.so` 는 [Google Filament](https://github.com/google/filament) 1.82.0 이다. Apache License 2.0(`LICENSE-filament.txt`). 리얼리티뷰의 다른 차를 그리며, 없는 ABI 에서는 OpenGL 로 그린다.

| 원본(GitHub 릴리스 v1.82.0) | sha256 |
|---|---|
| filament-android-1.82.0.aar | 37b95538688122a396d3130d21d968ddc28131b5082752c35304ba6e7972641a |
| gltfio-android-1.82.0.aar | 1ca92fce03f43b25def181c3718be194d2270fb495118222c21fbba01203b58f |

바꾼 것: 두 파일의 `classes.jar` 를 하나로 합치고, 클래스 파일의 버전 번호만 65(자바 21)에서 61(자바 17)로 낮췄다. `.so` 는 그대로다.

### 원점 검증 및 Java 경계 회귀

기존 gateway/telemetry.py의 `_model_fields`/`_points`는 modelV2 position/laneLines/roadEdges의 x를 이동하지 않고 y만 반전합니다. 따라서 native path/lane/edge x는 이동하지 않습니다.
gateway/radar_objects.py와 docs/PROTOCOL.md의 distanceMeters는 전방 범퍼→대상 뒤끝 거리입니다. native gatewayObjects에서 RADAR_TO_CAMERA(+1.52m)를 한 번 더하고 HUD 거리에서 다시 뺍니다.
Java Frame parser는 gateway의 네 lane 슬롯을 null 포함 그대로 보존합니다. World는 유효→빈/누락 path/edge/lane 전환에서 이전 기하를 즉시 지웁니다. `tool/bev/GatewayContractTest.java`는 실제 Frame/World를 실행하며 nullable 제어/가속도/페달, 독립 횡/종, 다음 누락 프레임 초기화, 비-gateway 호환을 검증합니다. `test/native_bev_vehicle_signals_test.dart`는 Dart 파싱/어댑터/geometry copy를 검증합니다.
호스트 테스트 의존성: org.json:json:20240303 (Maven Central), 앱 의존성 변경 없음. BEV_JSON_JAR로 외부 캐시 JAR을 지정할 수 있습니다.
