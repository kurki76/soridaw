# audio-engine

소유: `Sources/DAWAudio/`, `Tests/DAWAudioTests/`

## 목표
`AudioEngineControlling`을 구현한 `public final class LiveAudioEngine`(AVAudioEngine 기반).
1. 그래프: 트랙마다 소스(오디오 = AVAudioPlayerNode, 악기 = AVAudioSourceNode 신스) → 이펙트 체인 → 트랙 믹서(볼륨·팬) → 마스터.
   `load(project:bundleURL:)`은 이전 프로젝트와 비교해 바뀐 부분만 갱신(볼륨·팬·뮤트·솔로는 재생 중 끊김 없이).
2. 트랜스포트: 샘플 정확도의 재생/정지/탐색, 사이클 루프, 메트로놈(박자 강세). `transport.position`은 렌더 시간 기준.
3. 오디오 리전: 파일을 `offsetSeconds`부터 리전 길이만큼 스케줄. 탐색·루프 시 재스케줄.
4. 신시사이저: `SynthPatch`(파형·ADSR·로우패스) 16보이스 폴리포니. 렌더 블록 안에서 할당·락 금지. MIDI 리전 시퀀싱은 샘플 오프셋으로.
5. 이펙트: `EffectKind` → AVAudioUnitEQ / 컴프레서(AUDynamicsProcessor) / AVAudioUnitDelay / AVAudioUnitReverb.
   0...1 파라미터 매핑은 `docs/ARCHITECTURE.md` 표를 따른다.
6. 녹음: 입력 탭 → `<bundle>/audio/`(번들이 없으면 임시 폴더)에 WAV 기록, 입력 지연 보정, 악기 트랙은 noteOn/Off를 MIDI 리전으로.
   마이크 권한 거부 시 `EngineError.microphonePermissionDenied`.
7. 미터: 트랙·마스터 피크(탭, 락 없는 전달).
8. 바운스: 오프라인 수동 렌더링 모드로 24-bit WAV.
9. 테스트: 오프라인 렌더로 검증(사인 신스 주파수, 뮤트/솔로, 볼륨 게인, 리전 시작 위치, 바운스 길이). 하드웨어 입력이 필요한 테스트는 건너뛰기 처리.
끝나면 `docs/status/audio-engine.md` 작성.

## M2 (녹음·편집 기본기) — `docs/ROADMAP.md`, 계약 v2는 `docs/ARCHITECTURE.md`
시작 전: 리드가 이력을 다시 써서 커밋 해시가 바뀌었다. 자기 브랜치를 `main`으로 맞춘 뒤 시작한다.
1. 이펙트 매핑을 ARCHITECTURE.md 표(범위·곡선·기본값)와 정확히 맞추고 테스트로 고정. `EffectMapping.defaults`도 표 값으로.
2. 디스토션: 리드의 임시 구현(`wetDryMix = 0`)을 교체. drive = 입력 이득, tone = 출력 로우패스, mix, output.
   오프라인 렌더 테스트(drive 0 + mix 0이면 원음, drive를 올리면 고조파 증가).
3. 입력 장치: CoreAudio로 입력 장치 목록(`inputDevices`, 장치 변경 시 갱신), `selectInputDevice(id:)`
   (입력 유닛의 현재 장치 변경, nil = 시스템 기본), 사라진 장치는 `inputDeviceUnavailable`로 알리고 기본 장치로 돌아간다.
4. 트랙 입력 채널: `Track.input`에 따라 모노(`firstChannel`) 또는 스테레오(두 채널) WAV를 쓴다. 장치 채널 수를 넘으면 채널 0으로.
5. 입력 모니터링: 녹음 대기 + `isInputMonitored`인 오디오 트랙은 입력을 그 트랙 스트립(이펙트·볼륨·팬)으로 실시간 출력.
   녹음 대기 중인 오디오 트랙의 `meter(for:)`는 입력 레벨.
6. 카운트인: `startRecording()` 시 `project.countInBars`마디 메트로놈을 먼저 울리고 그동안 `transport.isCountingIn = true`.
   녹음 시작 위치와 길이는 카운트인을 제외해 계산.
7. 페이드: 오디오 리전 재생·바운스에 선형 페이드 인/아웃 적용(렌더 테스트로 검증).
8. `waveformPeaks(file:)`(백그라운드 계산, 파일+수정 시각 키로 캐시, 버킷당 256프레임 권장), `audioFileDuration(at:)`.
9. 위 기능을 `LiveAudioEngine`에 구현하면 `EngineContract.swift`의 임시 기본 구현 삭제를 리드에게 요청한다.

## M3 (믹스·편곡 확장) — `docs/milestones/M3.md`, 계약 v3는 `docs/ARCHITECTURE.md` "계약 v3 추가분"
시작 전 자기 브랜치를 `main`으로 맞춘다. 실시간 규칙(렌더 스레드에서 할당·락 금지)은 그대로.
1. 버스 그래프: 버스마다 믹서 + 이펙트 체인 → 마스터. 트랙 `outputBusID`, 센드(프리/포스트 페이더, 레벨). `meter(for: busID)`.
2. 오토메이션 재생: 블록(≤ 256 프레임) 단위로 볼륨·팬·뮤트·센드·이펙트 파라미터 적용. 보간은 DAWCore의
   `automationValue(lane:at:)`(core-model이 추가)와 같은 규칙(linear/hold). 모드 off면 무시. 바운스에도 적용.
3. 템포 맵: 재생 위치·메트로놈·MIDI 시퀀싱·오디오 리전 스케줄을 `Project.seconds(at:)`/`tick(at:)` 기반으로. 박자 변경 시 메트로놈 강세.
4. 펀치: `setPunch`, 펀치 구간 안에서만 기록(오디오·MIDI). 사이클 녹음: 한 바퀴마다 같은 리전에 새 `Take`를 쌓고
   `stopRecording()`이 테이크가 든 리전을 돌려준다. 컴핑 재생: `compSegments`가 있으면 세그먼트별 테이크를 재생, 경계에 짧은 크로스페이드(5 ms).
5. 이펙트: 리드 임시 구현(바이패스 EQ)을 실제 chorus·limiter·gate로 교체, 표 매핑, 렌더 테스트.
6. MIDI 컨트롤러: `controlChange` 라이브 입력 + `Region.midiControllers` 재생. 신스: CC64 서스테인, CC1 → 필터 컷오프 변조, 피치벤드 ±2반음, 녹음 중 CC 기록.
7. 내보내기: `bounce(…format:normalize:)`(wav 16/24/32f, aiff, caf, m4a AAC), `bounceStems`. 정규화 = 피크 -0.3 dBFS.
8. 구현 후 `EngineContract.swift`의 임시 v3 기본 구현 삭제를 리드에게 요청.
