# 구조

## 기본 루프

재사용 가능한 TTS 요약 루프는 다섯 부분으로 구성된다.

1. 글로벌 지침 파일이 에이전트에게 턴 종료 브리핑을 임시 파일에 쓰라고 지시한다.
2. 에이전트가 턴 끝에서 요약 파일을 파일 편집으로 작성한다. 설정 통지 훅이 알려 준 세션 전용 파일이 먼저고, 통지에 경로가 없으면 공용 `tts-summary.txt`다("동시 세션").
3. Stop hook이 턴 종료 후 실행되어 임시 요약 파일을 읽는다.
4. 로컬 TTS 스크립트가 음성을 생성하고 재생한다.
5. 훅이 요약 TXT는 `TTS-Summary/txt`, 음성 WAV는 `TTS-Summary/wav`에 보관하고 각각 최신 10개만 남긴다.

에이전트 본문 응답 중에는 TTS 스크립트를 직접 호출하지 않는다. 직접 재생은 Stop hook의 책임으로 두어야 응답 흐름이 예측 가능하고, 요약 작성과 음성 재생이 분리된다.

## 홈 폴더 경계

가능하면 각 CLI는 자기 홈 폴더 안에 완결된 루프를 가져야 한다.

| 에이전트 | 글로벌 지침 | 임시 요약(세션 전용 / 공용) | 보관 폴더 |
| --- | --- | --- | --- |
| Claude Code | `.claude/CLAUDE.md` | `.claude/TTS-Summary/pending/<세션>.txt` / `.claude/tts-summary.txt` | `.claude/TTS-Summary/txt`, `.claude/TTS-Summary/wav` |
| Codex CLI | `.codex/AGENTS.md` | `.codex/TTS-Summary/pending/<세션>.txt` / `.codex/tts-summary.txt` | `.codex/TTS-Summary/txt`, `.codex/TTS-Summary/wav` |
| Antigravity CLI (`agy`) | `.gemini/GEMINI.md` | `.gemini/TTS-Summary/pending/<세션>.txt` / `.gemini/tts-summary.txt` | `.gemini/TTS-Summary/txt`, `.gemini/TTS-Summary/wav` |

**Antigravity의 홈 폴더는 `.gemini`이고 글로벌 지침 파일 이름은 `GEMINI.md`다.** 별도 상태 폴더 `.antigravitycli`가 생길 수 있지만 훅과 지침은 `.gemini` 아래를 쓴다.

훅 등록 자리가 Claude·Codex와 다르다. Antigravity는 `~/.gemini/config/hooks.json`을 읽으며 스키마가 **이름 붙인 그룹**이다. 그룹마다 `enabled`로 껐다 켤 수 있고, `Stop`·`PreInvocation`은 이벤트 배열 안에 훅 항목이 바로 오는 1단계 배열이며 `PreToolUse`는 `matcher` + 중첩 `hooks` 배열이다. Windows는 wrapper가 재생을 분리해 훅이 곧바로 끝나고, macOS는 `tts_playback.py`가 일회성 launchd 작업으로 합성·재생을 분리하므로 같은 세션에서 낭독을 중지할 수 있다(`references/macos.md` "세 도구의 전문 낭독과 중지").

```json
{
  "antigravity-tts": {
    "enabled": true,
    "Stop": [
      { "type": "command", "command": "<USER_HOME>/.gemini/hooks/stop-tts.sh", "timeout": 60 }
    ],
    "PreInvocation": [
      { "type": "command", "command": "<USER_HOME>/.gemini/hooks/tts-config-context.sh", "timeout": 10 }
    ],
    "PreToolUse": [
      {
        "matcher": "ask_question",
        "hooks": [
          { "type": "command", "command": "<USER_HOME>/.gemini/hooks/ask-question-tts.sh", "timeout": 15 }
        ]
      }
    ]
  }
}
```

Antigravity(`agy` 1.4.12+)의 이벤트 계약은 다음과 같다.

- `PreInvocation`: 매 모델 호출 직전에 최신 설정(사용 여부·상세 정도·이 대화의 요약 파일 경로)을 `{"injectSteps": [{"ephemeralMessage": "[tts-config] ..."}]}` 한 줄로 stdout에 출력한다. 임시 메시지는 현재 호출에만 적용된다.
- `Stop`: 턴 종료 시 실행된다. 요약이 누락되었을 때 첫 정상 멈춤(`executionNum: 1`, `terminationReason: "NO_TOOL_CALL"`, `fullyIdle: true`)이면 stdout에 `{"decision": "continue", "reason": "TTS 요약 누락: ..."}`를 출력해 1회 재작성을 요청하고, 재시도(`executionNum >= 2`)나 비정상 종료는 `{}`로 통과시킨다(종료 코드는 항상 0).
- `PreToolUse`(`matcher: "ask_question"`): `toolCall.args.questions`와 문자열 배열 `options`를 읽어 비동기로 안내하고 stdout에 `{"decision": "allow"}`를 출력한다.
- `PostToolUse`(선택, `matcher: "write_file|edit_file|..."`): 요약 파일을 쓴 직후 API provider 음성을 미리 합성하고 stdout에 `{}`를 출력한다(`references/macos.md` "요약 음성 미리 합성").

## 동시 세션

같은 CLI를 터미널 여러 개에서 동시에 돌리거나 서로 다른 CLI를 함께 돌려도 요약은 사라지지 않고, 먼저 끝난 턴의 음성부터 차례로 이어서 들린다. 두 장치가 이를 맡는다.

**세션 전용 요약 파일.** 요약 파일은 세션마다 따로 둔다: `<에이전트 홈>/TTS-Summary/pending/<세션 식별자>.txt`.

- 세션 식별자는 훅 payload에서 읽는다. Claude·Codex는 `session_id`, Antigravity는 `conversationId`(없으면 환경 변수 `ANTIGRAVITY_CONVERSATION_ID`)다. 영숫자·밑줄·하이픈 1~128자가 아니면 식별자가 없는 것으로 본다.
- 설정 통지 훅이 매 턴 `[tts-config]` 줄에 이 경로를 실어 에이전트에게 알리고 `pending` 폴더를 미리 만든다. 식별자를 얻지 못하면 공용 `tts-summary.txt`를 쓰라는 옛 문구를 낸다.
- Stop hook은 자기 세션 파일이 있으면 그것만 읽고 지운다. 없으면 공용 `tts-summary.txt`로 폴백한다(통지를 받지 못한 턴, 세션 식별자 없이 써 둔 공백 억제 파일). 다른 세션의 파일은 읽지도 지우지도 않는다.
- 요약 누락 가드의 재작성 요구도 세션 파일 경로를 가리킨다.
- Stop까지 가지 못한 턴이 남긴 세션 파일은 하루가 지나면 다음 Stop hook이 치운다(`pending` 바로 아래의 `*.txt`만).

**재생 대기열.** 소리를 내는 모든 경로(응답 완료 요약, 중간 보고, 질문 선택지 안내, 다시 재생, 전문 낭독)는 머신 전역 잠금 하나를 차례로 쥔다. 세 CLI가 같은 잠금을 쓰므로 다른 CLI의 음성과도 겹치지 않는다.

| 플랫폼 | 잠금 | 기다리는 자리 |
| --- | --- | --- |
| Windows | 이름 붙은 뮤텍스 `Global\AgentCliTtsSummaryPlayback`(`tts-config.ps1`의 `Enter-TtsPlaybackQueue`) | Claude·Codex는 Stop hook 안(동기 재생), Antigravity·다시 재생·중간 보고·질문 안내는 분리 프로세스(`play-tts-queued.ps1`, `play-tts-briefing.ps1 -Speak`) |
| macOS | `flock` 잠금 파일(`tts_playback.py --queue`) | launchd로 분리된 재생 작업자. 훅은 기다리지 않는다 |

차례가 제한 시간(Windows Stop hook 240초, Windows 분리 프로세스와 macOS 작업자 600초) 안에 오지 않거나 잠금을 열 수 없으면 기다림을 그만두고 그대로 재생한다. 요약이 들리지 않는 것보다 겹치는 편이 낫기 때문이다. 순서는 요약 파일을 쓴 시각이 아니라 턴이 끝나 재생을 요청한 시각을 따른다.

## 재생 provider 선택

세 CLI가 동일한 provider 옵션을 갖는다. 선택은 에이전트 홈의 `TTS-Summary/tts-config.txt`의 `provider` 한 줄로 한다.

| 값 | 음성 | 비용 | 외부 의존 |
| --- | --- | --- | --- |
| `windows-sapi`(Windows 기본) / `say`(macOS 기본) | OS 내장 | 무료·오프라인 | 없음 |
| `gemini-api` | Gemini API TTS | 유료 API | 동봉 `assets/tts/gemini_tts.py`, Python, `google-genai`(Windows 판만. macOS 판의 기본 모델은 REST 직접 호출), `GEMINI_API_KEY`, (속도 보정) ffmpeg |
| `elevenlabs-api` | ElevenLabs API TTS | 유료 API | 동봉 `assets/tts/elevenlabs_tts.py`, Python(`elevenlabs`), `ELEVENLABS_API_KEY`, ffmpeg(Windows 필수, macOS 선택) |
| `azure-api` | Azure AI Speech TTS | 무료 등급(F0, 월 50만 자) | 동봉 `assets/tts/azure_tts.py`, Python(표준 라이브러리만), `AZURE_SPEECH_KEY`·`AZURE_SPEECH_REGION`, (2배 초과 속도) ffmpeg |

규약: Stop hook은 설정 파일의 `provider`를 읽어 자기와 같은 폴더의 provider 스크립트를 호출한다. 파일이 없거나 값이 인식되지 않으면 OS 내장 provider를 쓴다. provider 스크립트는 성공 시 exit 0, 실패 시 exit 1을 내고, API provider가 실패하면 Stop hook이 OS 내장 provider로 런타임 폴백해 요약이 항상 들리게 한다. 각 provider는 같은 설정 파일에서 자기 음성 항목(`voice_sapi`/`voice_say`, `voice_gemini`(+Windows 판은 `language_code`), `voice_elevenlabs`, `voice_azure`)과 `speed`를 스스로 읽으므로 Stop hook은 요약 텍스트만 넘긴다. 설정이 `enabled=off`면 Stop hook은 재생·보관·요약 누락 가드 없이 남은 요약 파일만 지우고 종료한다. 환경 변수 `TTS_SUMMARY=off`로 띄운 세션(병렬 작업 세션)은 같되 남은 요약 파일을 지우지 않는다(다른 세션 것일 수 있다).

## 요약 언어

요약 언어의 정본은 설정 파일의 `language_code`다. 설정 통지 훅이 매 턴 `언어 영어(en-US)`처럼 알리고, 글로벌 지침 블록은 "그 줄이 알리는 언어로" 쓰라고만 정한다. `--language`는 통지 줄이 없을 때의 기본 언어다(`scripts/render_instruction_block.py`, 기본 한국어). 같은 값을 Azure·Gemini provider가 음성 언어로 쓴다. `/tts language <언어>`는 ko·en·영어 같은 이름이나 `ja-JP` 같은 코드를 받아 `language_code`를 바꾸고, Azure 음성(이름 앞 로캘)이나 say 음성(`say -v '?'`의 로캘)이 새 언어와 다르면 바꿀 항목을 알린다. 음성 항목은 자동으로 바꾸지 않는다. `language_code=auto`면 설정 통지 훅이 payload의 `prompt`(사용자 메시지)를 `tts_language.py`(Windows는 `Get-TtsDetectedLanguage`)로 판정해 `언어 영어(en-US), 이번 사용자 메시지 기준`처럼 구체 언어를 알린다. 모델 답변의 언어는 보지 않는다(사용자와 다른 언어로 답할 때가 있다). 판정 규칙은 문자 종류뿐이다: 한글 → ko-KR, 가나 → ja-JP, 한자만 → zh-CN, 라틴 문자 → en-US. 코드 블록·URL·경로·식별자는 빼고 세고, 슬래시 명령이나 판정할 수 없는 짧은 메시지, payload에 `prompt`가 없는 CLI(agy·pi)는 "이번 사용자 메시지의 언어로, 답변 언어를 따르지 않는다"는 지시로 대신한다. 음성 provider는 같은 규칙으로 요약 글의 언어를 판정해 Azure·Gemini에 넘기고, 판정할 수 없으면 ko-KR이다. 언어마다 음성을 바꾸지 않으므로 여러 언어를 쓰면 Azure 다국어 음성(이름에 `Multilingual`)이 알맞고, `/tts language auto`가 그렇지 않은 음성을 알린다. 훅 스크립트는 질문 선택지 안내의 문장 틀만 한국어로 조립하고, 요약 누락 가드 메시지도 "글로벌 지침의 규칙에 따라"라고만 요구한다.

## 외부 런타임 의존성

이 루프는 외부 TTS CLI나 앱에 런타임 의존하지 않는다. 재생은 OS 내장 기능(Windows SAPI/`System.Speech`, macOS `say`)이나 명시적으로 호출하는 API provider(이 스킬에 동봉된 `assets/tts/gemini_tts.py`·`assets/tts/elevenlabs_tts.py`·`assets/tts/azure_tts.py`. 원본: speech-toolkit https://github.com/Engccer/speech-toolkit )만 사용한다. 글로벌 지침에는 실제로 호출되는 도구만 적는다.

## agents/openai.yaml

저장소 루트의 `agents/openai.yaml`은 Codex/OpenAI 계열 에이전트가 이 스킬을 목록에 노출할 때 쓰는 인터페이스 메타데이터(표시 이름, 짧은 설명, 기본 프롬프트)다.

## 슬래시 명령 (Claude Code)

- **`/tts` 슬래시 명령 (Claude Code 스킬, macOS·Windows 모두 SKILL.md 4단계에서 기본 설치)**: 설정 파일을 열지 않고 대화 중에 사용 여부·속도·상세 정도·선택지·중간 보고 여부·요약 언어를 바꾼다(`/tts off`, `/tts speed 8`, `/tts verbosity 2`, `/tts interim off`, `/tts language en`, 인자 없으면 현재 설정 표시). SKILL.md의 `!` 접두 줄이 설정기를 모델 호출 없이 실행하므로 결정론적으로 값이 바뀌고, 훅이 매 턴 설정 파일을 새로 읽으므로 Stop hook이 읽는 값은 같은 턴의 재생부터, `verbosity`·`language`는 다음 턴의 설정 통지부터 적용된다. `disable-model-invocation: true`라 사용자가 직접 칠 때만 동작한다. 설정은 에이전트 홈마다 하나다. 세션 하나만 끄려면 `TTS_SUMMARY=off`로 띄운다(SKILL.md "선택 훅"). 설정기는 플랫폼별로 둘(macOS `tts-config-set.sh`, Windows `tts-config-set.ps1`)이고 SKILL.md도 각각 `SKILL.md`·`SKILL.windows.md`로 나뉜다. macOS Codex는 `/skills` 메뉴와 `$codex-tts`를 통해 모델의 셸 도구가 같은 설정기를 호출한다(`references/codex-commands.md`).
- **`/tts-replay` 슬래시 명령 (Claude Code 스킬, `/tts`와 함께 기본 설치)**: 직전 턴의 요약 음성 파일을 한 번 더 튼다. 새로 합성하지 않고 `TTS-Summary/wav`에 보관된 파일을 그대로 재생하므로(macOS는 세션 식별자를 알면 그 세션이 마지막으로 만든 음성, 그 밖에는 가장 최근 파일) API provider여도 비용이 없고, 설정의 `enabled`가 off여도 재생한다. `!` 줄의 재생기(macOS `tts-replay.sh`, Windows `tts-replay.ps1`)가 재생을 분리 프로세스로 넘겨 곧바로 돌아온다. 이 턴도 Stop hook을 지나므로 재생기가 `tts-summary.txt`를 공백만 담아 미리 써 두고, SKILL.md는 모델에게 이 턴에 요약을 쓰지 말라고 지시한다. Stop hook은 공백뿐인 요약 파일을 "이 턴은 재생 없음"으로 보고 보관 없이 조용히 지운다(두 플랫폼 공통 계약). 그래야 "다시 재생했습니다"라는 새 요약이 재생 중인 음성 위에 겹치지 않고, 보관함의 "직전" 자리도 그대로 남아 연속 `/tts-replay`가 같은 요약을 튼다. 세션 음소거(`TTS_SUMMARY=off`) 세션에서는 재생만 하고 요약 파일에 손대지 않는다. 보관함이 비었을 때도(음소거 세션 제외) 공백 파일을 먼저 써 두고 안내 한 줄과 exit 0으로 끝난다.
