# SoriDAW

macOS 네이티브(Swift / SwiftUI / AVAudioEngine) 디지털 오디오 워크스테이션.
독자적인 UI를 가진 오픈소스 DAW이며, 특정 상용 제품의 화면이나 에셋을 복제하지 않습니다.

## 1차 범위 (MVP)
- 멀티트랙 타임라인(오디오·악기 트랙, 리전 이동/자르기/길이 조절)
- 오디오 녹음·재생, 메트로놈, 사이클(루프) 구간
- MIDI 피아노롤 편집과 내장 신시사이저
- 믹서(볼륨·팬·뮤트·솔로·미터)와 기본 이펙트(EQ·컴프레서·딜레이·리버브)
- 프로젝트 저장/열기(`.soridaw` 번들), 24-bit WAV 바운스

## 빌드
    swift build
    swift test
    swift run SoriDAW

요구 사항: macOS 14+, Xcode 16+ (테스트에 Swift Testing 사용).

## 구조
`docs/ARCHITECTURE.md`, 협업 규칙은 `AGENTS.md` 참고. 녹음용 앱 번들·권한은 `docs/APP_PACKAGING.md`.

## 라이선스
MIT — `LICENSE` 참고.
