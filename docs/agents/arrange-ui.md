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
