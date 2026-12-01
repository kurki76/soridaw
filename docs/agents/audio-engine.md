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
