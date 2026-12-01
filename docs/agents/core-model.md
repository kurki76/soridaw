# core-model

소유: `Sources/DAWCore/`(계약 파일의 시그니처는 유지), `Tests/DAWCoreTests/`

## 목표
`ProjectStore`를 제품 수준으로 만든다.
1. 실행취소 그룹화: 드래그 중 연속 편집을 하나로 묶는 `beginGesture(_:)` / `endGesture()` 추가.
2. 편집 API 보강: 리전 복제, 트랙 순서 변경, 트랙 이름·색 변경, 노트 양자화(`quantize(regionID:grid:)`),
   노트 이동/길이/벨로시티 일괄 편집, 리전 겹침 정리 규칙.
3. 오디오 가져오기: `importAudio(from:toTrack:at:)` — 파일을 번들 `audio/`로 복사하고 길이를 받아 리전 생성.
   AVFoundation 없이 구현(길이는 호출자가 초 단위로 전달하는 오버로드를 제공).
4. 저장/열기 견고화: `formatVersion` 검사, 저장 전 프로젝트의 임시 오디오 폴더 → 번들 이동, 오류 타입 정의.
5. 시간 유틸: 마디.박.틱 ↔ 틱 변환, 스냅(`snap(_:grid:)`), 그리드 열거형(1/1…1/32, 셋잇단).
6. 위 전부에 대한 XCTest. 분기 커버리지 높게.
끝나면 `docs/status/core-model.md` 작성.

## M2 (녹음·편집 기본기) — `docs/ROADMAP.md`, 계약 v2는 `docs/ARCHITECTURE.md`
시작 전: 리드가 이력을 다시 써서 커밋 해시가 바뀌었다. 자기 브랜치를 `main`으로 맞춘 뒤 시작한다.
1. 계약 v2 필드 편집 API(모두 실행 취소 1단계):
   `setTrackInput(id:_:)`, `setInputMonitoring(id:_:)`, `setCountIn(bars:)`,
   `setRegionFades(id:fadeIn:fadeOut:)` — 음수는 0, 합이 리전 길이(초)를 넘으면 비율대로 줄인다. 오디오 리전에만 적용.
2. 마커: `addMarker(name:at:) -> UUID`, `renameMarker(id:to:)`, `moveMarker(id:to:)`, `removeMarker(id:)`,
   `nextMarker(after:)`/`previousMarker(before:)`(틱 기준 정렬).
3. 클립보드(값 타입, 시스템 대지와 무관): `copyRegions(ids:) -> RegionClipboard`(가장 앞 리전 기준 상대 위치 보존),
   `pasteRegions(_:toTrack:at:) -> [UUID]`(트랙 종류가 다른 리전은 건너뜀, 새 ID), 잘라내기 = 복사 + `deleteRegions`.
4. 기존 편집이 페이드를 보존: 자르기 → 왼쪽은 fadeIn, 오른쪽은 fadeOut을 갖고 각각 클램프. 왼쪽 트림 → fadeIn 클램프.
5. 요청 처리: `save(to:)`에서 `file`이 절대 경로인 오디오 리전을 번들 `audio/`로 복사하고 상대 이름으로 바꾼다.
6. 테스트: 위 전부 + v1 문서 열기 후 저장 시 v2 기본값이 기록되지 않는지.
`Tests/DAWCoreTests/ContractV2Tests.swift`는 리드 소유다(수정 금지, 다른 파일에 테스트 추가).
