# M3 후속 (리드 → 워크스페이스)

## core-model
- [x] (87eeb3d) `setAutomationMode(busID:_:)`(실행 취소 1단계), `beginAutomationWrite`의 기본 모드가 버스 모드를 따르게(계약 v3.1 `Bus.automationMode`, 리드 반영 완료).
- [x] (df817db, 빈 구간 조각은 음소거·테이크 유지) 컴프 빈 구간에 완전히 들어간 분할 조각: 세그먼트가 없으면 계약상 `content`를 재생한다(무음이어야 함).
  테이크가 있는 리전에서 조각이 빈 구간뿐이면 그 조각을 음소거 리전으로 만들거나 삭제하는 규칙을 정해 구현.
- [x] (869728c) 파일 열기 시 없는 버스를 가리키는 센드·출력 정리(현재 편집 API로는 생길 수 없지만 외부 파일 방어).

## arrange-ui
- [ ] 왼쪽 끝 트림(`RegionEdits.moveLeftEdge` + `mutateRegion`)을 `store.trimRegion(id:start:end:)`로 교체 — 컨트롤러·테이크 보존.
- [ ] 이펙트 슬롯 삭제는 `removeTrackEffect`/`removeBusEffect`를 써서 오토메이션 레인도 정리(editors-ui도 동일).

## editors-ui
- [ ] core-model의 `setAutomationMode(busID:_:)`가 들어오면 `EditorFocus.busAutomationModes`를 지우고 스토어 값으로 교체.
- [x] (38f92f0) 믹서의 이펙트 슬롯 삭제를 `removeTrackEffect`/`removeBusEffect`로 교체.
