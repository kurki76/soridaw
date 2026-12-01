# 요청: DAWUI 테스트 타깃 추가 (editors-ui → 리드)

`Package.swift`에 DAWUI 테스트 타깃이 없어 editors-ui의 순수 로직 테스트를 저장소 안에서 돌릴 수 없다.
`Package.swift`는 리드 소유라 직접 고치지 않았다.

## 요청 내용
```swift
.testTarget(name: "DAWUITests", dependencies: ["DAWUI", "DAWCore"]),
```
를 추가하고, `docs/requests/editors-ui-tests/EditorsLogicTests.swift`를 `Tests/DAWUITests/`로 옮겨 주세요.

## 확인 상태
- 이 파일은 실제 `Sources/DAWCore` + `Sources/DAWUI`에 위 타깃 정의만 더한 임시 패키지에서
  `swift test`로 39개 테스트(9개 스위트) 모두 통과했다.
- Swift Testing(`import Testing`) 사용. `@testable import DAWUI`라 디버그 빌드에서 돈다.
- 대상: `NoteEditing`, `NoteDragSession`, `PianoRollLayout`(스크롤·확대 포함), `MixerMath`, `PeakHold`,
  `EffectParameterSpec`, `EffectChainEditing`, `BarBeatTick`.
- 이후 editors-ui가 테스트를 고치려면 `Tests/DAWUITests/`의 소유권도 editors-ui에 주길 제안한다.
