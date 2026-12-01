# audio-engine 상태

브랜치: `zzigee/audio-engine` · 소유: `Sources/DAWAudio/`, `Tests/DAWAudioTests/`
`swift build` 경고 0, DAWAudioTests 165개 중 163 통과·2 건너뜀(하드웨어 입력, 아래 참고). 전체 `swift test` 통과.

## 공개 API
- `public final class LiveAudioEngine: AudioEngineControlling` (`@MainActor`)
  - `init(sampleRate: Double = 48_000)` — 엔진을 즉시 시작한다(출력 장치가 없으면 `lastError`에 기록하고 계속 동작).
  - 계약 외 추가: `lastError: EngineError?`, `onError: ((EngineError) -> Void)?`
    (읽을 수 없는 오디오 파일, 엔진 시작 실패 등 `load`에서 throw할 수 없는 오류 통지용).
- 앱 연결 예: `let engine = LiveAudioEngine(); store.onChange = { engine.load(project: $0, bundleURL: store.bundleURL) }`

## 완료 항목
1. **그래프** — 트랙마다 소스(오디오 = `AVAudioPlayerNode`, 악기 = `AVAudioSourceNode` 신스) → 이펙트 체인 →
   트랙 페이더(볼륨 0…2·팬·뮤트/솔로, M3부터 게인 스테이지) → 마스터 믹서(또는 버스) → 출력. 메트로놈/클록 노드는 마스터 뒤에 합류(마스터 미터·바운스에 미포함).
   `load`는 이전 프로젝트와 diff: 볼륨·팬·뮤트·솔로·이펙트 파라미터·바이패스는 노드 재생성 없이 속성만 갱신,
   이펙트 구성 변경 시 해당 트랙 체인만 재구성, 트랙 추가/삭제는 해당 노드만 attach/detach,
   리전 변경 시 해당 오디오 트랙 플레이어만 재스케줄, 템포·박자 변경 시 현재 위치에서 트랜스포트 재시작,
   샘플레이트 변경 시 그래프 전체 재구성.
2. **트랜스포트** — 모든 노드가 같은 엔진 샘플 시각(`TransportPlan.anchor`, 재생 버튼 후 60 ms)에서 시작해
   샘플 단위로 정렬(오디오·MIDI 정렬 테스트로 검증). 사이클 루프는 렌더 블록 안에서 샘플 단위로 분할.
   메트로놈은 박자표 분모 단위 비트, 마디 첫 박 강세(1760 Hz/1320 Hz). (M3부터 템포·박자 맵 기준, 아래 M3 참고) `transport.position`은 클록 노드가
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
   - (M1 기록 — M2에서 계약 v2 표로 교체됨, 아래 M2 참고)
   - 키가 없으면 문서화된 기본값 사용, 범위 밖 값은 클램프.
6. **녹음** — 입력 탭 → `<bundle>/audio/Take-<트랙>-<시각>-<id>.wav`(24-bit), 번들이 없으면 임시 폴더(절대 경로 저장, 요청서 참고).
   입력 호스트 시각을 클록 노드의 (샘플, 호스트 시각) 쌍으로 타임라인에 매핑하고, 입력+출력 `presentationLatency`만큼 보정
   (`offsetSeconds`로 앞부분 잘라냄). (M3: 사이클 녹음은 테이크, 펀치 지원 — 아래 M3 참고.) 악기 트랙은 noteOn/Off를 틱으로 기록해 MIDI 리전 생성,
   정지 시 눌린 노트는 정지 위치에서 닫음. 마이크 권한 거부/제한 시 `EngineError.microphonePermissionDenied`,
   미결정이면 권한 요청을 띄우고 녹음 진행. 무장 트랙 없음 → `noArmedTrack`. 녹음 중 `stop()`·`seek`·템포 변경·장치 변경이 일어나면 그 시점에 테이크를 닫고 결과는 다음 `stopRecording()`이 반환.
   입력 탭 스레드와 메인 사이의 파일 접근은 unfair lock으로 직렬화(탭은 실시간 렌더 스레드가 아님).
7. **미터** — 트랙 믹서·마스터 믹서 출력 탭에서 블록 피크 계산, 두 Float를 하나의 원자 워드로 전달(락 없음). 트랙 미터는 볼륨·뮤트 반영(M3부터 팬 이후).
8. **바운스** — 별도 `AVAudioEngine`을 오프라인 수동 렌더링 모드로 같은 그래프 코드로 구성, 24-bit PCM WAV, 길이 = 범위 샘플 수 정확히.
   메트로놈·사이클 제외. 백그라운드 태스크에서 렌더.
9. **테스트**(`Tests/DAWAudioTests`, 오프라인 렌더 기반) — 사인 신스 440 Hz/음정, 파형별 음정, 로우패스, 16보이스,
   뮤트/솔로/뮤트>솔로, 볼륨 선형 게인(0.5·2), 마스터 볼륨, 팬, 오디오 리전 시작 샘플·끝 샘플·offset·중간 시작·리샘플·겹침·사이클 반복,
   오디오/MIDI 샘플 정렬, 메트로놈 박·강세, 이펙트(전 종류 동작·딜레이 에코·리버브 꼬리·바이패스·EQ 컷·컴프레서 파라미터),
   바운스 길이·24-bit·내용, 트랜스포트/시퀀스/스케줄러/큐/녹음 계산 단위 테스트,
   라이브 엔진(트랜스포트 상태, 렌더 시간 위치 진행, 사이클, 라이브 노트→미터, 재생 중 리전 이동 재스케줄, load diff, MIDI 녹음).

## M2 (계약 v2) — 완료
1. **이펙트 매핑** — `EffectMapping`이 ARCHITECTURE.md 표와 일치(범위·곡선·기본값, `defaults`에 distortion 포함).
   compressor attack 0.1–200 ms·release 10–3000 ms 로그, ratio 1–20 로그 → head room `30 dB / ratio`(0.5…30 dB)로 근사,
   delay time 1–2000 ms 로그, 기본값 표 그대로. `EffectMappingTableTests`로 고정.
2. **디스토션** — 프로세스 내 AUv3(`Effects/DistortionAudioUnit.swift`, `AVAudioUnitEffect`로 호스팅).
   drive = 입력 이득 0…40 dB 후 tanh 소프트 클립, tone = 왜곡 신호에 2-pole 로우패스 1–12 kHz(로그), mix = dry/wet,
   output = −24…+6 dB. 게인은 10 ms 스무딩, 렌더 중 할당·락 없음(파라미터는 원자 워드). 바이패스 지원.
   렌더 테스트: drive 0 + mix 0 = 원음, drive↑ → 3차 고조파 증가, tone↓ → 고조파 감소, output 게인, 바이패스.
3. **입력 장치** — CoreAudio로 입력 채널이 있는 장치 목록(`inputDevices`), 장치 목록·기본 입력 변경 리스너로 갱신.
   **`inputDevices`는 시스템 기본 입력 장치를 항상 첫 번째로 둔다**(나머지는 HAL 순서).
   `selectedInputDeviceID`는 nil = 시스템 기본을 따름(기본 장치 UID를 돌려주지 않음 → UI는 `inputDevices.first`를 기본으로 표시).
   `selectInputDevice(id:)`: 없는 UID → `inputDeviceUnavailable` throw + 기본으로 복귀. 선택 장치가 사라지면
   `onError`/`lastError`로 `inputDeviceUnavailable(uid)` 통지 후 기본으로 복귀. 녹음 중 입력이 바뀌면 그 시점에 테이크를 닫는다.
   입력은 AVAudioEngine의 inputNode가 아니라 **전용 입력 AUHAL**(`Input/InputCapture.swift`)로 받는다 —
   입력/출력 장치를 따로 고를 수 있고, 입력을 켜거나 바꿔도 재생 엔진이 재시작되지 않는다(M1의 "첫 녹음 시 엔진 재시작" 해소).
   입력 장치는 오디오 트랙이 녹음 대기 중(마이크 권한 허용 시)이거나 녹음 중일 때만 연다.
4. **트랙 입력 채널** — `Track.input` 모노(`firstChannel`) 또는 스테레오(`firstChannel`, `+1`) WAV(24-bit, 장치 샘플레이트).
   범위 밖 → 채널 0(스테레오는 0/1, 1채널 장치면 0/0). 입력은 락 없는 링(`InputRing`)에 쌓이고 백그라운드 큐가 50 ms마다 파일로 기록.
5. **입력 모니터링** — 녹음 대기 + `isInputMonitored` 오디오 트랙은 링을 읽는 소스 노드가 플레이어와 함께 이펙트 체인 앞에 합류
   (이펙트·볼륨·팬·뮤트 적용). 장치 샘플레이트 → 엔진 샘플레이트 선형 보간, 지연 약 1024프레임 + 블록 1개.
   녹음 대기 중인 오디오 트랙의 `meter(for:)`는 해당 입력 채널의 최신 블록 피크.
6. **카운트인** — `startRecording()`이 `countInBars`마디(박자표 기준)만큼 앵커를 늦추고 클록이 그동안 마디 강세 클릭.
   `transport.isCountingIn`은 첫 녹음 샘플 전까지 true, `position`은 녹음 시작 위치 유지. 리전 시작·길이는 카운트인 제외
   (오디오 파일 앞부분은 `offsetSeconds`로 잘림).
7. **페이드** — 오디오 리전 선형 페이드 인/아웃을 스케줄 조각에 곱함 → 재생·바운스 공통. 렌더 테스트.
8. **파형/길이** — `waveformPeaks(file:)`: 백그라운드 계산, (해석된 경로 + 수정 시각) 키 캐시(최대 256개, 같은 파일 이전 버전 제거),
   버킷당 256프레임, 채널 평균(mono-sum) min/max, `sampleRate`는 파일 샘플레이트. `audioFileDuration(at:)`: AVAudioFile로 길이(초).

리드 요청: `LiveAudioEngine`이 v2 요구 사항을 모두 직접 구현하므로 `EngineContract.swift`의 임시
`public extension AudioEngineControlling` 기본 구현은 삭제해도 된다(단, `SilentEngine`은 그 기본 구현에 의존하므로 함께 채워야 함).

### M2 알려진 문제·주의
- AUDynamicsProcessor attack 최소값이 1 ms라 표의 0.1–1 ms 구간은 1 ms로 클램프된다(표시 값과 실제 차이).
- 모니터링 지연 약 25 ms(48 kHz). 입력·출력 장치 클록 드리프트는 창을 벗어나면 재동기(짧은 클릭 가능).
- 녹음 중 장치 샘플레이트 변경은 처리하지 않는다(장치 재선택 필요).
- 입력 테이크 파일은 녹음 시작(카운트인·60 ms 리드 포함) 시점부터 기록되므로 카운트인 길이만큼 앞부분이 파일에 남는다.
- 하드웨어 테스트: `SORIDAW_HARDWARE_TESTS=1 swift test --filter "InputHardwareTests|testAudioRecordingWritesWAVIntoBundle"`
  (이 머신에서 통과 확인).

## M3 (계약 v3) — 완료
1. **버스 그래프** — 버스마다 입력 믹서 → 이펙트 체인 → 페이더 → 믹서(미터) → 마스터. 트랙 `outputBusID`(없는 버스 = 마스터),
   센드는 프리 페이더(이펙트 뒤·페이더 앞, 트랙 뮤트·다른 트랙 솔로를 따름) / 포스트 페이더(페이더·팬 뒤), 레벨 선형 0…2.
   마스터도 페이더 스테이지 → 미터 노드. `meter(for:)`는 버스 ID도 받는다. 버스·센드·출력 변경은 노드 재생성 없이 diff.
2. **오토메이션** — 볼륨·팬·뮤트·센드 레벨·마스터 볼륨은 자체 AUv3 게인 스테이지(`Automation/GainKernel.swift`)가
   렌더 스레드에서 ≤ 256프레임 서브블록 끝 값으로 선형 램프(서브블록 경계에서 정확). 레인은 `AutomationLane.value(at:)` 값으로
   샘플 영역 브레이크포인트 스냅샷을 만들고(템포 변경을 지나는 선형 구간엔 중간 점 추가 → 틱 보간과 동일), 렌더 스레드는 그 스냅샷만 읽는다.
   이펙트 파라미터 레인(`.effect(slotID, key)`)은 같은 스테이지가 렌더 사이클 시작에 적용(Apple 유닛 = `AudioUnitSetParameter`,
   자체 커널 = 원자 워드). 바운스는 256프레임 사이클로 렌더, 라이브 엔진은 출력 장치에 256프레임 I/O 버퍼를 요청.
   `automationMode == .off`면 레인 무시, `isEnabled == false` 레인 무시, 레인이 있으면 정적 값 대신 레인. 정지 중에는 재생 헤드 위치 값.
3. **템포·박자 맵** — `TempoMap`이 `tempoChanges`/`meterChanges`를 따른다(`Project.seconds(at:)`와 샘플 단위로 같음).
   재생 위치·MIDI·오디오 리전 시작·사이클·카운트인(녹음 시작 위치의 템포·박자)이 모두 맵 기준. 메트로놈은 렌더 스레드용 `BeatGrid`로
   박(분모 음표)을 찾고, 박자 변경 마디부터 새 마디 첫 박에 강세. 템포·박자 변경 시 현재 위치에서 트랜스포트 재시작.
4. **펀치·테이크·컴핑** — `setPunch`(start/end 정렬), `TransportState.isPunchEnabled/punchStart/punchEnd`. 녹음은 시작 시점의
   사이클·펀치로 창을 정한다: 오디오·MIDI 모두 펀치 구간 안만 남긴다(오디오 파일은 통째로 쓰고 리전의 offset/길이로 자름).
   사이클 켜고 녹음하면 루프가 계속 돌고 바퀴마다 같은 리전(사이클 ∩ 펀치)에 `Take`("Take 1"…)가 쌓이며 마지막 테이크가 `content`.
   오디오 테이크는 한 파일을 공유하고 `offsetSeconds`만 다르다. MIDI는 노트가 있는 바퀴마다 테이크, 랩을 넘겨 눌린 노트는 사이클 끝에서 닫음.
   컴핑: `compSegments`가 있으면 세그먼트별 테이크를 재생(빈 곳 무음). 다른 테이크가 맞닿는 경계는 5 ms 등전력 크로스페이드
   (경계 중심의 미리 섞은 짧은 클립), 무음과 맞닿는 가장자리는 2.5 ms 디클릭 페이드, 같은 테이크가 이어지면 그대로. 리전 페이드도 적용.
   MIDI 컴핑은 세그먼트 안에서 시작하는 테이크 노트를 세그먼트 끝에서 자름.
5. **이펙트** — 리드 임시 구현을 실제 유닛으로 교체. 자체 AUv3 호스트 `KernelAudioUnit`(디스토션도 이쪽으로 이동) 위의 커널:
   - chorus: 지연선 12 ms ± (depth × 8 ms) 사인 LFO(오른쪽 90°), `rate` 0.05–5 Hz 로그, `mix` 0 = 원음 … 1 = 웻만.
   - limiter: 스테레오 링크, 1.5 ms 룩어헤드 브릭월 — 출력이 `ceiling`(-12…0 dB)을 넘지 않음, `release` 10–1000 ms 로그.
   - gate: 스테레오 링크 피크, `threshold` -80…0 dB, 열림 20 ms 홀드, `attack` 0.1–50 ms·`release` 10–2000 ms 로그(선형 램프).
   표 매핑은 `EffectMapping.native(_:key:_:)` 하나로(렌더 스레드 오토메이션과 공용). 렌더 테스트 `DynamicsEffectTests`.
6. **MIDI 컨트롤러** — `controlChange(trackID:kind:value:)` 라이브 입력(CC 0…1, 벤드 -1…1로 클램프), 녹음 중이면
   `Region.midiControllers`로 기록(리전 기준 틱). 재생: 신스가 CC64 서스테인(≥ 0.5, 노트오프를 페달 업까지 보류),
   CC1 → 컷오프를 최대 +4옥타브, 피치벤드 ±2반음. 시퀀스/라이브 컨트롤러 상태는 따로. 재생 시작·루프 지점에서 직전 값을 chase,
   리전 끝에서 눌린 서스테인·벤드를 복귀. 그 외 CC와 채널 프레셔는 기록만 하고 소리에는 영향 없음.
7. **내보내기** — `bounce(…format:normalize:)`: wav 16/24/32f, aiff 16/24(평범한 AIFF), caf(32f), m4a AAC(32–320 kbps로 클램프).
   지원하지 않는 비트 깊이·48 kHz 초과 AAC는 `renderFailed`. 정규화 = 1차 렌더로 피크 측정 후 -0.3 dBFS로 스케일(무음은 그대로).
   임시 이름(같은 폴더, `.UUID.<ext>`)에 쓰고 완료 후 교체 → 실패해도 찌꺼기 없음. `bounceStems`: 트랙마다 그 트랙만 남긴 프로젝트
   (솔로 해제, 버스·마스터는 유지 → 출력 버스·센드 버스 포함)를 렌더, 파일명은 안전하게 정리하고 중복은 " 2"… 를 붙임. 없는 트랙 ID는 건너뜀.

리드 요청: `docs/requests/audio-engine-v3.md` — 임시 v3 기본 구현 삭제 가능(`SilentEngine`은 직접 채워야 함),
core-model은 저장 시 `takes[].content`의 절대 경로도 번들로 옮겨야 함.

### M3 알려진 문제·주의
- 이펙트 파라미터 오토메이션 단위는 렌더 사이클: 장치가 256프레임 I/O 요청을 거절하면 그 장치의 버퍼 크기 단위가 된다
  (볼륨·팬·뮤트·센드·마스터는 항상 ≤ 256). 리버브 `size`는 프리셋 전환이라 실시간 오토메이션 대상이 아님.
- 플러그인 지연 보정 없음: 리미터는 그 채널에 1.5 ms(72샘플) 지연을 더한다.
- 트랙·버스 미터는 이제 페이더·팬 뒤(포스트 팬) 값.
- 사이클 녹음 오디오: 녹음 시작이 사이클 시작보다 뒤면 첫 바퀴(부분)는 테이크가 되지 않음, 마지막 부분 바퀴가 1박보다 짧으면 버림.
  `Take`에 컨트롤러 필드가 없어 사이클 MIDI 녹음의 CC는 마지막 테이크 것만 `midiControllers`에 남는다.
- 녹음 중 사이클·펀치를 바꾸면 다음 녹음부터 적용. 펀치 구간 밖 오디오도 파일에는 남는다.
- AVAudioEngine 동작 우회: 실행 중 입력 없이 그래프에 붙은 믹서는 나중에 붙인 입력을 당기지 않아 버스 입력에 무음 소스를 상시 연결,
  트랙 출력을 다시 라우팅할 때는 체인 출력→페이더→믹서 팬아웃을 통째로 다시 잇는다(재라우팅 순간 짧은 끊김 가능).
- 뮤트된 트랙의 스템은 무음(뮤트·뮤트 오토메이션 존중). 16-bit 내보내기에 디더 없음.
- 디버그 빌드에서 DAWAudioTests 전체 약 22초(리미터 렌더 테스트가 가장 느림).

## 미완료 / 범위 밖
- 하드웨어 입력 녹음 테스트는 기본 건너뜀. `SORIDAW_HARDWARE_TESTS=1 swift test --filter testAudioRecordingWritesWAVIntoBundle`로 실행
  (이 머신에서는 통과 확인). 출력 장치가 없는 환경에서는 라이브 렌더 테스트 4개가 자동으로 건너뜀.
- 미터 피크 홀드/감쇠는 UI 쪽에서 처리 필요(엔진은 최신 블록 피크만 제공). 템포 램프(연속 변화)는 계약에 없음(계단식만).
- MIDI 장치 입력은 미구현(앱이 CoreMIDI로 받아 `noteOn/noteOff`를 호출하면 됨).

## 알려진 문제·주의
- 재생·탐색·사이클 변경·재생 중 템포 변경은 트랜스포트를 60 ms 리드로 재시작하므로 짧은 끊김이 있을 수 있다.
  볼륨·팬·뮤트·솔로·이펙트 파라미터 변경은 끊김 없음.
- 재생 중 오디오 리전을 편집하면 그 트랙 플레이어만 60 ms 뒤 지점부터 재시작(짧은 공백 가능).
- 녹음 지연 보정은 Core Audio가 보고하는 `presentationLatency` 기반의 근사치(장치/드라이버에 따라 수 ms 오차 가능).
- 출력 장치가 없어 엔진이 시작되지 않으면 트랜스포트 상태는 바뀌지만 소리는 나지 않는다(`lastError`로 통지).
- 극단적으로 짧은 사이클(수십 샘플 미만)은 보충 1회당 512조각 제한 때문에 오디오 리전이 끊길 수 있다.
- 오디오 파일은 메모리에 디코드해 캐시하므로 매우 긴 파일은 메모리를 많이 쓴다.
- 원자 연산은 `OSAtomic*Barrier`(macOS 14 타깃에서 `Synchronization.Atomic` 사용 불가) 사용.
- 요청: `docs/requests/audio-engine-unsaved-recordings.md` (저장 전 녹음 파일을 번들로 복사 — core-model).
