# arrange-ui 연결 안내 (리드 · editors-ui 참고)

## 리드: 앱 진입점
```swift
@main struct SoriDAWApp: App {
    @State private var store = ProjectStore()
    private let engine = LiveAudioEngine()          // DAWAudio
    var body: some Scene {
        WindowGroup {
            RootView(store: store, engine: engine) {
                DockView(store: store, engine: engine)        // editors-ui
            } inspector: {
                InspectorView(store: store, engine: engine)   // editors-ui (init 시그니처는 editors-ui 확정에 따름)
            }
        }
        .commands { SoriCommands(onOpen: { store = $0 }) }
    }
}
```
- `RootView(store:engine:)`만 쓰면 자리표시 도크/인스펙터가 나온다.
- `store.onChange`가 nil이면 RootView가 `engine.load(project:bundleURL:)`로 연결한다. 앱이 먼저 설정했으면 건드리지 않는다.
- ⌘O로 연 프로젝트는 `onOpen`으로 새 `ProjectStore`가 전달된다. 앱이 교체하면 RootView가 엔진에 다시 로드한다.
- 단일 키 단축키(Space/R/C/K/Delete/Home)는 RootView가 직접 처리한다(텍스트 편집 중 제외). 메뉴에는 제목에만 표기.

## editors-ui: 도크와 피아노롤 열기
- 리전 더블클릭 시 `Notification.Name.soriOpenPianoRoll`이 게시된다. `object`는 `ProjectStore`,
  `userInfo[SoriNotificationKey.regionID]`는 `UUID`. DockView는 이걸 받아 피아노롤 탭으로 전환하면 된다.
- 동시에 `@Environment(ArrangeViewState.self)`의 `pianoRollRegionID`가 설정되고(MIDI 리전일 때), 도크가 펼쳐진다.
  `store.selection.regionIDs`도 그 리전 하나로 바뀐다.
- 색·글꼴·간격 토큰: `SoriColor`, `ThemePalette(scheme)`(Canvas용), `TrackPalette.color(_:)`, `SoriFont`,
  `SoriSpacing`, `SoriRadius`, `SoriLayout`, `.soriPanel()`, `.soriHairline(_:)`. 미터 모양은 `MeterBarShape`(내부)를
  참고만 하고 믹서는 자체 구현.
- 도크 높이는 RootView가 관리한다(`ui.dockHeight`). 도크 내용은 주어진 높이를 꽉 채우도록 만든다.

## core-model 참고
- 트랙 순서 이동 API가 없어 `store.apply("Move Track")`로 처리 중이다. `moveTrack(id:to:)`가 생기면 교체하겠다.
- 왼쪽 끝 트림은 MIDI 노트/오디오 오프셋을 유지하도록 `mutateRegion`으로 처리한다(`resizeRegion`은 내용 보정을 안 함).
- `importAudio(from:toTrack:at:)`가 아직 없어 오디오 파일 드래그 앤 드롭 가져오기는 구현하지 않았다.
