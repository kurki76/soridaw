# audio-engine 상태

브랜치: `zzigee/audio-engine` · 소유: `Sources/DAWAudio/`, `Tests/DAWAudioTests/`
`swift build` 경고 0, `swift test` 64개 중 63 통과·1 건너뜀(하드웨어 입력, 아래 참고).

## 공개 API
- `public final class LiveAudioEngine: AudioEngineControlling` (`@MainActor`)
  - `init(sampleRate: Double = 48_000)` — 엔진을 즉시 시작한다(출력 장치가 없으면 `lastError`에 기록하고 계속 동작).
  - 계약 외 추가: `lastError: EngineError?`, `onError: ((EngineError) -> Void)?`
    (읽을 수 없는 오디오 파일, 엔진 시작 실패 등 `load`에서 throw할 수 없는 오류 통지용).
- 앱 연결 예: `let engine = LiveAudioEngine(); store.onChange = { engine.load(project: $0, bundleURL: store.bundleURL) }`

## 완료 항목
1. **그래프** — 트랙마다 소스(오디오 = `AVAudioPlayerNode`, 악기 = `AVAudioSourceNode` 신스) → 이펙트 체인 →
   트랙 믹서(볼륨 0…2·팬·뮤트/솔로) → 마스터 믹서 → 출력. 메트로놈/클록 노드는 마스터 뒤에 합류(마스터 미터·바운스에 미포함).
   `load`는 이전 프로젝트와 diff: 볼륨·팬·뮤트·솔로·이펙트 파라미터·바이패스는 노드 재생성 없이 속성만 갱신,
   이펙트 구성 변경 시 해당 트랙 체인만 재구성, 트랙 추가/삭제는 해당 노드만 attach/detach,
   리전 변경 시 해당 오디오 트랙 플레이어만 재스케줄, 템포·박자 변경 시 현재 위치에서 트랜스포트 재시작,
   샘플레이트 변경 시 그래프 전체 재구성.
2. **트랜스포트** — 모든 노드가 같은 엔진 샘플 시각(`TransportPlan.anchor`, 재생 버튼 후 60 ms)에서 시작해
   샘플 단위로 정렬(오디오·MIDI 정렬 테스트로 검증). 사이클 루프는 렌더 블록 안에서 샘플 단위로 분할.
   메트로놈은 박자표 분모 단위 비트, 마디 첫 박 강세(1760 Hz/1320 Hz). `transport.position`은 클록 노드가
   마지막으로 렌더한 샘플 시각 기준. 정지 시 위치 유지.
3. **오디오 리전** — 파일을 엔진 포맷(스테레오 float, 프로젝트 샘플레이트)으로 디코드·리샘플해 캐시(수정 시각으로 무효화).
   `offsetSeconds`부터 리전 길이만큼 스케줄, 중간 시작·루프 패스마다 재스케줄, 최대 1초 조각으로 2초 선행 스케줄 + 0.25초마다 보충.
   참조되지 않는 디코드 캐시는 `load`마다 정리.
   같은 트랙에서 겹치는 리전은 나중에 시작하는 리전이 우선.
4. **신시사이저** — 16보이스, 파형 sine/saw(polyBLEP)/square(polyBLEP)/triangle, 선형 ADSR, 2-pole SVF 로우패스(Q 0.707).
   렌더 블록 안에서 할당·락 없음: 보이스는 사전 할당 메모리, 패치·노트 시퀀스는 RCU 스냅샷(`SnapshotBox`),
   라이브 노트는 SPSC 큐. MIDI 시퀀싱은 블록 내 샘플 오프셋으로 처리. 재생 시작/루프 지점에서 이미 눌려 있는 노트를 이어서 발음(chase). 재생 중 노트·패치 편집 시 시퀀스 보이스를 release 후 다시 chase(삭제된 노트가 걸려 있지 않음).
   보이스 부족 시 가장 오래된 release 보이스 → 가장 오래된 보이스 순으로 스틸.
5. **이펙트** — eq(`AVAudioUnitEQ` 3밴드), compressor(`AUDynamicsProcessor`), delay(`AVAudioUnitDelay`), reverb(`AVAudioUnitReverb`).
   0…1 매핑(`Effects/EffectMapping.swift`):
   - eq: `lowGain`/`midGain`/`highGain` 0→−12 dB, 0.5→0 dB, 1→+12 dB (로우셸프 100 Hz, 하이셸프 8 kHz),
     `midFreq` 200 Hz–8 kHz 로그, 대역폭 1옥타브
   - compressor: `threshold` −40…0 dB, `ratio` 0→헤드룸 30 dB … 1→0.5 dB(높을수록 강하게),
     `attack` 0.5 ms–200 ms 로그, `release` 10 ms–2 s 로그, `makeup` 0…+24 dB
   - delay: `time` 10 ms–2 s 로그, `feedback` 0…95 %, `mix` 0…100 % wet
   - reverb: `size` → 프리셋 6단계(small room…cathedral), `mix` 0…100 % wet
   - 키가 없으면 문서화된 기본값 사용, 범위 밖 값은 클램프.
6. **녹음** — 입력 탭 → `<bundle>/audio/Take-<트랙>-<시각>-<id>.wav`(24-bit), 번들이 없으면 임시 폴더(절대 경로 저장, 요청서 참고).
   입력 호스트 시각을 클록 노드의 (샘플, 호스트 시각) 쌍으로 타임라인에 매핑하고, 입력+출력 `presentationLatency`만큼 보정
   (`offsetSeconds`로 앞부분 잘라냄). 녹음 중에는 사이클 무시(선형 녹음). 악기 트랙은 noteOn/Off를 틱으로 기록해 MIDI 리전 생성,
   정지 시 눌린 노트는 정지 위치에서 닫음. 마이크 권한 거부/제한 시 `EngineError.microphonePermissionDenied`,
   미결정이면 권한 요청을 띄우고 녹음 진행. 무장 트랙 없음 → `noArmedTrack`. 녹음 중 `stop()`·`seek`·템포 변경·장치 변경이 일어나면 그 시점에 테이크를 닫고 결과는 다음 `stopRecording()`이 반환.
   입력 탭 스레드와 메인 사이의 파일 접근은 unfair lock으로 직렬화(탭은 실시간 렌더 스레드가 아님).
7. **미터** — 트랙 믹서·마스터 믹서 출력 탭에서 블록 피크 계산, 두 Float를 하나의 원자 워드로 전달(락 없음). 트랙 미터는 볼륨·뮤트 반영(팬 이전).
8. **바운스** — 별도 `AVAudioEngine`을 오프라인 수동 렌더링 모드로 같은 그래프 코드로 구성, 24-bit PCM WAV, 길이 = 범위 샘플 수 정확히.
   메트로놈·사이클 제외. 백그라운드 태스크에서 렌더.
9. **테스트**(`Tests/DAWAudioTests`, 오프라인 렌더 기반) — 사인 신스 440 Hz/음정, 파형별 음정, 로우패스, 16보이스,
   뮤트/솔로/뮤트>솔로, 볼륨 선형 게인(0.5·2), 마스터 볼륨, 팬, 오디오 리전 시작 샘플·끝 샘플·offset·중간 시작·리샘플·겹침·사이클 반복,
   오디오/MIDI 샘플 정렬, 메트로놈 박·강세, 이펙트(전 종류 동작·딜레이 에코·리버브 꼬리·바이패스·EQ 컷·컴프레서 파라미터),
   바운스 길이·24-bit·내용, 트랜스포트/시퀀스/스케줄러/큐/녹음 계산 단위 테스트,
   라이브 엔진(트랜스포트 상태, 렌더 시간 위치 진행, 사이클, 라이브 노트→미터, 재생 중 리전 이동 재스케줄, load diff, MIDI 녹음).

## 미완료 / 범위 밖
- 하드웨어 입력 녹음 테스트는 기본 건너뜀. `SORIDAW_HARDWARE_TESTS=1 swift test --filter testAudioRecordingWritesWAVIntoBundle`로 실행
  (이 머신에서는 통과 확인). 출력 장치가 없는 환경에서는 라이브 렌더 테스트 4개가 자동으로 건너뜀.
- 템포 자동화·박자 변경 없음(MVP 단일 템포). 미터 피크 홀드/감쇠는 UI 쪽에서 처리 필요(엔진은 최신 블록 피크만 제공).
- MIDI 장치 입력은 미구현(앱이 CoreMIDI로 받아 `noteOn/noteOff`를 호출하면 됨).

## 알려진 문제·주의
- 재생·탐색·사이클 변경·재생 중 템포 변경은 트랜스포트를 60 ms 리드로 재시작하므로 짧은 끊김이 있을 수 있다.
  볼륨·팬·뮤트·솔로·이펙트 파라미터 변경은 끊김 없음.
- 재생 중 오디오 리전을 편집하면 그 트랙 플레이어만 60 ms 뒤 지점부터 재시작(짧은 공백 가능).
- 녹음 지연 보정은 Core Audio가 보고하는 `presentationLatency` 기반의 근사치(장치/드라이버에 따라 수 ms 오차 가능).
- 첫 오디오 녹음 시 입력 노드를 활성화하려고 엔진을 한 번 재시작한다(이후 녹음은 재시작 없음).
- 출력 장치가 없어 엔진이 시작되지 않으면 트랜스포트 상태는 바뀌지만 소리는 나지 않는다(`lastError`로 통지).
- 극단적으로 짧은 사이클(수십 샘플 미만)은 보충 1회당 512조각 제한 때문에 오디오 리전이 끊길 수 있다.
- 오디오 파일은 메모리에 디코드해 캐시하므로 매우 긴 파일은 메모리를 많이 쓴다.
- 원자 연산은 `OSAtomic*Barrier`(macOS 14 타깃에서 `Synchronization.Atomic` 사용 불가) 사용.
- 요청: `docs/requests/audio-engine-unsaved-recordings.md` (저장 전 녹음 파일을 번들로 복사 — core-model).
