# editors-ui 상태

브랜치 `zzigee/editors-ui`. `swift build` / `swift test` 통과. 소유 경로(`Sources/DAWUI/PianoRoll|Mixer|Inspector`) 밖의 코드는 수정하지 않았다.
문서는 `docs/requests/`(요청)와 이 파일만 추가했다.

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
