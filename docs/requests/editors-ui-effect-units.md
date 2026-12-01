# 요청: 이펙트 0...1 파라미터의 단위 매핑 확정 (editors-ui → 리드, audio-engine 참고)

`docs/ARCHITECTURE.md`에는 파라미터 이름만 있고 0...1 값이 어떤 단위로 대응하는지가 없다.
인스펙터는 아래 표로 값을 표시한다(`Sources/DAWUI/Inspector/EffectParameters.swift`).
엔진(audio-engine)이 같은 매핑을 쓰지 않으면 화면 수치와 실제 소리가 어긋나므로,
리드가 이 표(또는 수정본)를 ARCHITECTURE.md에 넣어 계약으로 삼아 주길 요청한다.

| 이펙트 | 키 | 단위 | 범위 (0 → 1) | 곡선 | 기본값(정규화) |
|---|---|---|---|---|---|
| eq | lowGain / midGain / highGain | dB | -12 → +12 | 선형 (0.5 = 0 dB) | 0.5 |
| eq | midFreq | Hz | 200 → 8000 | 로그 | 0.5 (≈1265 Hz) |
| compressor | threshold | dB | -40 → 0 | 선형 | 0.5 (-20 dB) |
| compressor | ratio | :1 | 1 → 20 | 로그 | 0.37 (≈3:1) |
| compressor | attack | ms | 0.1 → 200 | 로그 | 0.5 |
| compressor | release | ms | 10 → 3000 | 로그 | 0.5 |
| compressor | makeup | dB | 0 → 24 | 선형 | 0 |
| delay | time | ms | 1 → 2000 | 로그 | 0.8 |
| delay | feedback | % | 0 → 95 | 선형 | 0.4 |
| delay | mix | % | 0 → 100 | 선형 | 0.3 |
| reverb | size | % | 0 → 100 | 선형 | 0.5 |
| reverb | mix | % | 0 → 100 | 선형 | 0.3 |

- 로그 곡선: `value = lo * (hi/lo)^n`.
- 키가 없는 슬롯은 기본값으로 표시한다. 믹서에서 새로 추가하는 슬롯은 모든 키를 기본값으로 채워 저장한다.
- 표가 바뀌면 `EffectParameterSpec.specs(for:)` 한 곳만 고치면 된다.
