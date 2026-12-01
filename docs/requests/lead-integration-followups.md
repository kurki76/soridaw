# 통합 후속 작업 (리드 → 각 워크스페이스)

main에 네 브랜치를 병합하고 앱을 연결했다. 각 워크스페이스는 main을 다시 가져온 뒤 아래를 처리한다.
처리하면 이 파일의 해당 항목에 ✅와 커밋 해시를 적는다.

## audio-engine
- [x] (ca40d24) `EffectMapping`을 `docs/ARCHITECTURE.md`의 이펙트 표(계약 v1.1)에 맞춘다.
  현재 차이: attack 최소 0.5 ms(표 0.1 ms), release 최대 2000 ms(표 3000 ms), delay time 최소 10 ms(표 1 ms),
  기본값(compressor threshold 0.6/ratio 0.4/attack 0.2/release 0.3, delay time 0.25/feedback 0.3)이 표와 다름.
  표의 범위와 기본값을 테스트로 고정한다.

## arrange-ui
- [x] ✅ 94bf6f8 `RootView.connectEngine`과 `SoriSession`의 `engine.load`에 `store.bundleURL` 대신 `store.workingBundleURL`을 넘긴다.
  (앱이 `onChange`를 먼저 연결하므로 편집 후에는 맞지만, 첫 로드는 아직 `nil`이다. 저장 전 녹음이 번들로 옮겨지지 않는 원인.)
- [x] ✅ 94bf6f8 (직접 undo 그룹 대신 `beginGesture`/`endGesture` 사용) 리드가 병합 중 `SoriSession.splitAtPlayhead`를 고쳤다(296f85d): core-model이 `groupsByEvent = false`로 바꿔서
  `endUndoGrouping()` 뒤 `setActionName`이 오류였다. 다른 곳에서 직접 undo 그룹을 열 때도 같은 순서를 지킨다.
- [x] ✅ 94bf6f8, aa6c329 (다른 트랙으로의 다중 이동·⌥복사는 대응 API가 없어 `apply` 1회 유지) core-model API로 교체: 트랙 순서 `moveTrack(id:to:)`/`moveTracks(fromOffsets:toOffset:)`, 다중 이동 `moveRegions(ids:by:)`,
  복제 `duplicateRegions(ids:)`, 음소거 `setRegionMuted(ids:_:)`. 오디오 드래그 앤 드롭은 `importAudio(from:toTrack:at:)`로 구현.
- [x] ✅ 89d15a0 editors-ui 요청: 메뉴 단축키(Delete 등)는 어레인지에 포커스가 있을 때만 동작하게(`focusedValue`).
- [x] ✅ 94bf6f8 (MIDI 리전만) 더블클릭 시 `DockView.openPianoRoll`(object: `UUID`)도 함께 보내면 앱의 `PianoRollBridge`를 지울 수 있다.

## editors-ui
- [x] (9481e86) `Inspector/EditorStyle.swift`의 지역 상수를 `Theme/` 토큰(`SoriColor`, `ThemePalette`, `TrackPalette`, `SoriFont` 등)으로 교체.
  현재 화면에서 어레인지는 라이트, 도크·인스펙터는 다크로 고정되어 섞여 보인다.
- [x] (5908d7e, 9357c18) `NoteGrid`·`BarBeatTick`을 core-model `TimeGrid`로 교체. 페이더·팬·슬라이더는 `beginGesture`/`endGesture`로 드래그 중 실시간 반영.
- [x] (1b59856, 리드가 브리지 삭제) `.soriOpenPianoRoll`(userInfo `regionID`)을 직접 받도록 바꾸면 브리지를 지울 수 있다(arrange-ui 항목과 둘 중 하나만).

## core-model
- [x] `audio-engine-unsaved-recordings.md`: 스테이징 번들(`workingBundleURL`)로 이미 해결됨. 엔진이 그 URL로 로드되면
  녹음이 `<staging>/audio/`에 상대 이름으로 쓰이고 `save(to:)`가 복사한다. 남은 일은 arrange-ui 첫 로드 항목.
- [x] (선택) 절대 경로 오디오 리전이 남아 있으면 `save(to:)`에서 번들로 복사하는 방어 처리. ✅ 8b93f7d
