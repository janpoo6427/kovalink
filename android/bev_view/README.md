# 버드아이뷰

주행 화면의 버드아이뷰(OpenGL ES 3). `android/app/build.gradle.kts` 가 앱에 함께 묶고 `MainActivity` 가 `KovaBevPlugin` 을 붙인다. 플러터 쪽은 `lib/src/services/bev_feed.dart` 와 `lib/src/features/road_view/bev_drive_view.dart`.

- 콤마(kovapilot 의 BEV 전송)가 UDP 5770 으로 보내는 차선·경로·레이더·CAN 신호를 그린다. 화면에 보여 주기만 하고 차로는 아무것도 보내지 않는다.
- 내비 안내는 앱이 게이트웨이에서 받은 것을 `setGuide` 로 넘긴다.
- 두 번 두드리면 리얼리티뷰(3D 장면)로 바뀐다. 끌면 시점이 돈다.
- `assets/` 의 차·이륜차·사람·나무 모형은 특정 회사 차를 본뜨지 않고 직접 만든 것이다.

## 다른 모듈로 바꾸기

`KOVA_BEV_MODULE=<폴더>` 로 빌드하면 이 폴더 대신 그 폴더를 묶는다. 구성은 같고(`java/ assets/ jniLibs/ libs/ proguard.pro`) `AndroidManifest.xml` 이 있으면 더한다. `KovaBevAddon` 을 구현한 `KovaBevVision` 이 들어 있으면 휴대폰의 카메라 영상 인식을 쓰고, 설정에 그 스위치가 나온다. 이 폴더에는 없다.

## Filament

`libs/filament.jar` 와 `jniLibs/arm64-v8a/*.so` 는 [Google Filament](https://github.com/google/filament) 1.82.0 이다. Apache License 2.0(`LICENSE-filament.txt`). 리얼리티뷰의 다른 차를 그리며, 없는 ABI 에서는 OpenGL 로 그린다.

| 원본(GitHub 릴리스 v1.82.0) | sha256 |
|---|---|
| filament-android-1.82.0.aar | 37b95538688122a396d3130d21d968ddc28131b5082752c35304ba6e7972641a |
| gltfio-android-1.82.0.aar | 1ca92fce03f43b25def181c3718be194d2270fb495118222c21fbba01203b58f |

바꾼 것: 두 파일의 `classes.jar` 를 하나로 합치고, 클래스 파일의 버전 번호만 65(자바 21)에서 61(자바 17)로 낮췄다. `.so` 는 그대로다.
