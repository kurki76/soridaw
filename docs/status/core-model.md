# core-model 상태

브랜치: `zzigee/core-model` · `swift build` / `swift test` 통과 (DAWCoreTests 103개)
DAWCore 라인 커버리지 98.8%, 리전 커버리지 96.4% (신규 파일 라인 94–100%, `swift test --enable-code-coverage`)

계약 파일(`Models.swift`, `EngineContract.swift`)은 수정하지 않았다. `ProjectStore.swift`는 기존 공개
시그니처를 모두 유지한 채 구현만 바꾸고 API를 추가했다.

## 완료

### 1. 실행취소 그룹화
- `UndoManager.groupsByEvent = false`, 커밋마다 명시적 undo 그룹 → 런루프와 무관하게 한 편집 = 한 단계.
- `beginGesture(_:)` / `endGesture()` / `cancelGesture()` / `isInGesture`. 중첩 허용(바깥 이름 사용).
  제스처 중 편집은 즉시 반영되고 `onChange`도 호출되지만 undo는 끝날 때 한 번만 등록.
- `undo()` / `redo()` / `canUndo` / `canRedo` 편의 API (열린 제스처를 먼저 닫음).
- 제스처 중 `undoManager.undo()`를 직접 호출해도 제스처를 폐기해 상태가 덮어써지지 않음. 저장 시 열린 제스처는 먼저 닫음.
- 커밋·undo 후 사라진 트랙/리전을 `selection`에서 자동 정리.

### 2. 편집 API (`ProjectStore+Editing.swift`, `ProjectStore+Notes.swift`)
- 트랙: `renameTrack(id:to:)`, `setTrackColor(id:colorIndex:)`(0..<8로 래핑), `moveTrack(id:to:)`,
  `moveTracks(fromOffsets:toOffset:)`(SwiftUI `onMove` 의미).
- 리전: `duplicateRegion(id:)`, `duplicateRegions(ids:)`(블록 유지, 선택을 사본으로), `moveRegions(ids:by:)`,
  `setRegionMuted(ids:_:)`, `renameRegion(id:to:)`, `resolveOverlaps(keeping:)`.
- 노트: `quantize(regionID:grid:noteIDs:strength:)`(절대 타임라인 그리드 기준), `quantizeLengths`,
  `moveNotes(ids:inRegion:by:pitch:)`, `setNoteLength`, `resizeNotes`, `setVelocity`, `adjustVelocity`,
  `addNotes`, `deleteNotes`, 범용 `editNotes(regionID:ids:actionName:_:)`. 결과는 항상 범위 보정
  (pitch 0–127, velocity 1–127, start ≥ 0, length ≥ 1).
- 겹침 규칙 `OverlapPolicy` (`store.overlapPolicy`, 기본 `.trimUnderlying`): 추가·이동·크기조절·복제된 리전이
  이기고, 같은 트랙의 가려진 리전은 앞/뒤 잘림, 감싸면 둘로 분할, 완전히 덮이면 삭제. 오디오 오프셋·MIDI 노트
  위치를 보정. 제스처 중에는 끝날 때 한 번만 정리(드래그로 지나간 리전이 망가지지 않음). `.allow`로 끌 수 있음.
- `setTempo`/`setMasterVolume`은 NaN·무한대를 무시, `setTimeSignature`는 잘못된 박자(분모가 2의 거듭제곱이 아님 등)를 무시.

### 3. 오디오 가져오기 (`ProjectStore+Audio.swift`, `AudioFileInfo.swift`)
- `importAudio(from:toTrack:at:)` — WAV/AIFF/AIFC/CAF(PCM) 헤더를 직접 파싱해 길이를 얻음(AVFoundation 없음).
- `importAudio(from:toTrack:at:durationSeconds:)` — 길이를 호출자가 초 단위로 넘기는 오버로드(MP3/M4A 등).
- `audio/`로 복사, 이름 충돌 시 `Take 2.wav` 식으로 고유화, 이미 `audio/` 안에 있는 파일은 재사용. 반환값은 리전 id.

### 4. 저장/열기
- `ProjectStoreError`(LocalizedError): 번들 없음, project.json 없음, 손상, 지원하지 않는 formatVersion, 파일 URL 아님,
  트랙 없음/오디오 트랙 아님, 오디오 파일 없음/형식 미지원, 잘못된 길이, 파일 작업 실패.
- 열기: `formatVersion`만 먼저 디코드해 검사(1…`supportedFormatVersion`) → 이후 전체 디코드.
- 첫 저장 이전의 임시 스테이징 번들(`audio/`) → 번들로 이전. 스테이징은 복사 후 저장이 성공해야 지워지므로 실패해도 오디오가 남는다.
- 다른 위치로 저장(Save As) 시 이전 번들의 `audio/` 전체를 복사(undo 기록만 참조하는 파일 보존).
- 대상에 같은 이름·다른 내용의 파일이 있으면 `Take 2.wav` 식으로 복사하고 리전 참조를 바꾼다(같은 내용이면 건너뜀).
- project.json의 오디오 파일 이름이 `audio/` 밖을 가리키면(`../`, `/`, 숨김 파일) 파일을 건드리지 않고 누락으로 보고.
- `missingAudioFiles`에 누락 파일 보고. project.json은 atomic 쓰기.

### 5. 시간 유틸 (`TimeGrid.swift`)
- `Grid`: 1/1…1/32 + 셋잇단(1/1T…1/32T), `ticks`, `label`("1/8T").
- `snap(_:grid:mode:)` / `snap(_:step:mode:)` (`.nearest` / `.floor` / `.ceiling`, 음수 지원).
- `BarBeatTick`(1-based, 문자열 파싱 "3.2.480"), `TimeSignature/Project.position(at:)`, `tick(at:)`,
  `ticksPerBeat`, `ticksPerBar`, `isValid`.

### 견고성
- 타임라인 위치/길이는 `0...maxTimelineTick`(2^40)으로 제한, 큰 델타는 트랩 대신 포화 연산.
- `BarBeatTick` 파싱·변환, `snap`은 극단값에서 포화. 오디오 헤더 파서는 악성 청크 크기에도 트랩하지 않음.
- 가져오기 길이는 24시간(`maxImportDurationSeconds`) 이하만 허용.
- 코드 리뷰 에이전트 검토 결과(오버플로, 경로 탈출, 이름 충돌, 저장 실패 시 스테이징 손실, 제스처 중 직접 undo) 모두 수정 + 회귀 테스트.

## 통합 시 참고 (리드 / 다른 워크스페이스)
- **엔진 연결**: `engine.load(project:bundleURL:)`에 `store.bundleURL` 대신 **`store.workingBundleURL`**을 넘기면
  저장 전 가져오기·녹음한 오디오도 재생된다(저장 시 자동으로 번들로 이동). 녹음 파일도 이 경로의 `audio/`에 쓰면 된다.
- **UI 드래그**: 드래그 시작에 `beginGesture("Move Region")`, 끝에 `endGesture()`, Esc에 `cancelGesture()`.
- **메뉴 Undo/Redo**: `store.undo()` / `store.redo()`, 메뉴 제목은 `store.undoManager.undoActionName`.
- `moveRegion`이 다른 종류의 트랙으로 갈 수 없을 때 이제 트랙은 유지하고 시작 위치만 적용한다(이전에는 무시).
- `splitRegion`의 오른쪽 조각은 이제 원본 바로 뒤에 삽입되고 노트 id가 새로 발급된다.

## 미완료 / 알려진 문제
- 가변 패킷 CAF, RF64 WAV, 압축 포맷은 헤더 길이 파싱 불가 → `unsupportedAudioFormat`; 길이 지정 오버로드 사용.
- undo로 지워진 가져오기 리전의 오디오 파일은 redo를 위해 남겨 둔다(번들 정리 기능 없음).
- 저장 중 이름 충돌로 파일명이 바뀌면 현재 프로젝트만 갱신되고 undo 기록의 스냅샷은 옛 이름을 가리킨다
  (그 단계로 되돌리면 대상 번들의 같은 이름 파일이 재생될 수 있음). 새 번들에 저장할 때는 발생하지 않는다.
- MIDI 리전을 자르거나 나눌 때 시작이 남는 노트는 원래 길이를 유지해 리전 끝을 넘을 수 있다(엔진이 리전 끝에서 note-off 해야 함).
- 스테이징 번들은 저장하지 않고 앱을 끄면 임시 폴더에 남는다(OS가 정리).
- 템포 변경 시 기존 오디오 리전 길이(틱)는 그대로라 실제 오디오 길이와 어긋날 수 있다(MVP 단일 템포 전제).
