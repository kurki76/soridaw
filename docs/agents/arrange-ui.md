# arrange-ui

소유: `Sources/DAWUI/Shell/`, `Sources/DAWUI/Arrange/`, `Sources/DAWUI/Theme/`

`docs/DESIGN.md`가 디자인 기준이다. 상용 DAW 화면을 참고해 따라 그리지 않는다.

## 목표
1. `Theme/`: 색·간격·글꼴 토큰, 트랙 팔레트 8색(다크/라이트).
2. `Shell/RootView`: `public struct RootView: View { public init(store: ProjectStore, engine: any AudioEngineControlling) }`
   트랜스포트 바 / 어레인지 / 하단 도크 / 우측 인스펙터 배치. 도크와 인스펙터의 내용은
   `DockContent`, `InspectorContent`라는 뷰 슬롯(제네릭 또는 `AnyView` 주입)으로 받아 editors-ui가 채울 수 있게 한다.
3. 트랜스포트 바: 위치 표시(마디.박.틱 ↔ 시간), 재생/정지/녹음/사이클/메트로놈, BPM·박자 편집.
   엔진 상태는 30 Hz `TimelineView`로 폴링.
4. 어레인지: 트랙 헤더(이름 편집, M/S/R, 볼륨, 미터, 트랙 추가/삭제/순서), 눈금자(사이클 구간 드래그), 레인,
   리전 그리기(오디오는 파형 자리표시 + 이름, MIDI는 노트 미니어처), 재생헤드, 수평/수직 확대, 스냅.
5. 리전 편집: 선택(단일·다중·러버밴드), 이동(트랙 간 포함), 양끝 길이 조절, 자르기, 삭제, 더블클릭 → 도크의 피아노롤 열기 알림.
   편집은 전부 `ProjectStore` 메서드로.
6. 단축키와 메뉴 명령(`Commands`)을 `public struct SoriCommands`로 제공. 열기/저장/바운스 패널.
7. Canvas 기반으로 긴 프로젝트(트랙 64개, 리전 2,000개)에서도 스크롤이 매끄럽게.
8. `#Preview`는 `SilentEngine`과 예제 프로젝트로.
끝나면 `docs/status/arrange-ui.md` 작성.

## M2 (녹음·편집 기본기) — `docs/ROADMAP.md`, 계약 v2는 `docs/ARCHITECTURE.md`
시작 전: 리드가 이력을 다시 써서 커밋 해시가 바뀌었다. 자기 브랜치를 `main`으로 맞춘 뒤 시작한다.
`docs/requests/lead-integration-followups.md`의 arrange-ui 항목을 먼저 처리한다.
1. 실제 파형: `engine.waveformPeaks(file:)`를 비동기로 받아 캐시하고 리전 안에 그린다(받기 전에는 지금의 자리표시).
2. 오디오 드래그 앤 드롭: Finder에서 레인으로 파일을 끌어 놓으면 놓은 트랙·위치(스냅)에 `importAudio`.
   길이는 `engine.audioFileDuration(at:)`. 오디오 트랙이 아닌 곳이면 새 오디오 트랙을 만든다.
3. 잘라내기/복사/붙여넣기/복제(⌘X/⌘C/⌘V/⌘D): core-model 클립보드 API. 붙여넣기 = 선택 트랙의 재생헤드 위치.
4. 페이드: 오디오 리전 위쪽 양 모서리 핸들 드래그 → `setRegionFades`. 페이드 곡선을 리전 위에 그린다.
5. 마커: 눈금자 아래 마커 줄. 재생헤드에 추가(메뉴·단축키), 더블클릭 이름 변경, 드래그 이동, 삭제, 이전/다음 마커로 이동.
6. 트랜스포트 바: 카운트인 메뉴(끔/1/2마디), `isCountingIn` 동안 위치 표시에 카운트인 상태 표시.
   입력 장치 선택 팝오버(`engine.inputDevices`, `selectInputDevice`).
7. 트랙 헤더: 오디오 트랙에 입력 모니터링 토글(`setInputMonitoring`). 녹음 대기 중이면 미터가 입력 레벨을 보여 준다.
8. 테스트(`Tests/DAWUITests/Arrange*`): 드롭 위치 계산, 붙여넣기 위치, 페이드 핸들 드래그 → 값, 마커 이동.

## M3 (믹스·편곡 확장) — `docs/milestones/M3.md`, 계약 v3는 `docs/ARCHITECTURE.md`
core-model M3가 main에 병합된 뒤 시작한다(리드가 알린다).
1. 오토메이션 레인: 트랙 아래로 펼치기, 대상 선택(볼륨·팬·뮤트·센드·이펙트 파라미터), 점 추가/이동/삭제/곡선(linear/hold),
   선택 영역 지우기, 트랙 헤더에 오토메이션 모드. touch/latch 쓰기는 트랙 헤더 볼륨 드래그 중 `beginAutomationWrite` 사용.
2. 템포·박자 레인(눈금자 위): 템포 변경 점 추가/이동/값 편집, 박자 변경. 눈금자·그리드·스냅이 박자 변경을 따른다.
3. 펀치 구간: 눈금자에 표시·드래그, 트랜스포트 버튼(`setPunch`).
4. 테이크: 테이크가 있는 리전을 펼쳐 테이크 줄 표시, 드래그로 컴프 구간 선택(`setCompSegments`), 활성 테이크 전환, 평탄화.
5. 트랙 헤더에 출력 버스 표시. 내보내기 대화상자(형식·비트·범위·정규화·스템 트랙 선택) — `SoriCommands`의 바운스 메뉴 대체.
6. 테스트(`Tests/DAWUITests/Arrange*`).
