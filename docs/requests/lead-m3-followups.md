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

## M3 마무리 라운드 (계약 v3.2 이후)
### core-model
- [x] (48fb348) `setPunch(_ settings: PunchSettings)`(실행 취소 1단계, start < end 보정).
- [x] (2e79c2a) 저장 시 `takes[].content`의 절대 경로 오디오도 번들로 복사·상대 경로로(같은 파일 1회 복사) — `docs/requests/audio-engine-v3.md` 2번.
- [x] (0cf4af2) `Take.midiControllers`: `setActiveTake`/컴프 평탄화 시 활성 테이크 컨트롤러를 리전 `midiControllers`로 복사, 분할·트림 시 테이크 컨트롤러도 함께 자르기.
### audio-engine
- [ ] 사이클 녹음에서 테이크마다 `Take.midiControllers` 기록.
- [ ] 플러그인 지연 보정(리미터 등 지연이 있는 이펙트 → 트랙·버스 경로 정렬).
- [ ] 16비트 내보내기 디더(TPDF).
- [ ] 트랙 출력 변경 시 끊김 최소화(가능하면 전체 경로 재연결 피하기).
### arrange-ui
- [ ] 펀치 구간을 `project.punch`로 저장·복원(core `setPunch`), 열 때 엔진에 `setPunch` 전달.
- [ ] 버스·마스터 오토메이션 레인(어레인지 하단 "버스" 영역 또는 접이식 줄).
- [ ] touch/latch 쓰기를 트랙 헤더 팬에도.
### editors-ui
- [ ] `EditorFocus.busAutomationModes` → `bus.automationMode` + `setAutomationMode(busID:_:)`.
- [ ] read 재생 중 페이더·팬·센드 노브가 오토메이션 값을 따라 움직이기(`lane.value(at: transport.position)`로 UI가 계산).
- [ ] 센드 레벨·이펙트 파라미터 드래그도 touch/latch면 오토메이션 쓰기.
- [ ] 마스터 스트립 볼륨 오토메이션(마스터는 모드 없음 → touch로 쓰기).

## M4 이전 남은 것 (core-model 보고)
- 여러 세그먼트로 컴핑된 MIDI 리전은 세그먼트별 테이크 컨트롤러가 평탄화 전까지 들리지 않는다(엔진은 리전 컨트롤러를 재생).
- 활성 테이크의 리전 편집(노트·컨트롤러)이 테이크로 되돌아 쓰이지 않는다 — 테이크 전환 후 돌아오면 편집이 사라짐.
