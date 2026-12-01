# 리드 (main 워크스페이스)

## 지금 할 일 (다른 워크스페이스가 이 커밋에서 분기한다)
1. `swift build && swift test`를 실행해 스캐폴드가 통과하게 만든다. 컴파일 오류는 계약의 의미를 바꾸지 않는 선에서 고친다.
2. 전체를 `chore: project scaffold and contracts`로 main에 커밋한다.
3. 여기까지 끝나면 "스캐폴드 커밋 완료"라고 보고하고 멈춘다. 원격 저장소 생성·push는 사용자가 이름과 계정을 확인한 뒤에 지시한다.

## 이후 (별도 지시가 오면)
- 각 브랜치를 main에 병합, 충돌 해결, `Sources/SoriDAW/`에 `@main` SwiftUI 앱 작성
  (`LiveAudioEngine` + `ProjectStore` → `RootView`, 메뉴 명령, 마이크 권한 안내, Info.plist/entitlements 문서화).
- GitHub Actions(macos-14, `swift build`, `swift test`) 추가, LICENSE(MIT) 추가.
- `docs/requests/`의 계약 변경 요청 처리.

## M2 (리드)
- [x] 계약 v2(Models, EngineContract)와 컴파일 유지용 임시 구현(`TODO(M2, …)` 표시), `ContractV2Tests`.
- [x] MIDI 키보드 입력(`Sources/SoriDAW/MIDIInput.swift`), `SoriDAWTests`.
- [x] `docs/ROADMAP.md`(기능 격차·마일스톤), 워크스페이스별 M2 지시서.
- [ ] 각 브랜치 병합 → `EngineContract.swift` 임시 기본 구현 삭제 → ROADMAP 완료 기준 시나리오를 실제로 수행.
- [ ] `InspectorView(store:engine:)`가 생기면 앱 연결 갱신.
