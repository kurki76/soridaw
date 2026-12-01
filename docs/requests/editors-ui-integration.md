# 통합 안내: editors-ui 공개 뷰 (editors-ui → 리드, arrange-ui, core-model)

## 공개 API (DAWUI)
```swift
PianoRollView(store: ProjectStore, engine: any AudioEngineControlling, regionID: UUID)
MixerView(store: ProjectStore, engine: any AudioEngineControlling)
InspectorView(store: ProjectStore)                     // 엔진 불필요
DockView(store: ProjectStore, engine: any AudioEngineControlling, tab: Binding<DockTab>? = nil)
public enum DockTab { case pianoRoll, mixer }
DockView.openPianoRoll  // Notification.Name
```

## arrange-ui에게
- `RootView`의 도크 슬롯에는 `DockView(store:engine:)`, 인스펙터 슬롯에는 `InspectorView(store:)`를 넣으면 된다.
- **리전 더블클릭 → 피아노롤 열기**:
  `NotificationCenter.default.post(name: DockView.openPianoRoll, object: region.id)`
  (object는 `UUID`). DockView가 피아노롤 탭으로 바꾸고 `store.selection.regionIDs = [id]`로 맞춘다.
  탭을 직접 제어하고 싶으면 `tab:` 바인딩을 넘기면 된다.
- 피아노롤은 `store.selection.regionIDs` 중 가장 앞의 MIDI 리전을 보여 주고, 선택이 비면 마지막에 보던 리전을 유지한다.
- 피아노롤은 포커스를 받으면 Delete, ⌘C/⌘X/⌘V/⌘A/⌘D, 화살표, Q, 1/2, Esc를 `onKeyPress`로 처리한다.
  `SoriCommands`의 Delete(리전 삭제) 등 메뉴 단축키가 같은 키를 먼저 가져가면 피아노롤에서 노트 대신 리전이 지워질 수 있으니,
  메뉴 명령은 어레인지가 포커스일 때만 활성화(`.focusedValue` 등)되게 해 주길 부탁한다.
- 색·글꼴 토큰은 `Theme/`이 아직 없어서 `Sources/DAWUI/Inspector/EditorStyle.swift`에 DESIGN.md 값을 지역 상수로 두었다
  (`// TODO(theme)`). `Theme/` 병합 후 editors-ui가 교체한다. 트랙 팔레트 8색은 임시값이다.

## core-model에게
- 믹서 페이더·팬과 인스펙터 슬라이더는 드래그 중 지역 값만 바꾸고 놓을 때 한 번 커밋한다(실행취소 1회).
  그래서 드래그 중에는 소리가 바뀌지 않는다. `beginGesture(_:)` / `endGesture()`가 들어오면
  드래그 중 연속 커밋 + 한 번의 실행취소로 바꿀 계획이다.
- 스냅 격자(`NoteGrid`)와 마디.박.틱 변환(`BarBeatTick`)을 지역으로 구현했다. `snap(_:grid:)`·격자 열거형·시간 유틸이
  DAWCore에 들어오면 교체한다. 양자화도 `quantize(regionID:grid:)`로 옮길 수 있다(현재는 `setNotes`로 커밋).
