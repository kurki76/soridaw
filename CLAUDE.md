# 에이전트 협업 규칙 (모든 워크스페이스 공통)

이 저장소는 Orca의 여러 워크스페이스(git worktree)에서 에이전트가 병렬로 개발한다.
작업 전 `docs/ARCHITECTURE.md`, `docs/DESIGN.md`, 그리고 자신의 `docs/agents/<워크스페이스>.md`를 읽는다.

## 워크스페이스와 소유 범위
| 워크스페이스 | 소유 경로 | 지시서 |
|---|---|---|
| main (리드) | `Package.swift`, `Sources/SoriDAW/`, `Tests/SoriDAWTests/`, `Tests/DAWCoreTests/ContractV*Tests.swift`, `README.md`, `docs/`, CI | `docs/agents/lead.md` |
| core-model | `Sources/DAWCore/` 중 계약 파일 외 신규 파일, `Tests/DAWCoreTests/` | `docs/agents/core-model.md` |
| audio-engine | `Sources/DAWAudio/`, `Tests/DAWAudioTests/` | `docs/agents/audio-engine.md` |
| arrange-ui | `Sources/DAWUI/Arrange/`, `Sources/DAWUI/Shell/`, `Sources/DAWUI/Theme/`, `Tests/DAWUITests/Arrange*`·`Interaction*` | `docs/agents/arrange-ui.md` |
| editors-ui | `Sources/DAWUI/PianoRoll/`, `Sources/DAWUI/Mixer/`, `Sources/DAWUI/Inspector/`, `Tests/DAWUITests/Editors*` | `docs/agents/editors-ui.md` |

## 규칙
1. 자기 소유 경로 밖의 파일은 수정하지 않는다. 필요하면 `docs/requests/<워크스페이스>-<주제>.md`에 요청을 남긴다.
2. `Sources/DAWCore/Models.swift`, `EngineContract.swift`는 동결된 계약(v3)이다. 변경은 리드만 한다.
3. DAWUI는 AVFoundation을 import하지 않는다. 오디오는 `AudioEngineControlling`으로만 접근한다.
4. 커밋 전 `swift build`와 `swift test`가 통과해야 한다. 작은 단위로 자주 커밋한다.
5. 자기 브랜치에만 커밋한다. main 병합과 원격 push는 리드가 한다.
6. 특정 상용 DAW의 화면·아이콘·명칭·에셋을 모방하지 않는다. `docs/DESIGN.md`의 자체 디자인을 따른다.
7. 외부 의존성 추가 금지(Apple 프레임워크만 사용). 비밀값·개인 경로를 커밋하지 않는다.
8. 작업이 끝나면 `docs/status/<워크스페이스>.md`에 완료 항목·미완료 항목·알려진 문제를 적는다.
9. 같은 모듈(DAWUI)을 나눠 쓰므로 새 타입 이름은 영역 접두어를 붙인다: arrange-ui는 `Arrange…`/`Track…`/`Transport…`, editors-ui는 `Mixer…`/`Inspector…`/`PianoRoll…`/`Editor…`.
   공용으로 쓸 타입이 필요하면 `Theme/`(arrange-ui)에 요청한다.
