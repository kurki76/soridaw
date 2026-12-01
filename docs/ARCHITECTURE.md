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

## 이펙트 파라미터 (0...1 정규화)
- eq: `lowGain`, `midGain`, `midFreq`, `highGain`
- compressor: `threshold`, `ratio`, `attack`, `release`, `makeup`
- delay: `time`, `feedback`, `mix`
- reverb: `size`, `mix`

## 통합 순서
네 워크스페이스가 동시에 시작한다. `Sources/DAWCore/`의 계약 파일(Models, EngineContract, ProjectStore)이
이미 main에 있으므로 서로를 기다릴 필요가 없다. UI는 `SilentEngine`으로 개발·미리보기한다.
리드는 각 브랜치의 `docs/status/`가 올라오면 main에 병합하고 앱 진입점을 연결한다.
