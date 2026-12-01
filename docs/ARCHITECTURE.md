# 아키텍처

    SoriDAW (앱)  ──▶ DAWUI (SwiftUI)  ──▶ DAWCore (모델·계약)
         └────────▶ DAWAudio (AVAudioEngine) ──▶ DAWCore

- **DAWCore**: 순수 Swift. `Project/Track/Region/MIDINote` 모델, `AudioEngineControlling` 계약,
  프로젝트 문서 저장소(`ProjectStore`: 편집 명령·실행취소·저장/열기).
- **DAWAudio**: `AudioEngineControlling` 구현(`LiveAudioEngine`). 트랙별 플레이어/신스 → 이펙트 체인 → 트랙 믹서 → 마스터.
- **DAWUI**: 뷰. `ProjectStore`(상태)와 `AudioEngineControlling`(오디오)만 의존.
- **SoriDAW**: `@main` 앱. `LiveAudioEngine`과 `ProjectStore`를 만들어 `RootView`에 주입.

## 시간
틱 단위(960 PPQ). 초 변환은 `Project.seconds(at:)`. MVP는 단일 템포·단일 박자.

## 프로젝트 번들 (`.soridaw`)
    MySong.soridaw/
      project.json      # Project (formatVersion 1)
      audio/            # 녹음·가져온 오디오(WAV/CAF)

## ProjectStore (`Sources/DAWCore/ProjectStore.swift`)
`@MainActor @Observable final class ProjectStore` — 시그니처는 동결, 구현 보강은 core-model 담당.
- `private(set) var project: Project`, `var bundleURL: URL?`, `var selection: Selection`
- 편집은 전부 메서드로: `addTrack(kind:)`, `removeTrack(id:)`, `updateTrack(id:_:)`,
  `addRegion(_:toTrack:)`, `moveRegion(id:toTrack:start:)`, `resizeRegion(id:start:length:)`,
  `splitRegion(id:at:)`, `deleteRegions(ids:)`, `setNotes(_:inRegion:)`, `setTempo(_:)` 등
- 모든 편집은 `UndoManager`에 등록. `onChange: ((Project) -> Void)?`로 엔진에 전달.
- `save(to:)`, `static open(_:)`, `importAudio(from:toTrack:at:)`

## 이펙트 파라미터 (0...1 정규화) — 계약 v1.1
저장 값은 항상 0...1. 아래 표가 화면 표시(editors-ui `EffectParameterSpec`)와 엔진 적용(audio-engine `EffectMapping`)의
공통 기준이다. 표를 바꾸면 두 곳을 함께 고친다. 로그 곡선은 `value = lo * (hi/lo)^n`.

| 이펙트 | 키 | 단위 | 범위 (0 → 1) | 곡선 | 기본값 |
|---|---|---|---|---|---|
| eq | `lowGain` / `midGain` / `highGain` | dB | -12 → +12 | 선형 (0.5 = 0 dB) | 0.5 |
| eq | `midFreq` | Hz | 200 → 8000 | 로그 | 0.5 (≈1265 Hz) |
| compressor | `threshold` | dB | -40 → 0 | 선형 | 0.5 (-20 dB) |
| compressor | `ratio` | :1 | 1 → 20 | 로그 | 0.37 (≈3:1) |
| compressor | `attack` | ms | 0.1 → 200 | 로그 | 0.5 |
| compressor | `release` | ms | 10 → 3000 | 로그 | 0.5 |
| compressor | `makeup` | dB | 0 → 24 | 선형 | 0 |
| delay | `time` | ms | 1 → 2000 | 로그 | 0.8 |
| delay | `feedback` | % | 0 → 95 | 선형 | 0.4 |
| delay | `mix` | % | 0 → 100 | 선형 | 0.3 |
| reverb | `size` | % | 0 → 100 | 선형 | 0.5 |
| reverb | `mix` | % | 0 → 100 | 선형 | 0.3 |

- 키가 없는 슬롯은 기본값으로 해석한다. 믹서가 새로 만드는 슬롯은 모든 키를 기본값으로 채운다.
- `ratio`: Apple 다이내믹스 프로세서에는 비율 파라미터가 없으므로 엔진은 head room으로 근사한다(표시 값은 목표 비율).
- `reverb.size`: 엔진은 팩토리 프리셋 6단계로 양자화한다.

## 앱 연결 (`Sources/SoriDAW/`)
- `SoriDAWApp`이 `LiveAudioEngine` 1개와 `ProjectStore`를 만들고 `RootView(dock: DockView, inspector: InspectorView)`에 주입한다.
- 스토어의 `onChange`는 앱이 `RootView`보다 먼저 연결한다(`EngineWiring.wire`). 엔진에는 `workingBundleURL`을 넘긴다
  (저장 전에는 스테이징 번들 → 녹음·가져온 오디오가 첫 저장 때 번들로 복사됨).
- ⌘O로 연 스토어도 `SoriCommands(onOpen:)`에서 같은 방식으로 연결한 뒤 교체한다.
- 리전 더블클릭: arrange가 `.soriOpenPianoRoll`(userInfo `regionID`)을 보내면 앱의 `PianoRollBridge`가
  `DockView.openPianoRoll`(object `UUID`)로 다시 보낸다. 두 쪽이 한 이름으로 합쳐지면 브리지를 지운다.
- 앱 번들·권한은 `docs/APP_PACKAGING.md`.

## 테스트 타깃
| 타깃 | 소유 |
|---|---|
| `DAWCoreTests` | core-model |
| `DAWAudioTests` | audio-engine |
| `DAWUITests` | `ArrangeLogicTests`·`InteractionTests` → arrange-ui, `EditorsLogicTests` → editors-ui (새 파일은 접두어로 구분) |

## 통합 순서
네 워크스페이스가 동시에 시작한다. `Sources/DAWCore/`의 계약 파일(Models, EngineContract, ProjectStore)이
이미 main에 있으므로 서로를 기다릴 필요가 없다. UI는 `SilentEngine`으로 개발·미리보기한다.
리드는 각 브랜치의 `docs/status/`가 올라오면 main에 병합하고 앱 진입점을 연결한다.
