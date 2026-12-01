# arrange-ui 상태

## M3 마무리 라운드 (계약 v3.2) — 완료
브랜치 `zzigee/arrange-ui` (main `26d2d9b` 기준). `swift build` / 전체 `swift test` 통과.
계약 파일·다른 워크스페이스 경로는 수정하지 않음. Theme은 추가만(`SoriLayout.busSectionHeaderHeight`, `busSectionMaxVisibleLanes`).

### 완료
1. **버스·마스터 오토메이션 레인** — 트랙 아래 접이식 "버스·마스터" 영역(`ArrangeBusAutomationSection`).
   제목줄 클릭 = 펼치기/접기, `+` 메뉴 = 마스터(볼륨)·버스별(볼륨/팬/뮤트/이펙트 파라미터) 레인 추가. 마스터 레인 먼저, 버스 순서대로.
   레인 3개까지 보이고 그 이상은 영역 안에서 세로 스크롤, 가로 스크롤·줌은 타임라인과 공유.
   편집은 트랙 레인과 같은 코드(`AutomationLaneEdit`: 클릭 = 점 추가, 드래그 = 이동(놓을 때 1단계), 더블클릭 = 삭제,
   빈 곳 드래그 = 구간 선택 → Delete/우클릭 지우기, 우클릭 곡선 직선/유지). 그리기도 공용(`AutomationLanePainter`).
   `AutomationSelection`은 이제 `owner: AutomationOwner`를 가짐(`trackID`는 트랙일 때만 값이 있는 계산 속성, `init(trackID:…)` 유지).
2. **트랙 헤더 팬**(`TrackHeaderPanControl`, 볼륨 슬라이더 오른쪽) — 좌우 드래그, 더블클릭 = 가운데, 접근성 조절 동작.
   터치/래치면 볼륨과 같은 규칙으로 팬 레인에 쓰기(정적 팬은 그대로). 쓰기 API를 일반화:
   `SoriSession.beginAutomationWrite(owner:target:)` / `writeAutomation(value:)` / `releaseAutomationWrite()`
   (볼륨·팬 래퍼 유지, 버스는 `bus.automationMode`, 마스터는 모드 없음 → false). editors-ui 믹서 컨트롤도 같은 API를 쓰면 된다.
3. **래치 자동 종료** — 재생 중 손을 뗀 래치 패스는 `ui.isLatchPassHeld`. `RootView`가 그동안만 약 30 Hz로 트랜스포트를 확인해
   `isPlaying`이 스스로 false가 되면(곡 끝 등) `closeLatchPassIfStopped()`로 그 위치에서 닫는다. 정지 상태에서 잡고 있는 패스는 건드리지 않음.
4. **펀치 저장** — 펀치는 `project.punch`가 원본(`ui.punch` 제거, `SoriSession.punch`로 읽기). 변경은 실행 취소 1단계,
   프로젝트 열기/바꾸기와 `project.punch` 변경(실행 취소 포함) 때 `engine.setPunch` 호출(`syncEnginePunch`).
   v3.2 기본값(끔, 0…16박)은 "미설정"으로 보고 눈금자에 그리지 않으며, 켤 때 사이클 구간 → 없으면 재생헤드부터 4마디.
5. 테스트: `ArrangeBusAutomationTests`(신규 12개), `ArrangePunchTests` 갱신·추가(저장·실행 취소·왕복·엔진 전달).

### 리드가 확인할 것
- **core-model `setPunch` 대기**: 이 브랜치에는 `ProjectStore.setPunch(_ settings: PunchSettings)`가 아직 없어
  `ProjectStore.arrangeSetPunch(_:)` 어댑터(`Sources/DAWUI/Arrange/PunchRange.swift`)가 `apply("Set Punch")` 1회로 대신한다.
  core-model 병합 후 어댑터 본문을 `setPunch(settings)`로 바꾸면 끝(호출부는 모두 어댑터를 거침).
- editors-ui: 버스 오토메이션 모드 메뉴는 믹서 쪽(`bus.automationMode`) — 어레인지 버스 레인에는 모드 메뉴를 두지 않음.

### 알려진 문제 / 미완료
- 버스·마스터 레인 영역의 세로 스크롤은 SwiftUI `ScrollView`(트랙 영역의 가상 스크롤과 별개).
- 팬 컨트롤은 트랙 높이 54pt 이상일 때만 보임(볼륨 줄과 같음).
- 레인 대상 변경 API가 없어 "대상 바꾸기" 대신 새 레인 추가 + 삭제(M3와 동일).

## M3 (믹스·편곡 확장) — 완료
브랜치 `zzigee/arrange-ui` (main `780bb44` 기준). `swift build` / 전체 `swift test` 통과
(DAWUITests XCTest 70개 — arrange-ui 신규 29개, + editors-ui Swift Testing 66개 / DAWCore 234 / DAWAudio 105(2 skip) / SoriDAW 5).
계약 파일·다른 워크스페이스 경로는 수정하지 않음. Theme은 추가만(`ColorToken` 3개, `SoriLayout` 상수 3개).

### 완료
1. **오토메이션 레인** — 트랙 블록이 가변 높이(`LaneLayout(subRows:)`: 메인 레인 + 테이크 줄 + 오토메이션 레인).
   트랙 헤더의 곡선 버튼(클릭: 보기/숨기기, 길게/우클릭: 대상 추가 메뉴 — 볼륨·팬·뮤트·센드·이펙트 슬롯별 파라미터),
   레인 헤더(대상 이름·점 개수·켜기/끄기 `A`·삭제). 빈 곳 클릭 = 점 추가(스냅, 앞 점의 곡선을 이어받음), 점 드래그 = 시간·값 이동
   (이웃 점 사이로 제한, 놓을 때 `setAutomationPoints` 1단계), 점 더블클릭 = 삭제, 빈 곳 드래그 = 구간 선택 → Delete/우클릭으로
   `removeAutomationPoints(in:)`. 곡선은 우클릭 "곡선: 직선 / 유지(계단)"(점 또는 구간). 점 모양으로 곡선 구분(원=직선, 사각=유지),
   선택한 점은 값 표시(dB·L/R·뮤트·이펙트 단위). 꺼진 레인은 점선.
   트랙 헤더 오토메이션 모드 메뉴(끔/읽기/터치/래치). 터치·래치에서 헤더 볼륨 슬라이더를 움직이면
   `beginAutomationWrite`→`writeAutomation(재생헤드 위치)`→`endAutomationWrite` (볼륨 레인 없으면 생성, 정적 볼륨은 그대로).
   래치는 재생 중 놓아도 패스를 열어 두고 정지(스페이스/정지 버튼) 시 그 위치에서 끝낸다.
2. **템포·박자 레인**(눈금자 위, 위 줄 박자·아래 줄 템포) — 빈 곳 더블클릭/우클릭으로 추가, 깃발 드래그로 이동(템포: 스냅, 박자: 마디 단위),
   더블클릭 팝오버로 BPM/박자 편집·삭제(시작 값은 `setTempo`/`setTimeSignature`).
   눈금자·그리드·스냅·마디 표시가 `Project.meterMap`을 따른다(`SnapGrid.snap(_:in:)`, `GridLines`, `MusicalPosition(tick:project:)`).
3. **펀치** — 눈금자 빨간 막대(꺼짐=점선). ⌥ 드래그로 구간 지정(켜짐), 막대 양끝/몸통 드래그로 조절·이동. 트랜스포트 펀치 버튼.
   상태는 `ArrangeViewState.punch`(UI 소유)이고 바뀔 때마다 `engine.setPunch` 호출 — 엔진 기본 no-op에서도 UI는 동작.
4. **테이크·컴핑** — 리전 헤더에 "▸ N 테이크 · 컴프" 표시, 우클릭 "테이크 펼치기/접기·활성 테이크·테이크 삭제·컴프 평탄화".
   펼친 리전은 트랙 아래 테이크 줄(파형/노트 미니어처, 재생되는 구간 강조, 활성 테이크 ●). 테이크 줄 드래그 = 그 테이크로 컴프 구간
   칠하기(`setCompSegments`, 뒤가 앞을 덮음), 더블클릭 = 활성 테이크(`setActiveTake`), 평탄화 = `flattenComp`.
5. **출력 버스 표시** — 헤더 "→ 마스터/버스명" 메뉴(`setTrackOutput`). **내보내기 대화상자**(⌘B, 파일 메뉴 "내보내기…") —
   WAV 16/24/32f, AIFF 16/24, CAF, M4A 256k / 곡 전체·사이클·펀치·마디 지정 / 정규화 / 트랙별 스템(트랙 선택).
   엔진 오류(미구현 형식·스템 포함)는 기존 알림으로 표시. `SoriSession.bounce()`는 대화상자를 여는 별칭으로 남김.
6. 리드 후속 요청: 왼쪽 끝 트림 → `store.trimRegion(id:start:end:)`(`RegionEdits.moveLeftEdge` 삭제).
   이펙트 슬롯 삭제는 arrange-ui 경로에 없음(인스펙터/믹서 = editors-ui) — 해당 없음.
7. 테스트: `ArrangeMeterTests`, `ArrangeAutomationTests`, `ArrangeTempoLaneTests`, `ArrangePunchTests`, `ArrangeTakeTests`, `ArrangeExportTests`.
   오프스크린 렌더(다크)로 오토메이션 레인·테이크 줄·템포/박자·펀치 표시 확인.

### 리드가 연결/확인할 것
- `RootView`가 내보내기 시트를 띄움(`ui.isExportPresented`). 앱 쪽 추가 작업 없음. `docs/DESIGN.md`의 "⌘B 바운스" 문구는 "내보내기"로 갱신 필요(리드 소유).
- audio-engine의 `setPunch`/`bounce(format:normalize:)`/`bounceStems` 구현이 들어오면 UI는 그대로 동작(지금은 m4a 등·스템이 오류 알림).
- 오토메이션 대상 이름·값 표시는 editors-ui의 `EffectParameterSpec`/`EffectKind.displayName`(Inspector)을 읽기 전용으로 사용 — 이름 변경 시 함께 확인.

### 알려진 문제 / 미완료
- ~~오토메이션 편집은 트랙 레인만~~ → 마무리 라운드에서 버스·마스터 영역 추가.
- 레인 대상 변경 API가 없어 "대상 바꾸기" 대신 새 레인 추가 + 삭제.
- 터치/래치 쓰기는 헤더 볼륨 슬라이더만(팬·센드 등은 editors-ui 믹서 컨트롤에서 같은 `SoriSession.begin/write/releaseVolume…` 패턴 필요).
  엔진이 재생을 스스로 멈추면(예: 곡 끝) 래치 패스는 다음 정지/재생 토글 때 닫힌다.
- 우클릭 메뉴는 현재 선택(리전/오토메이션 선택)에 대해 동작(우클릭 위치를 먼저 선택하지 않음, M2와 동일).
- ~~펀치 구간은 저장되지 않음~~ → 마무리 라운드에서 `project.punch`로 저장.
- 64트랙×2,000리전 성능: 서브행이 없으면 레이아웃 경로는 M2와 같은 O(1)/트랙, 그리드는 마디 단위 반복. 실측은 이번에 다시 하지 않음.

## M2 (녹음·편집 기본기) — 완료
브랜치 `zzigee/arrange-ui` (main `1f1135f` 기준). `swift build` / 전체 `swift test` 통과
(DAWUITests XCTest 42개 — arrange-ui 신규 25개, + editors-ui Swift Testing 41개 / DAWCore 156 / DAWAudio 64 / SoriDAW 3).

### 후속 작업 (`lead-integration-followups.md`)
- 엔진 로드는 `store.workingBundleURL`(저장 전 스테이징 번들). 저장 직후 로드는 저장한 URL.
- 자르기는 `beginGesture`/`endGesture`로 1단계. 트랙 순서·색·이름, 리전 음소거, 같은 트랙 안 다중 이동은 core API.
  다른 트랙으로의 다중 이동과 ⌥ 드래그 복사, 녹음 결과 삽입, 프로젝트 이름 변경은 대응 API가 없어 `apply` 1회 유지.
- 리전 더블클릭: MIDI 리전이면 `DockView.openPianoRoll`(object `UUID`)도 보냄. `.soriOpenPianoRoll`은 그대로 → 앱의 `PianoRollBridge`를 지워도 됨.
- **포커스 게이트**: 어레인지(타임라인·눈금자·마커 줄)가 `.focusable()` + `@FocusState`, 클릭하면 포커스를 가져가고
  `ArrangeViewState.isArrangeFocused`로 미러링. Delete, ⌘X/⌘C/⌘V/⌘D/⌘A는 이때만 리전에 작용하고(키 코드, `RootView` 키 모니터),
  아니면 이벤트를 그대로 넘겨 피아노롤 `onKeyPress`가 받는다. 화살표는 어레인지가 쓰지 않는다.
  표준 편집 메뉴(잘라내기/복사/붙여넣기/삭제/모두 선택)는 어레인지 포커스일 때 `onCommand`로 리전에 작용.
  기존의 ⌘A "모든 리전 선택" 메뉴 단축키는 제거(표준 ⌘A와 중복이었음). 리전 전용 메뉴 항목은 어레인지 포커스일 때만 활성.

### M2 기능
1. **실제 파형** — `WaveformCache`(뷰 상태, 창마다)가 `engine.waveformPeaks(file:)`를 파일별로 비동기 요청·캐시. 프로젝트의
   오디오 파일 집합이 바뀔 때만 요청, 다른 프로젝트를 열면 비움. 받기 전/실패(nil)면 기존 자리표시 파형.
   그리기는 1px 열마다 min/max(열당 버킷 64개 초과 시 건너뛰며 샘플), 페이드 게인 반영. 리전 단일 Canvas 유지.
   측정(릴리스, 1200×900, 64트랙×2,000리전, 모든 오디오 리전에 피크): 완전 축소 ≈ 7 ms, 기본 줌 ≈ 4 ms/프레임(비트맵 생성 포함).
2. **드래그 앤 드롭** — Finder 파일을 타임라인에 놓으면 스냅 위치(⌘ = 스냅 해제)에 가져오기. 오디오 레인이면 그 트랙,
   악기 레인이면 그 아래에, 빈 곳이면 맨 끝에 새 오디오 트랙. 여러 파일은 이어 붙임. 트랙 생성+가져오기 = 실행 취소 1단계,
   하나도 못 가져오면 아무것도 바뀌지 않음(`cancelGesture`). WAV/AIFF/CAF는 헤더, 그 외는 `engine.audioFileDuration`, 실패는 알림.
3. **클립보드** — ⌘X/⌘C/⌘V/⌘D(+우클릭 메뉴). `RegionClipboard`는 `ArrangeViewState.regionClipboard`(프로젝트를 바꾸면 비움).
   붙여넣기 = 재생헤드(스냅 없음), 대상 = 선택 트랙 → 선택 리전의 트랙 → 같은 종류 첫 트랙. 종류가 다르면 붙여넣지 않음.
4. **페이드** — 오디오 리전 위쪽 모서리의 작은 사각 핸들(페이드 끝 위치). 드래그 중 미리보기, 놓을 때 `setRegionFades` 1회.
   핸들 영역은 위쪽 9px, 그 아래는 기존 가장자리 크기 조절. 페이드 직선 + 페이드된 부분 음영. 폭 28px 미만 리전은 핸들 없음.
5. **마커 줄**(눈금자 아래 18px) — 클릭: 선택 + 재생헤드 이동, 드래그: 이동(스냅, ⌘ 해제), 더블클릭: 이름 변경 팝오버,
   빈 곳 더블클릭: 그 위치에 추가. 우클릭: 추가/이름 변경/삭제. 헤더 칸에 이전/다음/추가 버튼.
   메뉴 "마커": 재생헤드에 추가 ⌥⌘M, 이전 ⌥⌘[, 다음 ⌥⌘], 선택한 마커 삭제. 리전 선택이 없으면 Delete가 선택한 마커를 지움.
6. **트랜스포트 바** — 카운트인 메뉴(끔/1/2마디, `setCountIn`), `isCountingIn` 동안 위치 표시가 "카운트인"(녹음색 테두리)과
   "N마디 후 녹음". 입력 장치 팝오버(시스템 기본 + 장치, 채널 수, 선택 오류는 알림) — 장치 목록이 비면 버튼 숨김, 2초마다 갱신.
7. **트랙 헤더** — 오디오 트랙에 `I`(입력 모니터링, `setInputMonitoring`). 녹음 대기 중인 오디오 트랙은 미터 앞에 "입력" 표시
   (레벨은 엔진 규칙대로 `meter(for:)`가 입력을 줌).
8. **테스트** — `ArrangeFadeWaveformTests`(핸들 드래그 → 초, 클램프, 핸들 아래는 크기 조절, 샘플러, 캐시),
   `ArrangeClipboardFocusTests`(포커스 게이트, 붙여넣기 위치/대상, 잘라내기·복제·실행 취소, Delete→마커),
   `ArrangeDropTests`(드롭 위치·트랙 결정, 스냅 해제, 새 트랙 1단계 실행 취소, 엔진 길이 대체), `ArrangeMarkerTests`
   (히트, 드래그 스냅/클램프, 이동 커밋, 이동), `ArrangeRecordingControlsTests`.
- 실제 앱(`.build/debug/SoriDAW`) 실행·창 캡처로 마커 줄·카운트인 메뉴 렌더링 확인, 데모 프로젝트 오프스크린 렌더(다크)로 파형·페이드·마커 확인.

### 리드가 앱에서 할 일
- `PianoRollBridge`와 `.onReceive(.soriOpenPianoRoll)` 제거 가능(지금은 두 번 보내지지만 무해).
- 엔진 v2 기본 구현을 지우면 파형·입력 장치·m4a/mp3 드롭이 실제로 동작한다(UI 쪽 추가 작업 없음).

### M2 미완료 / 알려진 문제
- 포커스 게이트·드롭·팝오버의 실제 마우스/키 조작은 자동화하지 못했다(로직은 단위 테스트). 수동 확인 필요:
  피아노롤 포커스 시 Delete/⌘C/⌘V/⌘D/⌘A가 노트에 작용하는지, 어레인지 클릭 후 리전에 작용하는지.
- 앱 시작 시 어레인지에 포커스를 준다. 트랙 이름 편집 뒤에는 타임라인을 한 번 클릭해야 리전 단축키가 다시 동작.
- 드롭 중 놓일 위치 미리보기는 없음(타임라인 테두리 강조만). 시스템 대지(NSPasteboard) 연동 없음.
- 파형 캐시는 파일 이름 기준 — 같은 이름 파일이 바뀌면(예: 외부 편집) 프로젝트를 다시 열기 전까지 옛 파형.
- 짧은 페이드 핸들이 리전 이름과 겹쳐 보일 수 있음. 마커 깃발 폭은 글자 수로 근사.
- 다른 트랙으로의 다중 이동/⌥복사는 겹침 정리(`trimUnderlying`)가 적용되지 않음(core에 해당 API 없음).

---

## M1

브랜치 `zzigee/arrange-ui`. `swift build`, `swift test` 통과. 소유 경로(`Sources/DAWUI/{Theme,Shell,Arrange}`) 밖은
`docs/requests/`, `docs/status/`만 추가했다.

## 완료
1. **Theme** — `ColorToken`(다크/라이트 쌍), `SoriColor`(외형 자동 대응), `ThemePalette`(Canvas용), `TrackPalette` 8색,
   `SoriSpacing/SoriRadius/SoriFont(11/12/13/15, 숫자는 monospacedDigit)/SoriLayout`, `.soriPanel()`, `.soriHairline(_:)`.
2. **RootView** — `RootView<DockContent, InspectorContent>`. `init(store:engine:)`(자리표시) +
   `init(store:engine:dock:inspector:)`(뷰 빌더 슬롯). 트랜스포트 바 / 어레인지 / 높이 조절·접기 가능한 하단 도크 /
   접기 가능한 우측 인스펙터. 오류 알림, 바운스 진행 표시.
3. **트랜스포트 바** — 위치(마디.박.틱 ↔ 분:초, 눌러서 전환), 처음으로·정지(정지 중 다시 누르면 처음으로)·재생·녹음·사이클·메트로놈,
   BPM 입력+스테퍼, 박자 메뉴, 프로젝트 이름 편집, 도크/인스펙터 토글. 엔진 상태는 30 Hz `TimelineView` 폴링.
   녹음 종료 시 `stopRecording()` 결과를 한 번의 실행 취소 단위로 삽입.
4. **어레인지** — 트랙 헤더(이름 편집, M/S/R 글자 토글, 볼륨(놓을 때 한 번 커밋, 더블클릭=0 dB), 스테레오 미터 30 Hz,
   색 변경, 위/아래 이동, 색 띠 드래그로 순서 변경, 삭제), 트랙 추가 메뉴, 눈금자(클릭=재생헤드 이동, 드래그=사이클 구간),
   레인·그리드(줌에 따라 마디/박/분할), 리전(트랙 색 20% 채움+실선 테두리, MIDI 노트 미니어처, 오디오 파형 자리표시, 음소거는 점선+“(음소거)”),
   재생헤드(재생 중 화면 따라가기), 가로 확대(⌘스크롤·핀치·버튼, 커서 위치 고정), 세로 확대(⌥스크롤·버튼), 스냅(끔~1/32, 기본 1/16, ⌘ 누르면 해제),
   빈 프로젝트 안내.
5. **리전 편집** — 단일/Shift 다중/러버밴드 선택, 이동(트랙 간, 같은 종류만), ⌥ 드래그 복사, 양끝 길이 조절(왼쪽은 내용 위치 유지),
   재생헤드에서 자르기, 삭제, 음소거 전환(우클릭 메뉴), 더블클릭 → 피아노롤 열기 알림(`.soriOpenPianoRoll`) + 도크 펼침,
   빈 악기 레인 더블클릭 → 1마디 MIDI 리전 생성. 드래그 중에는 미리보기만 그리고 놓을 때 한 번 커밋.
6. **SoriCommands** — 열기 ⌘O / 저장 ⌘S / 다른 이름으로 ⇧⌘S / 바운스 ⌘B(사이클 켜져 있으면 그 구간, 아니면 곡 전체, 완료 후 Finder 표시),
   실행 취소·복귀(텍스트 편집 중엔 텍스트로 전달), 모두 선택 ⌘A, 자르기 ⌘T, 트랜스포트/트랙 메뉴, 도크 ⌥⌘D·인스펙터 ⌥⌘I.
   단일 키(Space·R·C·K·Delete·Home)는 RootView가 키 코드로 처리(한글 입력 상태에서도 동작, 텍스트 편집 중엔 무시).
7. **성능** — 스크롤은 가상 스크롤(오프셋 상태 + 자체 스크롤바), 헤더는 보이는 행만 생성, 리전은 단일 `Canvas`에서 보이는 범위만 그림,
   재생헤드/사이클은 별도 오버레이라 재생 중 리전 캔버스를 다시 그리지 않음. 작은 리전은 라벨/내용 생략(LOD).
   측정(릴리스, 1440×900, 64트랙×2,000리전): 완전 축소(전 리전 화면 안) ≈ 4–5 ms/프레임, 기본 줌 ≈ 6–7 ms/프레임(비트맵 생성 포함).
8. **#Preview** — `Shell/Previews.swift`: 데모(다크/라이트), 64트랙×2,000리전, 빈 프로젝트. 모두 `SilentEngine`.
   예제는 `SampleProjects.demo()` / `SampleProjects.stress()`(public, 수동 성능 확인용).

## 검증
- 저장소 밖 임시 패키지에서 `@testable import DAWUI`로 로직·제스처 단위 테스트 17개 통과(파일은 요청서에 첨부).
- 1440/1024 폭, 다크/라이트, 스트레스 프로젝트를 오프스크린 렌더링해 레이아웃 확인.
- 실제 앱 창에서의 마우스/키보드 수동 테스트는 앱 진입점이 없어 아직 못 함(통합 후 필요).

## 미완료
- DAWUI 테스트 타깃 없음 → `docs/requests/arrange-ui-dawui-test-target.md`(리드).
- 실제 파형: DAWUI는 오디오 파일을 읽을 수 없어 결정적 자리표시 파형. 파형 피크를 주는 계약(예: `waveformPeaks(file:)`)이 필요하면 리드 결정.
- 오디오 파일 가져오기(드래그 앤 드롭): `ProjectStore.importAudio`가 아직 없음.
- 트랙 순서 변경은 `store.apply` 직접 사용(전용 API 생기면 교체).
- 리전 복사/붙여넣기(클립보드), 드래그 중 가장자리 자동 스크롤, 사이클 구간 이동/끝점 드래그는 미구현.

## 알려진 문제
- 수정 키는 제스처 시점의 `NSEvent.modifierFlags`로 판단한다(드래그 중 ⌘/⌥ 전환 반영됨).
- 우클릭 메뉴는 현재 선택에 대해 동작한다(우클릭한 리전을 자동 선택하지 않음).
- 실행 취소는 `ProjectStore.undoManager`를 직접 호출한다(창의 기본 UndoManager와 별개).
- 다중 리전 이동/복사는 `store.apply` 한 번으로 처리(엔진 재로드 1회). 단일 이동은 `moveRegion`을 사용.
