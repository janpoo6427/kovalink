# KovaLink iOS 빌드

## 준비
- macOS + Xcode(iOS SDK), 검증 기준 Flutter 3.44.8/Dart 3.12.2, CocoaPods가 필요합니다. 프로젝트 SDK 제약과 `flutter doctor -v`를 먼저 확인합니다.
- iOS 최소 버전은 15.0입니다. Thermion의 현재 iOS Simulator 라이브러리는 arm64이므로 Apple Silicon Mac에서 시뮬레이터를 사용합니다. Intel Simulator 지원을 위해 x86_64 제외를 임의로 해제하지 않습니다.
- Runner bundle ID `io.kova.kovalink`, 기존 개발팀 `CJDBS2VRGZ`는 보존했습니다. 실제 빌드하는 Apple 계정이 해당 팀과 앱 ID를 사용할 권한이 있는지 Xcode에서 확인해야 합니다. 인증서/프로비저닝 파일을 저장소에 넣지 않습니다.

## Mac에서 실행
```sh
flutter doctor -v
flutter pub get
cd ios
pod install
cd ..
open ios/Runner.xcworkspace
```
`Generated.xcconfig`, `GeneratedPluginRegistrant`, `.flutter-plugins-dependencies`는 다른 호스트의 오래된 생성물을 복사하지 않고 Mac에서 Flutter로 다시 생성합니다. 생성 파일은 커밋하지 않습니다.

현재 커밋의 `ios/Podfile.lock`은 일부 플러그인만 포함한 이전 해석 결과입니다. Mac에서 `pod install`로 현재 pubspec과 플러그인 목록에 맞게 갱신하고 변경된 lock을 검토합니다. Linux에서 lock 내용이나 checksum을 수동으로 만들지 않습니다. `--deployment`는 이 갱신 전에는 사용하지 않습니다.

Xcode에서 Runner → Signing & Capabilities의 Team/Automatically manage signing과 Keychain 설정을 확인합니다. Debug/Profile/Release 모두 `Runner/Runner.entitlements`를 사용합니다. 앱 단독 보안저장용 빈 keychain-access-groups 배열이며, 다른 앱과 공유하거나 iCloud 동기화를 켜지 않습니다.

```sh
flutter build ios --simulator --debug
flutter build ios --release --no-codesign
# 계정·서명·프로비저닝 준비 후 배포용 archive:
flutter build ipa --release
```
`--no-codesign` 결과는 설치/배포 가능한 서명 IPA가 아닙니다. TestFlight/App Store 게시·수출 규정 응답·계정 설정은 별도 확인이 필요합니다.

## 유지한 설정과 수정
- 기존 Local Network 설명과 `_kovalink._tcp` Bonjour 선언을 유지합니다. 앱은 콤마 영상을 수신하며 폰 카메라/마이크를 캡처하지 않습니다. 다만 포함된 WebRTC 라이브러리의 카메라 API 참조에 대한 App Store 검증을 위해 master에 추가된 `NSCameraUsageDescription`은 보존합니다. 이 설명 선언 자체는 카메라 접근 요청이나 촬영 기능 활성화가 아닙니다. 마이크 권한은 추가하지 않습니다.
- Keychain entitlement와 Runner 세 가지 빌드 구성 연결을 추가했습니다.
- AppFrameworkInfo.plist의 MinimumOSVersion을 기존 앱/Pods 최소버전 15.0과 일치시켰습니다.
- bonsoir_darwin 7.1.1의 Simulator `VALID_ARCHS=x86_64`와 기존 Thermion x86_64 제외 설정의 충돌을 앱 Podfile post_install에서 bonsoir_darwin 타깃에만 `$(ARCHS_STANDARD)`로 덮어씁니다. vendor는 수정하지 않았습니다.

## 실제 기기에서 확인할 항목
- 로컬 네트워크 허용/거부 시 검색 안내, Bonjour 및 직접 IP 연결.
- A/B 콤마 각각 등록 후 앱 종료·재시작 및 연결 전환에도 해당 기기 소유자 인증 유지.
- GPU 로드뷰·수신 전용 영상·화면 켜짐 유지 및 복귀.
- 인증서 pin 불일치 거절과 다른 콤마로 토큰이 전달되지 않는지 확인.

Linux 정적 분석·Dart 시험은 Xcode 빌드, CocoaPods 해석, 코드 서명 또는 iPhone 실기기 검증을 대체하지 않습니다.

## 최신 master와 통합
- Debug/Profile/Release 각각의 xcconfig와 소유자가 추가한 Thermion embed/re-sign 스크립트를 보존합니다.
- `python3 tool/check_ios_config.py`는 설정 정합성 검사이며 Xcode 빌드 성공을 의미하지 않습니다.
