# 앱 번들 · 권한

`swift run SoriDAW`는 번들 없는 실행 파일로 뜬다(개발용). 이 상태에서는 Info.plist가 없어서
마이크 권한 요청 문구가 없고, macOS가 권한을 실행한 터미널 앱에 묶는다.
녹음을 실제로 쓰려면 아래처럼 `.app` 번들로 감싼다.

## Info.plist (필수 키)
```xml
<key>CFBundleIdentifier</key>            <string>org.example.soridaw</string>  <!-- 배포자가 정함 -->
<key>CFBundleName</key>                  <string>SoriDAW</string>
<key>CFBundleExecutable</key>            <string>SoriDAW</string>
<key>CFBundlePackageType</key>           <string>APPL</string>
<key>LSMinimumSystemVersion</key>        <string>14.0</string>
<key>NSMicrophoneUsageDescription</key>  <string>오디오 트랙 녹음에 마이크 입력을 사용합니다.</string>
<key>CFBundleDocumentTypes</key>         <!-- .soridaw 번들을 문서로 등록 -->
<array><dict>
  <key>CFBundleTypeName</key>   <string>SoriDAW Project</string>
  <key>CFBundleTypeRole</key>   <string>Editor</string>
  <key>LSTypeIsPackage</key>    <true/>
  <key>LSItemContentTypes</key> <array><string>org.example.soridaw.project</string></array>
</dict></array>
<key>UTExportedTypeDeclarations</key>
<array><dict>
  <key>UTTypeIdentifier</key>        <string>org.example.soridaw.project</string>
  <key>UTTypeConformsTo</key>        <array><string>com.apple.package</string></array>
  <key>UTTypeTagSpecification</key>  <dict><key>public.filename-extension</key><array><string>soridaw</string></array></dict>
</dict></array>
```

## Entitlements
샌드박스 없이 배포하면(개발자 ID + 공증) 엔타이틀먼트는 아래 하나면 된다.
```xml
<key>com.apple.security.device.audio-input</key> <true/>   <!-- Hardened Runtime에서 마이크 입력 -->
```
App Sandbox를 켜면 다음도 필요하다.
```xml
<key>com.apple.security.app-sandbox</key>                     <true/>
<key>com.apple.security.device.audio-input</key>              <true/>
<key>com.apple.security.files.user-selected.read-write</key>  <true/>   <!-- 열기/저장/가져오기/바운스 패널 -->
```
샌드박스에서는 저장 전 녹음이 쓰는 임시 폴더가 앱 컨테이너 안으로 바뀐다(`FileManager.temporaryDirectory`이므로 코드 변경 불필요).

## 수동 번들 만들기 (예)
```sh
swift build -c release
APP=SoriDAW.app
mkdir -p $APP/Contents/MacOS
cp .build/release/SoriDAW $APP/Contents/MacOS/
cp Info.plist $APP/Contents/          # 위 키를 담은 파일
codesign --force --options runtime --entitlements SoriDAW.entitlements -s "<서명 ID>" $APP
```

## 권한 거부 시
녹음 시작 시 권한이 없으면 엔진이 `EngineError.microphonePermissionDenied`를 던지고 화면에 안내가 뜬다.
메뉴 **Help › 마이크 권한 설정 열기…** 가 시스템 설정의 마이크 항목을 연다.
