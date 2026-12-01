# 리드 상태 (main)

## 완료
- 스캐폴드 커밋 `bbe9bca`.
- 네 브랜치(core-model, audio-engine, arrange-ui, editors-ui) `--no-ff` 병합. 파일 충돌 없음, 계약 파일(Models, EngineContract) 변경 없음.
- 병합 후 의미 충돌 1건 수정: `SoriSession.splitAtPlayhead`의 undo 이름 지정 순서(core-model의 `groupsByEvent = false`와 충돌).
- `DAWUITests` 타깃 추가, arrange-ui·editors-ui가 제출한 테스트 3개 파일 이동. 소유 범위를 AGENTS.md/CLAUDE.md에 반영.
- `Sources/SoriDAW/`: `@main SoriDAWApp`(LiveAudioEngine + ProjectStore → RootView + DockView + InspectorView),
  `EngineWiring`(workingBundleURL로 엔진 로드), `PianoRollBridge`(더블클릭 알림 변환), `AppDelegate`(`swift run` 시 전면 앱),
  `HelpCommands`(마이크 권한 설정 열기).
- 이펙트 단위표를 ARCHITECTURE.md 계약 v1.1로 확정(editors-ui 제안 채택). 앱 연결·테스트 타깃 소유 문서화.
- `docs/APP_PACKAGING.md`(Info.plist, entitlements, 수동 번들). GitHub Actions(macos-15, 기본 Xcode; macos-14 러너는 지원 종료), MIT LICENSE.
- 후속 요청: `docs/requests/lead-integration-followups.md`.

## 검증
- `swift build`, `swift test` 통과: DAWCoreTests 103, DAWAudioTests 64(하드웨어 녹음 1개 건너뜀), DAWUITests XCTest 17 + Swift Testing 41.
- `.build/debug/SoriDAW` 실행 → 창·트랜스포트·어레인지·도크·인스펙터 표시 확인(스크린샷). 녹음·재생은 수동 확인하지 않음.

## 미완료 / 알려진 문제
- 엔진 이펙트 매핑이 계약 v1.1과 아직 다름(audio-engine 후속).
- 도크·인스펙터가 다크 고정이라 라이트 모드 어레인지와 섞여 보임(editors-ui 후속).
- 첫 엔진 로드가 `bundleURL`(저장 전 nil)로 이뤄져, 편집 전에 녹음하면 임시 폴더 절대 경로로 남을 수 있음(arrange-ui 후속).
  실제로는 트랙 R 버튼(편집)이 먼저 일어나므로 재현 가능성은 낮음.
- CI 러너의 Swift 버전이 로컬(6.4)보다 낮을 수 있다.
- 원격 저장소·push 없음.

## M2 (2026-12-01)
- 계약 v2, MIDI 키보드 입력, 네 워크스페이스 M2 병합(파일 충돌 0), 임시 기본 구현 삭제, `PianoRollBridge` 삭제.
- 테스트 373개 통과(하드웨어 포함): DAWCore 156, DAWAudio 105, DAWUI 42+66, SoriDAW 4.
- 알려진 문제(각 status 참고): 모니터링 지연 약 25 ms, 크로스 트랙 다중 이동은 겹침 정리 없음,
  파형 캐시는 파일명 키(디스크에서 바뀐 파일은 다시 열 때 갱신), 포커스 게이팅은 수동 확인 필요.
- 다음: M3(`docs/milestones/M3.md`).
