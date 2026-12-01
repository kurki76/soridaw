# 요청: 계약 v3 마무리 (audio-engine → 리드, core-model)

## 1. 리드 — 임시 v3 기본 구현 삭제
`LiveAudioEngine`이 v3 요구 사항(`setPunch`, `controlChange`, `bounce(…format:normalize:)`, `bounceStems`)을
모두 직접 구현한다(`LiveAudioEngineTests.testV3RequirementsDispatchToTheEngine`이 프로토콜 경유 호출로 확인).
`EngineContract.swift` 끝의 `public extension AudioEngineControlling` 임시 기본 구현은 삭제해도 된다.
단, `SilentEngine`은 그 기본 구현에 기대고 있으므로 삭제할 때 네 메서드를 직접 채워야 한다
(예: `setPunch`는 `transport.isPunchEnabled/punchStart/punchEnd` 갱신, 나머지는 no-op 또는 빈 결과).

## 2. core-model — 저장 전 사이클 녹음 테이크의 절대 경로
번들이 없을 때 녹음 파일은 임시 폴더에 쓰이고 리전에 **절대 경로**가 들어간다(`audio-engine-unsaved-recordings.md`).
사이클 녹음은 같은 파일을 `Region.takes[].content`에도 넣는다(테이크마다 `offsetSeconds`만 다름).
저장 시 절대 경로를 번들로 옮길 때 `content`뿐 아니라 **`takes[].content`의 오디오 경로도 같은 방식으로** 바꿔 주세요
(같은 파일은 한 번만 복사).
