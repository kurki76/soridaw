# editors-ui

소유: `Sources/DAWUI/PianoRoll/`, `Sources/DAWUI/Mixer/`, `Sources/DAWUI/Inspector/`

`docs/DESIGN.md`가 디자인 기준이다. 색·간격은 arrange-ui의 `Theme/` 토큰을 쓴다
(아직 없으면 `DESIGN.md`의 값을 지역 상수로 두고 `// TODO(theme)` 표시).

## 목표
1. 피아노롤 `public struct PianoRollView: View { public init(store: ProjectStore, engine: any AudioEngineControlling, regionID: UUID) }`
   세로 건반(클릭 시 `noteOn/noteOff`로 미리듣기), 그리드, 노트 그리기/선택/이동/길이 조절/삭제, 벨로시티 레인,
   스냅과 양자화, 복사·붙여넣기, 재생헤드. 편집은 `store.setNotes(_:inRegion:)`로, 드래그 중에는 지역 상태로 그리고 놓을 때 한 번 커밋.
2. 믹서 `public struct MixerView: View { public init(store: ProjectStore, engine: any AudioEngineControlling) }`
   채널 스트립(페이더 dB 눈금, 팬, M/S/R, 피크 미터 + 피크 홀드, 이펙트 슬롯 추가/우회/삭제/순서), 마스터 스트립.
3. 인스펙터 `public struct InspectorView: View`: 선택된 트랙의 신스 패치(파형·ADSR·컷오프)와 선택된 이펙트의 파라미터 편집
   (0...1 값을 `docs/ARCHITECTURE.md`의 의미에 맞는 단위로 표시), 선택된 리전의 이름·시작·길이.
4. 도크용 `public struct DockView: View`: `피아노롤` / `믹서` 탭. arrange-ui의 RootView 슬롯에 주입될 뷰.
5. `#Preview`는 `SilentEngine`과 예제 프로젝트로. 모든 컨트롤에 accessibilityLabel.
끝나면 `docs/status/editors-ui.md` 작성.

## M2 (녹음·편집 기본기) — `docs/ROADMAP.md`, 계약 v2는 `docs/ARCHITECTURE.md`
시작 전: 리드가 이력을 다시 써서 커밋 해시가 바뀌었다. 자기 브랜치를 `main`으로 맞춘 뒤 시작한다.
`docs/requests/lead-integration-followups.md`의 editors-ui 항목을 먼저 처리한다(특히 Theme 토큰 교체와 라이트 모드).
1. 디스토션: 리드가 `EffectParameters.swift`에 표 값으로 넣은 행과 이름·아이콘을 검토하고 다듬는다.
2. 인스펙터 — 오디오 트랙: 입력 채널(장치 채널 수 기준 목록, `engine.inputDevices`), 모노/스테레오, 입력 모니터링.
   → `InspectorView`에 엔진이 필요해지면 `init(store:engine:)`을 추가하고 리드에게 알린다(앱 연결 변경).
3. 인스펙터 — 오디오 리전: 페이드 인/아웃(ms) 숫자 입력 → `setRegionFades`.
4. 믹서: 녹음 대기 중인 오디오 트랙의 스트립에 입력 표시(모니터링 켜짐/꺼짐 상태), 미터는 엔진 값 그대로.
5. 피아노롤: MIDI 키보드로 연주하면 엔진이 소리를 내므로 별도 작업 없음. 건반 클릭 미리듣기와 겹치지 않는지만 확인.
6. 테스트(`Tests/DAWUITests/Editors*`): 페이드 ms ↔ 초 변환·클램프, 입력 채널 목록 생성.

## M3 (믹스·편곡 확장) — `docs/milestones/M3.md`, 계약 v3는 `docs/ARCHITECTURE.md`
core-model M3가 main에 병합된 뒤 시작한다(리드가 알린다).
1. 믹서: 버스 스트립(볼륨·팬·뮤트·이펙트·미터), 버스 추가/삭제/이름, 트랙 스트립의 센드 노브(레벨·프리/포스트)와 출력 선택.
   트랙/버스 스트립에 오토메이션 모드. 페이더·팬 드래그는 모드가 touch/latch면 오토메이션 쓰기.
2. 인스펙터: chorus·limiter·gate 행(리드가 표 값으로 넣음) 라벨·아이콘 검토(SF Symbol 존재 확인), 버스 선택 시 버스 인스펙터.
3. 피아노롤: 벨로시티 레인 옆에 컨트롤러 레인(CC 번호 선택·피치벤드·프레셔), 그리기/지우기 → `setControllers`.
4. 테스트(`Tests/DAWUITests/Editors*`).
