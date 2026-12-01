# core-model 상태

## M3 마무리 라운드 (계약 v3.2) — 완료
브랜치 `zzigee/core-model` · `swift build` / 전체 `swift test` 통과 (DAWCoreTests 271개, 신규 22개). 계약 파일은 수정하지 않음.
- `setPunch(_ settings: PunchSettings)` "Punch Range" (`ProjectStore+Punch.swift`) — 실행 취소 1단계, 결과가 같으면 단계 없음.
  틱은 `0...maxTimelineTick`로 클램프, start > end면 맞바꿈, 같으면 end를 1틱 늘림(타임라인 끝이면 start를 1틱 당김). `isEnabled`는 그대로.
- 저장: `takes[].content`의 절대 경로 오디오도 리전 `content`와 같은 규칙으로 번들 `audio/`에 복사·파일 이름으로 바꿈
  (같은 경로 1회 복사, 리전과 테이크가 매핑 공유, 같은 이름·다른 내용이면 `Pass 2.wav` 식). 이름 충돌로 바뀐 상대 이름도 테이크에 반영.
  `missingAudioFiles`(저장·열기)에 테이크가 가리키는 파일도 포함된다.
- `Take.midiControllers`:
  - 활성화(`setActiveTake`, 전체를 덮는 세그먼트 1개의 `setCompSegments`, `removeTake` 후 자동 활성화, `addTake(makeActive:)`)는
    MIDI 테이크의 컨트롤러를 리전 `midiControllers`로 복사한다(테이크에 없으면 리전 컨트롤러도 비워짐).
  - 테이크가 없던 리전에 첫 `addTake`를 하면 "Take 1"이 리전의 현재 컨트롤러를 가져간다. MIDI 테이크에 준 컨트롤러는 정리(클램프·정렬)해 유지, 오디오 테이크는 비움.
  - `flattenComp`(MIDI): 각 세그먼트 안의 테이크 컨트롤러를 합치고, 세그먼트 시작 직전에 걸려 있던 각 컨트롤러 값을 세그먼트 시작에 다시 넣는다.
  - 분할·`trimRegion`(줄이기/왼쪽 늘리기)·겹침 정리: 테이크 컨트롤러도 리전 컨트롤러와 같은 규칙으로 자르고 옮긴다(새 시작에 유지 값 재삽입).
- 알려진 문제
  - 여러 세그먼트로 컴프된 MIDI 리전의 `midiControllers`는 `setCompSegments`가 바꾸지 않는다(활성 테이크 1개일 때만 복사).
    엔진은 컴프 중에도 리전 컨트롤러를 재생하므로, 평탄화 전에는 세그먼트별 테이크 컨트롤러가 들리지 않는다.
  - 평탄화 시 앞 세그먼트에서 켜진 값(서스테인 등)은 다음 세그먼트 테이크에 그 컨트롤러 이벤트가 없으면 계속 유지된다(기본값으로 되돌리지 않음).
  - `setControllers`/노트 편집은 활성 테이크에 반영되지 않는다(노트와 같은 기존 동작) — 다른 테이크로 바꿨다 돌아오면 리전 편집이 사라진다.
- arrange-ui: `store.setPunch(...)` 후 `store.project.punch`를 엔진 `setPunch`에 넘기면 된다.

## M3 후속 (lead-m3-followups) — 완료
브랜치 `zzigee/core-model` · `swift build` / 전체 `swift test` 통과 (DAWCoreTests 249개, 신규 15개). 계약 파일은 수정하지 않음.
- `setAutomationMode(busID:_:)` "Automation Mode" — 실행 취소 1단계, 같은 값·없는 버스는 단계 없음(계약 v3.1 `Bus.automationMode`).
- `beginAutomationWrite(owner:laneID:mode: nil)`의 기본 모드가 이제 버스 모드도 따른다(latch면 latch, 아니면 touch).
  마스터는 계약에 모드가 없으므로 `.read`로 취급 → touch.
- **컴프 빈 구간 규칙**: 테이크와 컴프 세그먼트가 있던 리전을 자르기(분할·트림·겹침 정리·크기 조정)한 결과 세그먼트가 하나도
  남지 않으면(조각이 빈 구간에만 걸침) 그 조각을 **음소거(`isMuted = true`)**하고 테이크는 유지한다. 삭제하지 않는 이유: 테이크
  데이터를 잃지 않고 다시 컴프할 수 있게. 다시 컴프해도 음소거는 자동으로 풀리지 않는다(사용자가 직접 해제).
  세그먼트가 처음부터 없던 리전(테이크 없음 등)이나 활성 테이크 조각은 영향 없음. (`Region.mutedIfOnlyCompGap(from:)`)
- **열기 시 라우팅 정리**: `ProjectStore.open`이 없는 버스로 가는 센드(그리고 그 센드의 sendLevel 레인)를 지우고, 없는 버스로
  출력하는 트랙을 마스터로 되돌린다. 실행 취소 단계 없음. 맞는 진단 속성이 없어 개수는 보고하지 않는다.
  (`ProjectStore.repairingBusRouting(_:)`)
- editors-ui/arrange-ui: `EditorFocus.busAutomationModes`를 `bus.automationMode` / `setAutomationMode(busID:_:)`로 교체 가능.

## M3 (믹스·편곡 확장) — 완료
브랜치 `zzigee/core-model` · `swift build` / 전체 `swift test` 통과 (DAWCoreTests 234개, 신규 78개). 계약 파일은 수정하지 않음.
모든 편집은 실행 취소 1단계, 값이 그대로면 단계 없음(`onChange`도 없음).

### 공개 API
- 시간 (`MeterMap.swift`, `TimeGrid.swift`)
  - `struct MeterMap(initial:changes:)` — `segments`, `signature(at:)`, `signature(ofBar:)`, `barIndex(at:)`(0부터),
    `startTick(ofBar:)`, `bar(at:) -> Bar{index,startTick,signature,endTick}`, `bars(in: Range<Tick>) -> [Bar]`(눈금자용),
    `position(at:) -> BarBeatTick`, `tick(at: BarBeatTick)`, `snapToBar(_:mode:)`, `snapToBeat(_:mode:)`, `snap(_:grid:mode:)`
  - `Project.meterMap`, `timeSignature(at:)`, `seconds(from:to:)`, `snap(_:grid:mode:)`(마디 기준 격자)
  - `Project.position(at:)`/`tick(at: BarBeatTick)`는 이제 `meterChanges`를 따른다. `ticksPerBar`/`ticksPerBeat`는 첫 박자표 기준 그대로.
  - 마디 기준 격자: 격자선은 각 마디 시작부터 다시 센다(7/8에서 1/4 격자 = 0, 960, 1920, 2880, 다음 마디 3360). 4/4만 있으면 전역 `snap`과 같다.
- 템포·박자 (`ProjectStore+Tempo.swift`)
  - `setTempoChanges(_: [TempoChange])` "Tempo Changes", `addTempoChange(at:bpm:)`(같은 틱은 교체) "Add Tempo Change",
    `removeTempoChange(at:)` "Delete Tempo Change", `moveTempoChange(at:to:bpm: Double? = nil)` "Move Tempo Change",
    `ProjectStore.tempoRange` = 20...300. BPM 클램프, NaN 무시, 틱 0(또는 음수)의 변경은 `tempoBPM`이 된다, 같은 틱은 마지막이 이김.
  - `setMeterChanges(_:)`, `addMeterChange(atBar:_:)`(0부터, 0 이하는 `timeSignature`), `removeMeterChange(atBar:)`. 잘못된 박자표 무시.
  - **템포 규칙**: 템포 맵이 바뀌면(`setTempo` 포함) 오디오 리전은 **시작 틱을 유지**하고(마디 위치 고정, MIDI·마커와 함께 움직임)
    길이(틱)와 컴프 세그먼트 경계를 다시 계산해 **초 길이를 유지**한다. MIDI 리전·오토메이션·마커는 틱 유지.
    박자 변경은 아무것도 움직이지 않는다. 제스처 중 템포 드래그는 제스처 시작 상태에서 다시 계산해 반올림 누적이 없다.
    (지시서의 "start/length 재계산" 중 시작은 일부러 고정 — 시작 초를 유지하면 MIDI 반주와 어긋나기 때문.)
  - 리전 자르기 오프셋, 페이드 클램프, `setRegionFades`, 오디오 가져오기 길이가 이제 템포 맵(리전 위치의 초)을 쓴다.
- 버스·센드·출력 (`ProjectStore+Buses.swift`)
  - `bus(id:)`, `addBus(name: = "") -> UUID`(빈 이름 → "Bus N"), `removeBus(id:)`, `updateBus(id:actionName:_:)`(id 고정, 볼륨 0...2·팬 -1...1 클램프, 빈 이름 무시),
    `renameBus(id:to:)`, `moveBus(id:to:)`
  - 버스 이펙트: `addBusEffect(_: EffectSlot, toBus:at: Int? = nil)`, `removeBusEffect(busID:slotID:)`(그 슬롯 레인도 삭제),
    `moveBusEffect(busID:slotID:to:)`, `updateBusEffect(busID:slotID:actionName:_:)`(id·종류 고정, 파라미터 0...1 클램프)
  - `addSend(trackID:busID:level: = 0.5, preFader: = false) -> UUID?` — 없는 트랙/버스면 nil, 이미 그 버스로 가면 기존 id 반환.
    `setSend(trackID:sendID:level: Double? = nil, preFader: Bool? = nil)`(레벨 0...2), `setSendBus(trackID:sendID:busID:)`,
    `removeSend(trackID:sendID:)`(그 센드 레인도 삭제), `setTrackOutput(id:busID: UUID?)`(nil = 마스터, 없는 버스 거부)
  - `removeBus`: 그 버스로 가는 센드와 그 센드의 오토메이션 레인 삭제, 그 버스로 출력하던 트랙은 마스터로. 순환은 구조상 불가(트랙→버스→마스터).
- 오토메이션 (`ProjectStore+Automation.swift`, `+AutomationWrite.swift`)
  - `enum AutomationOwner { track(UUID), bus(UUID), master }`
  - `automationLanes(owner:)`, `automationLane(owner:laneID:)`, `canAutomate(_:owner:)`
    (트랙: volume/pan/mute/자기 센드/자기 이펙트 슬롯, 버스: volume/pan/mute/자기 이펙트, 마스터: volume만)
  - `addAutomationLane(owner:target:) -> UUID?`(같은 대상 레인이 있으면 그 id), `removeAutomationLane(owner:laneID:)`,
    `setAutomationPoints(owner:laneID:_:)`(틱 클램프, 값 0...1, NaN 제거, 틱 순 안정 정렬 — 같은 틱 두 점 = 수직 점프),
    `addAutomationPoint(owner:laneID:_:)`(같은 틱 교체), `removeAutomationPoints(owner:laneID:in: ClosedRange<Tick>)`,
    `setAutomationLaneEnabled(owner:laneID:_:)`, `setAutomationMode(trackID:_:)`, `removeTrackEffect(trackID:slotID:)`(레인 정리 포함)
  - 쓰기: `beginAutomationWrite(owner:laneID:mode: AutomationMode? = nil) -> Bool`, `writeAutomation(value:at:)`,
    `endAutomationWrite(at: Tick? = nil)`, `cancelAutomationWrite()`, `isWritingAutomation`, `ProjectStore.automationTouchReturnTicks` = 240.
    한 패스 = 실행 취소 1단계 "Write Automation"(내부적으로 제스처). 모드 기본값 = 트랙 모드가 latch면 latch, 아니면 touch.
    쓴 첫~마지막 틱 사이의 원래 점을 대체, 같은 값 연속은 양 끝만 남김, 뒤로 가서 쓰면 그 지점부터 덮어씀.
    touch: 놓으면 240틱 뒤 원래 곡선 값으로 돌아가는 점 추가(원래 점이 있을 때). latch: `endAutomationWrite(at: 정지 위치)`까지 마지막 값 유지.
  - 리전 이동/복사/붙여넣기는 오토메이션을 건드리지 않는다(테스트로 확인).
- 테이크·컴핑 (`ProjectStore+Takes.swift`)
  - `Region.activeTakeID: UUID?`(세그먼트 1개가 리전 전체를 덮을 때), `Region.take(id:)`
  - `addTake(regionID:_: Take, makeActive: = true) -> UUID?` — 종류가 다르거나 id 중복·리전 없음이면 nil. 테이크가 없던 리전은
    현재 content를 먼저 "Take 1"로 만든다. 빈 이름 → "Take N".
  - `setActiveTake(regionID:takeID:)` — 세그먼트 1개로 전체를 덮고 `content`를 그 테이크로(엔진/파형이 컴프를 몰라도 맞게 재생).
  - `setCompSegments(regionID:_:)` — 없는 테이크·길이 0 제거, 리전 길이로 자르기, 배열 뒤쪽이 앞쪽을 덮어씀, 같은 테이크의 맞닿은 구간 병합, 정렬.
  - `renameTake(regionID:takeID:to:)`, `removeTake(regionID:takeID:)`(세그먼트가 모두 사라지면 남은 마지막 테이크를 활성화)
  - `flattenComp(regionID:) -> [UUID]` — MIDI: 각 세그먼트 안에서 시작하는 테이크 노트를 합쳐 한 리전(새 노트 id).
    오디오: 세그먼트마다 리전 하나(빈 구간은 비움, 첫 조각이 원래 id, 오프셋 보정, 처음/끝 조각만 페이드 유지). 테이크·세그먼트 삭제.
  - 리전 편집 공통: 크기 조정으로 길이가 바뀌어도 활성 테이크는 전체를 계속 덮고, 그 외 세그먼트는 길이로 잘린다.
    자르기/겹침 정리는 테이크 내용(오디오 오프셋·MIDI 노트)과 세그먼트를 함께 자른다. 복제·붙여넣기는 테이크 id 유지, 노트 id만 새로.
- MIDI 컨트롤러 (`ProjectStore+Controllers.swift`)
  - `MIDIControlEvent.Kind.valueRange`(피치벤드 -1...1, 나머지 0...1)
  - `setControllers(_:inRegion:kind: = nil)`(kind 지정 시 그 종류만 교체), `addControllers(_:toRegion:)`(같은 종류·같은 틱 교체),
    `removeControllers(kind: = nil, in: ClosedRange<Tick>? = nil, fromRegion:)`. 틱 클램프, 값 클램프, NaN 제거, CC 번호 ≤127, 틱 순 안정 정렬. 오디오 리전은 무시.
  - 자르기·겹침 정리·트림: 구간 안 이벤트를 새 시작 기준으로 옮기고, 잘린 지점 직전의 각 컨트롤러 값(서스테인·벤드 등)을 새 조각의 틱 0에 다시 넣는다.
    복사/잘라내기/붙여넣기/복제는 그대로 옮긴다.
  - `trimRegion(id:start:end:)` "Trim Region" — 내용은 타임라인에 그대로 두고 가장자리만 이동(노트·컨트롤러·세그먼트·테이크·오디오 오프셋 보정).
    줄이기는 자르기와 같은 규칙, 왼쪽 늘리기는 오디오 오프셋이 0 아래로 가지 않는 데까지.

### 다른 워크스페이스 참고
- arrange-ui: 왼쪽 가장자리 트림은 `RegionEdits.moveLeftEdge` + `mutateRegion` 대신 `store.trimRegion(id:start:end:)`를 쓰면
  컨트롤러·테이크·컴프·템포 맵까지 맞게 처리된다(현재 UI 경로는 컨트롤러/테이크를 옮기지 않음).
- 이펙트 슬롯 삭제는 `removeTrackEffect`/`removeBusEffect`를 쓰면 그 슬롯을 가리키는 레인도 함께 지워진다(`updateTrack`로 지우면 레인이 남음).
- 엔진: 오디오 리전 길이는 템포 변경 후 초 길이와 맞지만, `fadeIn/OutSeconds`·`offsetSeconds`는 초 단위 그대로다.

### M3 알려진 문제
- ~~컴프 빈 구간만 남은 조각이 `content`를 재생~~ → M3 후속에서 음소거로 해결.
- 템포 변경을 별도 단계로 여러 번 하면 단계마다 최대 0.5틱 반올림 오차가 쌓일 수 있다(제스처 안에서는 없음).
- ~~열기 시 라우팅 무결성 미검사~~ → M3 후속에서 해결.

## M2 (녹음·편집 기본기) — 완료
브랜치 `zzigee/core-model` · `swift build` / `swift test` 통과 (DAWCoreTests 156개, 신규 49개). 계약 파일은 수정하지 않음.

### 공개 API (모두 실행 취소 1단계, 값이 그대로면 단계 없음)
- `ProjectStore+Recording.swift`
  - `setTrackInput(id: UUID, _ input: TrackInput)` — 오디오 트랙만, 음수 채널 → 0. 액션 "Track Input"
  - `setInputMonitoring(id: UUID, _ isOn: Bool)` — 오디오 트랙만. "Monitor Input" / "Stop Monitoring Input"
  - `setCountIn(bars: Int)` — 0...`ProjectStore.maxCountInBars`(4)로 클램프. "Count-In"
  - `setRegionFades(id: UUID, fadeIn: Double, fadeOut: Double)` — 오디오 리전만. 음수·NaN·무한대 → 0,
    합이 리전 길이(초)를 넘으면 비율대로 축소. "Region Fades"
- `ProjectStore+Markers.swift`
  - `addMarker(name: String, at: Tick) -> UUID` (@discardableResult; 빈 이름 → "Marker N", 위치 클램프)
  - `renameMarker(id:to:)`(빈 이름 무시), `moveMarker(id:to:)`, `removeMarker(id:)`
  - `nextMarker(after: Tick) -> Marker?`, `previousMarker(before: Tick) -> Marker?` (엄격한 비교, 틱 순서·같은 틱은 삽입 순서)
  - `sortedMarkers: [Marker]`, `marker(id:) -> Marker?`
- `ProjectStore+Clipboard.swift`
  - `struct RegionClipboard { items: [Item]; isEmpty; length }`, `Item { region (start는 가장 앞 리전 기준), trackKind, laneOffset }`
  - `copyRegions(ids: Set<UUID>) -> RegionClipboard` — 프로젝트 변경 없음
  - `cutRegions(ids: Set<UUID>) -> RegionClipboard` (@discardableResult) — 복사 + 삭제가 한 단계("Cut Region(s)")
  - `pasteRegions(_:toTrack: UUID, at: Tick) -> [UUID]` (@discardableResult) — 새 리전·노트 id, 상대 위치 보존,
    붙여 넣은 리전이 겹침에서 이기고 선택이 됨. 한 트랙에서 복사한 것은 모두 대상 트랙으로,
    여러 트랙에서 복사한 것은 트랙 간격(lane)을 유지해 대상 트랙 아래로. 레인이 없거나 종류가 다르면 건너뜀.
- 페이드 보존: 자르기 → 왼쪽 fadeIn / 오른쪽 fadeOut 유지(각 조각 길이로 클램프). `resizeRegion`·`mutateRegion`
  공통: 왼쪽 가장자리만 움직이면 fadeIn을, 오른쪽만 움직이면 fadeOut을 먼저 줄이고, 둘 다면 비율 축소.
  (arrange-ui의 왼쪽 트림 `mutateRegion` 경로에도 그대로 적용됨.) MIDI 리전의 페이드는 항상 0.
- `save(to:)`: `file`이 `/`로 시작하는 오디오 리전의 파일을 번들 `audio/`로 복사하고 파일 이름으로 바꾼다
  (같은 경로는 1회만 복사, 같은 이름·같은 내용이면 재사용, 다르면 `Take 2.wav` 식). 이미 대상 `audio/` 안이면 복사 없이
  이름만 바꿈. 원본은 지우지 않음. 바꾸기는 undo 기록에 남지 않음(기존 이름 변경과 동일).
- 테스트: v1 문서를 열어 그대로 저장하면 v2 키(`markers`, `countInBars`, `fadeIn/OutSeconds`, `input`, `isInputMonitored`)가 기록되지 않음.

### M2 알려진 문제
- 겹침 정리(다른 리전에 덮여 잘린 경우)는 자르기와 같은 규칙: 잘린 가장자리의 페이드는 사라진다.
- (M3에서 해결) 템포를 바꾸면 오디오 리전 초 길이가 유지되고 페이드도 다시 클램프된다.
- 절대 경로 파일이 없거나 폴더면 경로를 그대로 두고 `missingAudioFiles`에 절대 경로로 보고한다.
- 저장으로 바뀐 절대 경로는 undo 스냅샷에서는 옛 경로를 가리킨다(원본 파일이 남아 있으면 재생에는 문제 없음).
- 시스템 대지(NSPasteboard) 연동은 하지 않았다(UI가 `RegionClipboard` 값을 보관).

## M1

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
- (M3에서 해결) 템포 변경 시 오디오 리전 길이(틱)를 다시 계산한다.
