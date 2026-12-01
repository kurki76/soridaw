# 요청: 버스 오토메이션 모드 저장 (editors-ui → 리드, core-model)

계약 v3의 `Track`에는 `automationMode`가 있지만 `Bus`에는 없다. 믹서의 버스 스트립과 버스 인스펙터에 모드 메뉴(끔/읽기/터치/래치)를
넣었고, 쓰기는 `beginAutomationWrite(owner: .bus(id), laneID:, mode:)`로 정상 동작한다. 다만 모드 값을 저장할 곳이 없어
`EditorFocus.busAutomationModes`(세션 UI 상태)에 둔다 — 파일을 다시 열면 읽기로 돌아가고, 엔진은 버스 모드가 끔인지 알 수 없다.

제안
- 계약: `Bus.automationMode: AutomationMode`(JSON 생략 가능, 기본 `.read`) — `Track`과 같은 규칙.
- core-model: `setAutomationMode(busID:_:)` (실행 취소 1단계), `beginAutomationWrite`의 기본 모드가 버스 모드도 따르도록.
- 반영되면 editors-ui가 `EditorFocus.busAutomationModes`를 지우고 스토어 API로 바꾼다(`BusStripView`, `BusInspectorView`).
