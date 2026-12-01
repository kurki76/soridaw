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
