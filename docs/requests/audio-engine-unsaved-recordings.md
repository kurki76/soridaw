# 요청: 저장 전 녹음 파일을 번들로 옮기기 (audio-engine → core-model)

## 배경
`LiveAudioEngine.startRecording()`은 번들이 없을 때(저장 전 프로젝트) 녹음 WAV를
임시 폴더(`$TMPDIR/SoriDAW-Recordings/`)에 쓰고, 리전의 `RegionContent.audio(file:)`에
**절대 경로**를 넣는다. 번들이 있으면 기존 규칙대로 `audio/` 기준 상대 파일명만 넣는다.

엔진의 경로 해석 규칙(`AudioFileCache.resolve`):
- `/`로 시작 → 절대 경로 그대로
- 그 외 + 번들 있음 → `<bundle>/audio/<file>`
- 그 외 + 번들 없음 → `$TMPDIR/SoriDAW-Recordings/<file>`

## 요청
`ProjectStore.save(to:)`에서 `file`이 절대 경로인 오디오 리전을 발견하면
파일을 `<bundle>/audio/`로 복사하고 리전의 `file`을 파일명(상대 경로)으로 바꿔 주세요.
(`importAudio`와 같은 처리를 녹음 파일에도 적용하는 것.)
