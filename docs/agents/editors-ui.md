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
