# arrange-ui 상태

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
