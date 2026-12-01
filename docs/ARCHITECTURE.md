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

## 이펙트 파라미터 (0...1 정규화) — 계약 v3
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
| distortion | `drive` | dB (입력 이득) | 0 → 40 | 선형 | 0.3 |
| distortion | `tone` | Hz (출력 로우패스) | 1000 → 12000 | 로그 | 0.5 |
| distortion | `mix` | % | 0 → 100 | 선형 | 1 |
| distortion | `output` | dB | -24 → +6 | 선형 | 0.8 (0 dB) |
| chorus | `rate` | Hz | 0.05 → 5 | 로그 | 0.4 |
| chorus | `depth` | % | 0 → 100 | 선형 | 0.5 |
| chorus | `mix` | % | 0 → 100 | 선형 | 0.5 |
| limiter | `ceiling` | dB | -12 → 0 | 선형 | 0.9 |
| limiter | `release` | ms | 10 → 1000 | 로그 | 0.3 |
| gate | `threshold` | dB | -80 → 0 | 선형 | 0.4 |
| gate | `attack` | ms | 0.1 → 50 | 로그 | 0.3 |
| gate | `release` | ms | 10 → 2000 | 로그 | 0.4 |

- 키가 없는 슬롯은 기본값으로 해석한다. 믹서가 새로 만드는 슬롯은 모든 키를 기본값으로 채운다.
- `ratio`: Apple 다이내믹스 프로세서에는 비율 파라미터가 없으므로 엔진은 head room으로 근사한다(표시 값은 목표 비율).
- `reverb.size`: 엔진은 팩토리 프리셋 6단계로 양자화한다.

## 계약 v2 추가분 (M2)
모델(`Models.swift`) — 모두 JSON에서 생략 가능, 생략 시 기본값. `formatVersion`은 1 유지(필드 추가만).
| 위치 | 필드 | JSON 키 | 기본 | 의미 |
|---|---|---|---|---|
| `Track` | `input: TrackInput` | `input` | 채널 0, 모노 | 오디오 트랙이 녹음할 입력 채널(0부터). 스테레오면 `firstChannel`, `+1` |
| `Track` | `isInputMonitored` | `isInputMonitored` | false | 녹음 대기 중일 때 입력을 트랙 스트립(이펙트 포함)으로 들려줌 |
| `Region` | `fadeInSeconds`/`fadeOutSeconds` | 같은 이름 | 0 | 오디오 리전 선형 페이드. 합은 리전 길이(초) 이하로 클램프(core-model) |
| `Project` | `markers: [Marker]` | `markers` | [] | 이름 있는 위치 |
| `Project` | `countInBars` | `countInBars` | 0 | 녹음 전 카운트인 마디 수(0...4) |
| `EffectKind` | `.distortion` | `"distortion"` | — | 위 이펙트 표 |

엔진(`EngineContract.swift`):
- `TransportState.isCountingIn` — 카운트인 중 true, `position`은 녹음 시작 위치에 머문다.
- `inputDevices`, `selectedInputDeviceID`, `selectInputDevice(id:)` — nil이면 시스템 기본 입력을 따른다.
- `waveformPeaks(file:) async -> WaveformPeaks?` — `RegionContent.audio(file:)`과 같은 경로 규칙, 엔진이 캐시.
- `audioFileDuration(at:)` — 드래그 앤 드롭 가져오기에서 DAWCore가 못 읽는 형식(m4a, mp3 등)의 길이.
- `meter(for: trackID)` — 녹음 대기 중인 오디오 트랙은 입력 레벨을 보여 준다(동작 규칙, 시그니처 변화 없음).
- `EngineError.inputDeviceUnavailable(String)`.
- 프로토콜 확장의 임시 기본 구현은 audio-engine이 `LiveAudioEngine`에 구현하면 리드가 지운다.

## 계약 v3 추가분 (M3)
설계 배경은 `docs/milestones/M3.md`. 모두 JSON에서 생략 가능(기본값이면 쓰지 않음), `formatVersion` 1 유지.

| 위치 | 필드 | 기본 | 의미 |
|---|---|---|---|
| `Project` | `buses: [Bus]` | [] | 보조 버스. 항상 마스터로 출력 |
| `Project` | `tempoChanges: [TempoChange]` | [] | `tick`부터 `bpm`(계단식). tick 0의 변경은 `tempoBPM`을 대체 |
| `Project` | `meterChanges: [MeterChange]` | [] | `bar`(0부터)부터 박자 |
| `Project` | `masterAutomation` | [] | 마스터 오토메이션(M3는 볼륨만) |
| `Track` | `sends: [Send]` | [] | 버스 센드(레벨 선형 0...2, 프리/포스트 페이더) |
| `Track` | `outputBusID` | nil | nil = 마스터. 버스 → 버스 출력은 없음 |
| `Track` | `automation`, `automationMode` | [], `.read` | 오토메이션 레인과 모드(off/read/touch/latch) |
| `Bus` | `effects`, `automation`, `automationMode`(v3.1) | [], `.read` | 버스 이펙트·오토메이션·모드 |
| `Region` | `takes`, `compSegments` | [] | 테이크와 컴핑. 세그먼트가 있으면 `content` 대신 세그먼트를 재생, 빈 구간은 무음 |
| `Region` | `midiControllers` | [] | CC·피치벤드·프레셔(값 정규화: CC 0...1, 벤드 -1...1) |
| `EffectKind` | `.chorus`, `.limiter`, `.gate` | — | 위 이펙트 표 |
| `Project` | `punch: PunchSettings`(v3.2) | 끔, 0…16박 | 저장되는 펀치 구간. 엔진에는 `setPunch`로 전달 |
| `Take` | `midiControllers`(v3.2) | [] | 테이크별 컨트롤러(활성 테이크의 값이 리전 `midiControllers`로 복사) |

오토메이션 값은 항상 0...1: 볼륨 ↔ 선형 0...2(0.5 = 1.0 = 0 dB), 팬 ↔ -1...1, 뮤트 ≥ 0.5, 센드 ↔ 0...2,
이펙트 파라미터는 위 표의 정규화 값 그대로. `.linear`는 다음 점까지 직선, `.hold`는 다음 점까지 유지.
보간은 `AutomationLane.value(at:)` 하나로 통일(계약 파일에 구현).

템포 맵: `Project.seconds(at:)`, `tick(at:)`, `tempo(at:)`가 `tempoChanges`를 따른다(계약 파일에 구현, `ContractV3Tests`).
템포가 바뀌면 오디오 리전은 **시작 틱을 유지**하고 초 길이가 같도록 틱 길이만 다시 계산한다(MIDI와 박자 정렬 유지).
MIDI 리전·오토메이션·마커는 틱을 유지한다.

엔진(`EngineContract.swift`):
- `TransportState.isPunchEnabled/punchStart/punchEnd`, `setPunch(enabled:start:end:)` — 펀치 구간 밖은 녹음하지 않는다.
- `controlChange(trackID:kind:value:)` — 라이브 CC 입력, 녹음 중이면 `Region.midiControllers`로 기록.
- `bounce(to:from:to:format:normalize:)`, `bounceStems(to:trackIDs:from:to:format:)`, `ExportFormat`(wav/aiff/caf/m4a; MP3 인코딩은 OS 미지원).
- `meter(for:)`는 버스 ID도 받는다.
- 프로토콜 확장의 임시 v3 기본 구현은 audio-engine 구현 후 리드가 지운다.

## 앱 연결 (`Sources/SoriDAW/`)
- `SoriDAWApp`이 `LiveAudioEngine` 1개와 `ProjectStore`를 만들고 `RootView(dock: DockView, inspector: InspectorView)`에 주입한다.
- 스토어의 `onChange`는 앱이 `RootView`보다 먼저 연결한다(`EngineWiring.wire`). 엔진에는 `workingBundleURL`을 넘긴다
  (저장 전에는 스테이징 번들 → 녹음·가져온 오디오가 첫 저장 때 번들로 복사됨).
- ⌘O로 연 스토어도 `SoriCommands(onOpen:)`에서 같은 방식으로 연결한 뒤 교체한다.
- 리전 더블클릭: arrange가 `.soriOpenPianoRoll`(object 스토어, userInfo `regionID`)을 보내고 DockView가 직접 받는다
  (같은 스토어일 때만). `DockView.openPianoRoll`(object `UUID`)도 계속 지원.
- MIDI 키보드: `MIDIInput`이 모든 CoreMIDI 소스를 연결하고 노트를 대상 트랙에 보낸다.
  대상 = 선택된 악기 트랙 → 녹음 대기인 첫 악기 트랙 → 첫 악기 트랙. 녹음은 엔진의 `noteOn/noteOff` 기록 경로를 그대로 쓴다.
- 앱 번들·권한은 `docs/APP_PACKAGING.md`.

## 테스트 타깃
| 타깃 | 소유 |
|---|---|
| `DAWCoreTests` | core-model |
| `DAWAudioTests` | audio-engine |
| `SoriDAWTests` | 리드 |
| `DAWCoreTests/ContractV2Tests.swift`, `ContractV3Tests.swift` | 리드 (계약 호환성) |
| `DAWUITests` | `ArrangeLogicTests`·`InteractionTests` → arrange-ui, `EditorsLogicTests` → editors-ui (새 파일은 접두어로 구분) |

## 통합 순서
네 워크스페이스가 동시에 시작한다. `Sources/DAWCore/`의 계약 파일(Models, EngineContract, ProjectStore)이
이미 main에 있으므로 서로를 기다릴 필요가 없다. UI는 `SilentEngine`으로 개발·미리보기한다.
리드는 각 브랜치의 `docs/status/`가 올라오면 main에 병합하고 앱 진입점을 연결한다.
