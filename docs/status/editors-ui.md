# editors-ui 상태

브랜치 `zzigee/editors-ui`. `swift build` / `swift test` 통과. 소유 경로(`Sources/DAWUI/PianoRoll|Mixer|Inspector`) 밖의 코드는 수정하지 않았다.
문서는 `docs/requests/`(요청)와 이 파일만 추가했다.

## M3 마무리 라운드 — 완료
`swift build` / 전체 `swift test` 통과 (DAWUITests swift-testing 100개, editors 신규 11개). 소유 경로 밖은 수정하지 않았다. 공개 API 변화 없음.

- **버스 오토메이션 모드 저장**: `EditorFocus.busAutomationModes`를 지우고 `bus.automationMode` + `store.setAutomationMode(busID:_:)` 사용(버스 스트립·버스 인스펙터). 실행 취소 1단계, 프로젝트에 저장된다.
- **오토메이션 값 따라가기**: 재생 중 read/touch/latch이면 페이더·팬·센드 노브가 `lane.value(at: engine.transport.position)`을 30 Hz로 표시
  (`MixerAutomatedValue`, 순수 로직 `MixerAutomationFollow`). off·정지 중·레인 없음/비활성/점 없음이면 정적 값. 드래그 중에는 드래그 값.
  따라가는 동안 볼륨·팬 수치가 강조색. 타임라인은 따라갈 레인이 없으면 멈출 뿐 제거하지 않아, 쓰기 패스가 드래그 중에 레인을 만들어도 드래그가 끊기지 않는다.
- **센드·이펙트 파라미터 쓰기**: 센드 레벨 노브와 인스펙터 이펙트 슬라이더도 touch/latch + 재생 중이면 `AutomationWriter`로 기록
  (`.sendLevel(sendID)`, `.effect(slotID, key)`; 레인 자동 생성, 패스당 실행 취소 1단계). 트랙·버스 이펙트 모두. 인스펙터에 엔진이 없으면(`init(store:)`) 일반 편집.
  편집 생성은 `MixerAutomationEdits`로 모아 테스트가 실제 경로를 돈다.
- **마스터 볼륨 오토메이션**: 계약에 마스터 모드가 없으므로 마스터 스트립 머리에 "기록" 토글(세션 UI 상태, `EditorFocus.isMasterAutomationWriteEnabled`).
  켜면 재생 중 마스터 페이더 드래그가 `.master` 볼륨 레인에 touch로 기록. 마스터 레인은 토글과 상관없이 read처럼 따라간다.
- 테스트(`Tests/DAWUITests/EditorsAutomationFollowTests.swift`): 따라가기 조건·단위 변환, 센드 touch/latch/read, 트랙·버스 이펙트 쓰기(엔진 없으면 일반 편집), 마스터 쓰기·토글 끔·정지 중.

### 마무리 라운드 알려진 문제
- 이펙트 파라미터 슬라이더는 쓰기만 하고 재생 중 오토메이션 값을 따라 움직이지는 않는다(지시서 범위는 페이더·팬·센드).
- 마스터 "기록" 토글은 저장되지 않는다(계약에 필드 없음).
- 래치 패스가 열려 있는 동안 다른 편집이 같은 실행 취소 단계에 묶이는 문제는 그대로(스토어 제스처가 하나뿐).
- 시각 확인은 하지 않았다(빌드·논리 테스트로 확인).

## M3 (믹스·편곡 확장) — 완료
`swift build` / 전체 `swift test` 통과 (DAWUITests swift-testing 89개, editors 신규 23개; DAWCoreTests 234개 그대로).
소유 경로 밖은 수정하지 않았다. 공개 API·시그니처 변화 없음(`MixerView`, `InspectorView`, `PianoRollView` 그대로) — 리드 연결 작업 없음.

### 믹서
- 버스 스트립(`BusStripView`): 볼륨 페이더·팬·뮤트·이펙트 슬롯·미터(`meter(for: busID)`, 엔진 병합 전에는 0), 들어오는 트랙 목록,
  "→ 마스터" 표시, 오토메이션 모드. 이름 클릭 = 인스펙터에 버스 표시, 더블클릭/컨텍스트 메뉴 = 이름 변경(`renameBus`),
  컨텍스트 메뉴 = 삭제(`removeBus`). 트랙 스트립 뒤 "+ 버스" 열 = `addBus()` 후 그 버스 선택.
- 트랙 스트립: 센드 행(PRE/PST 토글 `setSend(preFader:)`, 버스 이름, 레벨 노브 `setSend(level:)` — 드래그 1단계, ⌥ 미세, 더블클릭 0 dB),
  센드 추가 메뉴(아직 안 보내는 버스만, `addSend`), 컨텍스트 메뉴로 보낼 버스 변경(`setSendBus`)·삭제(`removeSend`).
  출력 메뉴(마스터/버스, `setTrackOutput`), 오토메이션 모드 메뉴(`setAutomationMode`; 끔/읽기/터치/래치, 쓰기 모드는 빨간 글자).
- 오토메이션 쓰기(`AutomationWriter`): 모드가 터치/래치이고 **재생 중**일 때 페이더·팬 드래그가 `addAutomationLane` →
  `beginAutomationWrite` → `writeAutomation(값, 재생 위치)`를 하고 컨트롤 값도 함께 바꾼다. 바깥 제스처 "Write Automation" 하나라
  레인 생성까지 실행 취소 1단계. 터치는 놓으면 `endAutomationWrite()`. 래치는 놓은 뒤에도 열어 두고 50 ms마다 확인해 재생이 멈추면
  `endAutomationWrite(at: 마지막 재생 위치)`; 다른 드래그를 시작해도 먼저 닫는다. 정지 중이거나 읽기/끔이면 기존처럼 일반 편집.
- 이펙트 슬롯 삭제는 `removeTrackEffect`/`removeBusEffect`(레인 정리 포함). `EffectSlotsView`는 트랙/버스 공용(`effects`, `onRemove`).
- 스트립 최소 높이 470pt — 도크가 낮으면 믹서가 세로 스크롤. 마스터 페이더는 트랙 페이더 높이에 맞춘다.

### 인스펙터
- 버스 인스펙터(`BusInspectorView`): 이름, 볼륨/팬/뮤트 요약, 오토메이션 모드, 입력(센드·출력으로 들어오는 트랙), 이펙트 편집.
  선택 규칙: 버스 선택은 UI 상태(`EditorFocus.busID`)이고 스토어의 트랙/리전 선택을 비운다. 트랙/리전이 선택되면 그쪽이 우선.
- 이펙트 편집 섹션을 트랙/버스 공용(`EffectEditorSection`)으로 분리, 슬롯 아이콘 표시.
- chorus/limiter/gate 행 검토: 키·범위·곡선·기본값이 계약 v3 표와 일치(테스트). SF Symbol `water.waves`·`rectangle.compress.vertical`·
  `door.left.hand.closed`는 모두 존재(`NSImage(systemSymbolName:)` 테스트, 모든 EffectKind와 모드 아이콘 포함) — 교체 없음.
  라벨: 리미터 "최대 레벨 (실링)", 게이트 "열림 레벨 (스레숄드)". **버그 수정**: Hz 표시가 `%.0f`라 코러스 속도(0.05–5 Hz)가
  "0 Hz"/"1 Hz"로 보였음 → 10 Hz 미만은 소수 둘째 자리.

### 피아노롤
- 아래 레인 왼쪽 메뉴로 세기 ↔ 컨트롤러 전환: 프리셋 CC1 모듈레이션·CC7 볼륨·CC10 팬·CC11 익스프레션·CC64 서스테인·피치벤드·채널 프레셔,
  "다른 CC" 0–127, 리전에서 쓰인 종류는 점 표시(프리셋 밖이면 목록에 추가).
- 컨트롤러 레인(`ControllerLaneView`): 계단(hold) 선 + 기준선(벤드는 가운데). 끌기 = 1/64음(60틱) 간격으로 보간된 선 그리기
  (빠른 드래그도 빈틈 없음), ⌥-끌기 = 구간 지우기, VoiceOver "이 컨트롤러 모두 지우기". 값은 MIDI 단계로 양자화(CC 1/127, 벤드 1/8192).
  드래그 중엔 지역 미리보기, 놓을 때 `setControllers(_:inRegion:kind:)` 한 번(그 종류만 교체, 실행 취소 1단계).

### M3 알려진 문제 / 미완료
- (마무리 라운드에서 해결) 버스 오토메이션 모드 저장.
- 래치 패스가 열려 있는 동안(놓은 뒤~재생 정지) 다른 편집도 같은 "Write Automation" 실행 취소 단계에 묶인다(스토어 제스처가 하나뿐).
- (마무리 라운드에서 해결) 재생 중 오토메이션 값 따라가기, 센드·이펙트 쓰기, 마스터 볼륨 쓰기.
- 컨트롤러 레인은 세기 레인과 번갈아 표시(도크 높이 260pt에서 두 레인을 쌓으면 그리드가 너무 작아짐).
- 시각 확인: 앱 실행·창 캡처는 했으나 UI 스크립팅 권한이 없어 믹서/버스 화면은 직접 띄워 보지 못했다(빌드·논리 테스트로만 확인).

## 완료

### 1. 피아노롤 — `PianoRollView(store:engine:regionID:)`
- 세로 건반: 누르면 `noteOn`, 떼면 `noteOff`, 끌면 음이 바뀜. 선택된 노트 음높이 표시. 뷰가 사라지면 눌린 음 해제.
- 그리드: 박·마디 선, 흑건 줄, 리전 끝 이후 어둡게(편집은 가능). 눈금자는 타임라인 마디 번호, 클릭하면 `engine.seek`.
- 도구: 선택(1) / 그리기(2).
  - 선택: 클릭 선택, ⇧ 추가/해제, 러버밴드, 끌어 이동(음높이 포함), 오른쪽 끝을 끌어 길이 조절, 빈 곳 더블클릭으로 생성, 노트 더블클릭으로 삭제.
  - 그리기: 빈 곳을 끌어 노트 생성.
- 스냅 1/1…1/32, 셋잇단(1/8T, 1/16T), 끔. ⌘를 누르고 끌면 스냅 해제. 양자화(Q): 선택한 노트, 없으면 전체.
- 벨로시티 레인: 노트 위치를 위아래로 끌어 세기 변경. 선택이 있으면 선택한 노트만 바뀜.
- 복사·잘라내기·붙여넣기·복제(⌘C/X/V/D), 전체 선택 ⌘A, Delete, Esc, 화살표(이동, ⇧↑↓ 옥타브, ⇧←→ 길이). 툴바 버튼도 있다.
  - 붙여넣기 위치: 재생헤드가 리전 안이면 재생헤드, 아니면 원본 바로 뒤.
- 재생헤드: 30 Hz 폴링.
- 확대: 툴바 슬라이더, ⌘스크롤, 핀치. 스크롤: 트랙패드·휠, ⇧휠은 가로.
- 커밋 규칙: 드래그 중에는 지역 미리보기만 바꾸고, 놓을 때 `store.setNotes` 한 번(실행취소 1단계). 움직임 없는 클릭은 커밋하지 않는다.
- VoiceOver: 그리드에 동작(반음 ±, 세기 ±, 양자화, 삭제, 전체 선택).

### 2. 믹서 — `MixerView(store:engine:)`
- 채널 스트립: 트랙 색·종류 아이콘·이름(클릭하면 트랙 선택), 이펙트 슬롯, 팬(L/C/R 표시, 더블클릭하면 가운데), M/S/R(글자 포함).
- 페이더: dB 눈금 +6…-60, 0 dB 기준. ⌥ 미세 조정, 더블클릭하면 0 dB. 수치는 `monospacedDigit`.
- 피크 미터: L/R, 1.5초 피크 홀드 뒤 하강, -6 dB·0 dB 색 구간, CLIP 래치(클릭하면 해제).
- 이펙트 슬롯: 추가(메뉴, 기본 파라미터 채움, 최대 8개), 우회(전원 버튼), 삭제, 순서 변경(컨텍스트 메뉴·드래그 앤 드롭·VoiceOver 동작). 슬롯을 클릭하면 인스펙터에서 편집.
- 마스터 스트립: `masterVolume` 페이더와 마스터 미터.

### 3. 인스펙터 — `InspectorView(store:)`
- 트랙: 종류, 이름 편집.
- 리전(1개 선택 시): 이름, 시작(마디.박.틱), 길이(마디.박.틱 수), 초 단위 요약, 노트 수.
  - 입력이 잘못되면 되돌린다. 여러 개 선택하면 개수만 표시한다. 표시하는 트랙의 리전만 보여 준다.
- 신스: 파형(사인/톱니/사각/삼각), 어택·디케이·릴리스(ms, 로그), 서스테인(%), 컷오프(Hz/kHz, 로그).
- 이펙트: 편집할 슬롯 선택, 우회, 파라미터를 단위로 표시(`docs/requests/editors-ui-effect-units.md` 표).
- 슬라이더는 드래그 중 실시간 반영, 실행취소는 한 단계(M2). VoiceOver 조절 동작은 ±5%.

### 4. 도크 — `DockView(store:engine:tab:)`
- `피아노롤` / `믹서` 탭. 탭을 직접 제어하려면 `Binding<DockTab>`을 넘긴다(선택).
- 피아노롤은 선택된 MIDI 리전을 보여 주고, 선택이 없으면 마지막 리전을 유지한다.
- `DockView.openPianoRoll` 알림(object = 리전 `UUID`)을 받으면 그 리전을 연다.

### 5. 미리보기·접근성
- 피아노롤·믹서·인스펙터·도크에 `#Preview`가 있다. 데이터는 `SilentEngine`과 `EditorPreviewData`의 예제 프로젝트.
- 모든 컨트롤에 `accessibilityLabel`. 상태는 색만으로 구분하지 않는다(M/S/R 글자, 선택 노트는 테두리 두께, 우회 슬롯은 취소선).

## 검증
- 순수 로직 테스트 41개, 10개 스위트(Swift Testing): 노트 편집, 드래그 세션, 레이아웃·스크롤·확대, dB·페이더·팬, 피크 홀드, 이펙트 단위·체인, 마디.박.틱.
  - 저장소에 DAWUI 테스트 타깃이 없어서 아래 두 곳에서 통과를 확인했다.
    - 임시 패키지(실제 `Sources/DAWCore` + `Sources/DAWUI`)에서 실행.
    - 파일은 `docs/requests/editors-ui-tests/`에 있다 → `docs/requests/editors-ui-test-target.md`.
- 실제 창 테스트: NSHostingView에 합성 마우스·키 이벤트를 보내 다음을 확인했다.
  - 노트 이동이 1박·1반음 스냅됨. 더블클릭 생성이 1/16 스냅됨. Delete 키로 삭제됨. 눈금자 클릭으로 탐색됨.
  - 페이더 드래그(-18.8 dB → -37.5 dB)가 실행취소 한 번으로 커밋됨. 팬·뮤트 동작함.
  - 스크린샷으로 레이아웃을 확인했다.
- 독립 코드 리뷰에서 나온 10건(스크롤 핸들러 갱신, 오프그리드 클릭 스냅, 인스펙터 트랙·리전 불일치 등)을 모두 고쳤다.

## M2 1단계 — 통합 후속 (`docs/requests/lead-integration-followups.md` editors-ui 항목)
- **Theme 토큰**: `EditorStyle.swift`를 지우고 `SoriColor`·`ThemePalette(scheme)`(Canvas)·`TrackPalette`·`SoriFont`·`SoriSpacing`·
  `SoriRadius`·`SoriLayout`·`.soriPanel()`·`.soriHairline(_:)`로 바꿨다. 도크·믹서·피아노롤·인스펙터가 라이트/다크를 따른다.
  토큰이 없는 편집기 전용 음영(페이더 홈, 건반, 페이더 손잡이, 선택된 스트립)은 `Inspector/EditorPalette.swift`의
  `ThemePalette` 확장에 다크·라이트 값으로 둔다. 임시 트랙 팔레트는 지웠다. 라이트 모드 앱 스크린샷에서 도크·인스펙터가 어레인지와 맞는 것을 확인했다.
- **TimeGrid**: `NoteGrid`는 DAWCore `Grid`를 감싼다(선택지·라벨 동일). 스냅은 DAWCore `snap(_:step:mode:)`,
  인스펙터의 마디.박.틱 문자열은 `BarBeatText`(DAWCore `BarBeatTick`·`TimeSignature` 사용). 지역 `BarBeatTick`은 지웠다.
- **실시간 드래그**: 페이더·팬·인스펙터 슬라이더가 `LiveEdit`로 `store.beginGesture`/`endGesture`를 쓴다.
  드래그 중 소리가 바뀌고 실행취소는 한 단계. 취소된 제스처도 `endGesture`로 닫는다. 더블클릭·VoiceOver 조절은 한 단계 커밋.
- **도크 알림**: `DockView`가 `.soriOpenPianoRoll`을 직접 받는다(`object`가 자기 `ProjectStore`일 때만, `userInfo[regionID]`).
  `DockView.openPianoRoll`도 그대로 동작한다. → 리드: 앱의 `PianoRollBridge`를 지워도 된다(둘 다 와도 중복 처리 없음).
- **디스토션**: 키·범위·곡선·기본값은 ARCHITECTURE.md 표 그대로(테스트로 고정). 라벨 `톤 (고역 차단)`, 아이콘 `flame`.
- 테스트: DAWUITests(Swift Testing) 47개 13개 스위트. 새 파일 `Tests/DAWUITests/EditorsIntegrationTests.swift`
  (LiveEdit 실행취소 1단계·전이, 도크 알림 store 필터, 디스토션 표).

## M2 2단계 — 입력·페이드·믹서 입력 표시
- **인스펙터 — 오디오 트랙 `입력` 섹션** (`TrackInputSection`, `InputChannels`):
  - 채널 선택: 모노 `입력 N`(장치 채널 전부), 스테레오 `입력 N–N+1`(1–2, 3–4 … 짝, 남는 홀수 채널 제외).
  - 장치: `selectedInputDeviceID`와 같은 id의 장치, nil이면 목록의 첫 장치(시스템 기본으로 간주).
    목록이 비었거나 id를 못 찾거나 채널 0개면 채널 1–2를 보여 주고 "장치 정보 없음"이라고 적는다. 2초마다 다시 읽는다.
  - 현재 입력이 장치에 없으면(범위 밖) 목록 끝에 `입력 N (장치에 없음)`으로 남겨 선택이 사라지지 않는다.
  - 스테레오 토글: 채널이 2개 미만이면 비활성. 바꿀 때 장치 범위 안의 짝/채널로 맞춘다. 입력 모니터링 토글.
  - **공개 API**: `InspectorView.init(store:engine:)` 추가(`engine`은 `(any AudioEngineControlling)?`). `init(store:)`은 그대로(장치 정보 없음).
    → 리드: `SoriDAWApp`에서 `InspectorView(store: store, engine: engine)`로 바꿔야 장치 채널이 보인다.
- **인스펙터 — 오디오 리전 페이드**: `페이드 인`/`페이드 아웃`(ms) 입력 → `setRegionFades`(실행취소 1단계).
  한쪽을 고치면 다른 쪽은 그대로 두고 고친 값을 남은 길이로 제한한다(스토어가 둘 다 비율 축소하지 않도록).
  커밋 뒤 필드는 스토어가 실제로 저장한 값을 보여 준다. 합계 한도(리전 길이 ms) 안내. MIDI 리전에는 없음.
  - `CommitTextField.onCommit`이 `(String) -> String?`로 바뀜(nil = 거부, 문자열 = 커밋 뒤 표시할 값). 이름·시작·길이도 저장된 값을 표시한다.
- **믹서**: 녹음 대기 중인 오디오 트랙 스트립에 `입력 N` 라벨과 모니터링 버튼(귀 아이콘 + 켬/끔 글자). 다른 스트립도 같은 높이를 비워 두어 페이더 위치가 맞는다. 미터는 엔진 값 그대로.
- **피아노롤 · MIDI 키보드 확인**: 엔진은 noteOn마다 보이스를 하나 만들고 noteOff는 같은 음의 가장 오래된 보이스를 놓으므로,
  각 소스가 자기 on/off를 짝 맞추면 겹쳐도 걸린 음이 생기지 않는다. 피아노롤 쪽 구멍 두 개를 막았다.
  - 건반·노트 클릭 미리듣기가 시작한 트랙을 기억해(`HeldNotes`) noteOff를 그 트랙으로 보낸다. 누른 채 리전/트랙이 바뀌어도 걸리지 않는다.
  - 노트 클릭 미리듣기(180 ms)는 녹음 중에는 울리지 않는다(엔진이 테이크에 기록하므로). 건반은 라이브 입력이라 녹음 중에도 동작·기록된다.
- 테스트: DAWUITests(Swift Testing) 66개 18개 스위트(신규 19개, `Tests/DAWUITests/EditorsInputTests.swift`):
  ms↔초 변환·파싱, 한쪽 페이드 편집 제한, 스토어 클램프 값 표시·실행취소, 채널 목록(모노/스테레오/빈 목록/범위 밖), 장치 선택 규칙,
  스테레오 전환, 모니터링 토글 → 스토어, 스트립 표시 조건, HeldNotes. 전체 `swift test` 통과.
- 확인: 앱 실행 OK. 녹음 대기 오디오 트랙을 선택한 인스펙터·믹서를 오프스크린 렌더로 확인했다.

## 미완료 / 다른 워크스페이스 의존
- 리드: `InspectorView(store:engine:)` 연결(`Sources/SoriDAW/SoriDAWApp.swift`).
- audio-engine: `inputDevices`가 아직 기본값(빈 목록). `selectedInputDeviceID == nil`일 때 UI는 목록의 첫 장치를 시스템 기본으로 본다 →
  기본 입력 장치를 목록 맨 앞에 두거나, 실제 기본 장치 id를 알려 주는 방식이 필요하다. 장치 선택 UI(`selectInputDevice`)는 이 단계 범위 밖(환경설정 쪽 제안).
- 앱의 `PianoRollBridge` 삭제는 리드 몫(`Sources/SoriDAW/`).
- 이펙트 단위 표는 ARCHITECTURE.md에 확정됨. audio-engine `EffectMapping` 정렬은 audio-engine 항목.
- `DockView`는 소유 경로 제약 때문에 `Sources/DAWUI/Mixer/DockView.swift`에 있다.

## 알려진 문제
- 장치 목록은 엔진이 변경을 알려 주지 않아 인스펙터가 2초마다 다시 읽는다. 믹서 입력 라벨은 장치와 비교하지 않는다(범위 밖 표시는 인스펙터만).
- 피아노롤은 `ScrollView` 대신 직접 스크롤한다. macOS에서 ScrollView 콘텐츠 위치가 스크롤 중 보고되지 않아 캔버스가 화면 밖에 그려졌기 때문이다.
  그래서 스크롤 막대가 없다(휠·트랙패드·확대 슬라이더로 이동).
- 피아노롤 단축키(Delete, ⌘C 등)는 포커스가 있을 때 `onKeyPress`로 받는다. 메뉴(`SoriCommands`)에 같은 단축키가 있으면 메뉴가 먼저 가져갈 수 있다.
  → arrange-ui에 포커스 기반 활성화를 요청했다(`docs/requests/editors-ui-integration.md`).
- 노트 클립보드는 앱 내부 메모리라 시스템 대지(pasteboard)와 공유하지 않는다.
- `EditorFocus.shared`(편집 중인 이펙트 슬롯)는 앱 전역 싱글턴이라 창이 여러 개면 공유된다.
- 인스펙터 `Slider`에서 macOS가 `onEditingChanged(true)`보다 값 설정을 먼저 보내는 경우가 있으면 첫 값이 별도 실행취소 단계가 될 수 있다(수동 확인 못 함).
- 드래그마다 프로젝트 전체가 `onChange`로 엔진에 전달된다. 무거우면 엔진 쪽 차등 적용이나 UI 쪽 스로틀이 필요하다.
