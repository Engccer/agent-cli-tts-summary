# macOS 구성 참고

## 목차

- [권장 폴더 구조](#권장-폴더-구조)
- [설치](#설치)
- [음성 provider](#음성-provider)
- [say 음성](#say-음성)
- [오디오 파일](#오디오-파일)
- [정리 규칙](#정리-규칙)
- [훅 등록](#훅-등록)
- [Codex 현재 턴 발췌](#codex-현재-턴-발췌)
- [Claude 요약 누락 가드](#claude-요약-누락-가드)
- [질문 선택지 음성 안내](#질문-선택지-음성-안내)
- [/tts 슬래시 명령 (Claude Code)](#tts-슬래시-명령-claude-code)
- [/tts-replay 슬래시 명령 (Claude Code)](#tts-replay-슬래시-명령-claude-code)
- [/tts-read 슬래시 명령 (Claude Code)](#tts-read-슬래시-명령-claude-code)
- [세 도구의 전문 낭독과 중지](#세-도구의-전문-낭독과-중지)
- [요약 음성 미리 합성 (API provider)](#요약-음성-미리-합성-api-provider)

## 권장 폴더 구조

각 에이전트 홈 안에 shell hook을 둔다.

- Claude: `.claude/hooks`
- Codex: `.codex/hooks-macos`
- Antigravity: `.gemini/hooks`

각 훅은 자기 에이전트 홈의 요약 파일(세션 전용 `TTS-Summary/pending/<세션 식별자>.txt`, 없으면 공용 `tts-summary.txt`)을 읽고, 같은 홈 아래 보관 폴더에 TXT와 WAV를 저장해야 한다. 여러 세션을 동시에 돌릴 때의 계약(세션 식별자 출처, 폴백, 재생 대기열)은 `references/architecture.md` "동시 세션"이다. macOS의 재생 대기열은 `tts_playback.py run --queue`다: 재생 작업자가 명령을 실행하기 전에 잠금 파일 `~/Library/Caches/agent-cli-tts-summary/playback.lock`(환경 변수 `TTS_PLAYBACK_LOCK`으로 변경)에 배타 `flock`을 걸고 끝나면 푼다. Stop의 `--speak`, 중간 보고, 질문 안내, `replay`, `read`, pi 확장의 요약 재생이 `--queue`로 돌고, 미리 합성 작업자는 재생 중에도 돌아야 하므로 붙이지 않는다. 잠금을 쥔 채 합성도 하므로 미리 합성본이 없는 API provider는 합성 시간이 줄 안에서 흐른다. 차례가 600초(`TTS_PLAYBACK_QUEUE_WAIT`) 안에 오지 않거나 잠금 파일을 열 수 없으면 기다리지 않고 재생한다. `flock`은 셋 이상이 함께 기다릴 때의 선착순을 보장하지 않는다. 세션 전용 요약 파일은 통지 훅과 Stop hook이 함께 새 판이어야 동작하므로 설치본은 `install_macos_commands.py --update-stop-hook`으로 갱신한다(이 옵션이 `stop-tts.sh`와 `tts-config-context.sh`를 함께 바꾼다). `pause`는 대기 중인 작업도 끊지만 같은 CLI의 작업만 끊는다.

## 설치

- `assets/macos/stop-tts.sh` + `tts_playback.py`(비동기 작업·중지 관리) + `tts-config.sh`(설정 파서, 나머지가 source 하므로 필수) + `tts-config-context.sh`(설정 통지, Claude·Codex `UserPromptSubmit` / Antigravity `PreInvocation` 등록) + `play-tts-briefing.sh`(지침 블록이 부르는 중간 phase 보고) + `ask-question-tts.sh`(질문 선택지 안내, `PreToolUse` 등록) + `tts-presynth.sh`(요약 음성 미리 합성, `PostToolUse` 등록, 선택)를 대상 홈의 훅 폴더(Claude `hooks`, Codex `hooks-macos`, Antigravity `hooks`)에 둔다. API provider를 쓰면 `play-tts-gemini-api.sh`/`play-tts-elevenlabs-api.sh`/`play-tts-azure-api.sh`도 같은 폴더에 두고 `CONVERTER_SCRIPT`를 치환한다. `python3 scripts/install_macos_commands.py --agent agy --update-stop-hook`을 실행하면 Antigravity의 Stop·설정 통지·질문 안내·중간 보고·설정기 스크립트와 낭독 제어 스킬이 한 번에 설치된다.
- Claude Code는 `/tts` 슬래시 명령도 기본으로 설치한다: `assets/macos/tts-config-set.sh`를 같은 훅 폴더에 두고(`AGENT_DIR_NAME`은 `.claude`), `assets/claude/skills/tts/SKILL.md`를 `~/.claude/skills/tts/SKILL.md`로 복사한다. 치환할 경로는 없다. 이 명령이 있어야 사용자가 설정 파일을 열지 않고 `/tts off`·`/tts speed 8`·`/tts verbosity 2`·`/tts interim off`로 바꿀 수 있다. `/tts-replay`도 함께 설치한다: `assets/macos/tts-replay.sh`를 같은 훅 폴더에, `assets/claude/skills/tts-replay/SKILL.md`를 `~/.claude/skills/tts-replay/SKILL.md`로 복사한다. 새 스킬은 다음 세션부터 `/` 메뉴에 나타난다.

## 음성 provider

세 CLI 모두 동일한 provider 옵션을 갖는다. 에이전트 홈의 `TTS-Summary/tts-config.txt`의 `provider`에 다음 값 중 하나를 적으면 `stop-tts.sh`가 같은 폴더의 provider 스크립트를 호출한다. 값이 없거나 인식되지 않으면 `say`를 쓴다.

- `say`(기본): 내장 `say` + `afconvert`/`afplay`. 무료·오프라인.
- `gemini-api`: `play-tts-gemini-api.sh`. 동봉 `assets/tts/gemini_tts.py` + `python3` + `GEMINI_API_KEY`(유료). 동봉 스크립트의 기본 모델(`gemini-3.8-flash-tts`)을 쓰므로 REST로 직접 호출해 `google-genai` 패키지가 필요 없고, 언어를 자동 감지해 `language_code`를 쓰지 않는다.
- `elevenlabs-api`: `play-tts-elevenlabs-api.sh`. 동봉 `assets/tts/elevenlabs_tts.py` + `python3`(`elevenlabs` 패키지) + `ELEVENLABS_API_KEY`(유료). `ffmpeg`가 있으면 WAV로 변환·속도 보정하고, 없으면 MP3 그대로 `afplay`로 재생한다.
- `azure-api`: `play-tts-azure-api.sh`. 동봉 `assets/tts/azure_tts.py` + `python3`(표준 라이브러리만) + `AZURE_SPEECH_KEY`·`AZURE_SPEECH_REGION`(F0 무료 등급 월 50만 자). 키는 `~/.zshenv`에 `export`로 둔다. 훅은 CLI 프로세스의 환경을 물려받으므로 키를 넣기 전에 띄운 세션에는 값이 없는데, 그때 provider가 `zsh -c`로 `~/.zshenv` 값을 읽어 온다. WAV를 직접 받고 속도는 2배까지 SSML `prosody rate`로, 2배 초과분(speed 7.5 초과)만 `ffmpeg atempo`로 보탠다. 키 확인은 `python3 azure_tts.py --list-voices --language-code ko-KR`.

API provider가 실패하면(키 누락, 네트워크 오류 등) `stop-tts.sh`가 `say`로 런타임 폴백해 요약이 항상 들리게 한다.

provider별 음성·속도 설정 파일(에이전트 홈, provider 스크립트가 스스로 읽음):

모두 `TTS-Summary/tts-config.txt` 한 파일의 항목이다.

- `say` 음성: `voice_say` (예: `Yuna (Premium)`)
- Gemini 음성: `voice_gemini` (예: `Puck`). `language_code`는 macOS 판 기본 모델이 쓰지 않는다
- Azure 음성: `voice_azure` (예: `ko-KR-HyunsuNeural`, `ko-KR-SunHiNeural`). 언어는 `language_code`
- ElevenLabs 음성: `voice_elevenlabs`. 동봉 스크립트의 프리셋 이름만 받는다(목록은 `elevenlabs_tts.py --list-voices`)
- 속도(공통): `speed` (1~10, 소수점 허용). `tts_rate_wpm`이 `say -r` 값으로(배율 1.0 = 200wpm), `tts_atempo_filter`가 API provider의 `ffmpeg atempo` 필터로 바꾼다. `say`의 wpm과 Gemini의 atempo 배율은 같은 `tts_tempo`에서 나온다. ElevenLabs는 동봉 스크립트의 자체 기본 속도(1.2배) 위에 atempo가 곱해져 더 빠르다. 곡선은 speed 5를 1.0으로 고정하고 그 위로 2.5칸마다 두 배가 되는 기하 곡선이다(5=200wpm, 7.5=400, 10=800, `say`가 800wpm에서 포화해 상한 4.0). 2.0을 넘는 배율은 `tts_atempo_filter`가 체인으로 나눈다(옛 ffmpeg 호환)
- 사용 여부: `enabled` (`off`면 Stop hook이 재생도 요약 누락 가드도 하지 않고 남은 요약 파일을 지운다. 세션 하나만 끄려면 설정 대신 그 세션을 환경 변수 `TTS_SUMMARY=off`로 띄운다), 상세 정도: `verbosity` (1~3. 설정 통지 훅이 있어야 반영된다), 선택지와 중간 보고: `interim` (macOS 기본 `on`)

## say 음성

가장 단순하고 이식성 높은 macOS provider는 `say`다.

한국어 `say` 음성 예: `Jian (Premium)`, `Minsu (Enhanced)`, `Yuna (Premium)`. 설치된 목록은 `say -v '?'`로 본다. 빠른 재생은 `speed=7.5`(약 400wpm).

사용 가능한 음성 이름은 macOS 버전과 다운로드된 음성에 따라 달라진다. 항상 다음 명령으로 확인한다.

```bash
say -v '?'
```

## 오디오 파일

`say -o`로 오디오 파일을 생성하고 `afconvert`로 WAV로 변환해 보관한다. 속도는 `speed`가 `say -r`로 반영된다(10 = 800wpm 포화). `ffmpeg atempo` 보정은 API provider에만 적용된다.

## 정리 규칙

macOS에서도 Windows와 같은 정리 규칙을 적용한다.

- TXT는 `TTS-Summary/txt`에 보관한다.
- WAV는 `TTS-Summary/wav`에 보관한다.
- 각각 최신 10개만 남긴다.

## 훅 등록

에이전트마다 훅 설정 파일 위치와 이벤트 계약(특히 matcher의 도구명)이 다르다. 아래 예시를 그대로 쓰되 `<USER_HOME>`을 실제 홈 경로로 치환한다(예: `/Users/이름`). 어느 에이전트든 `PreToolUse` 블록(질문 선택지 음성 안내)은 선택이며, 필요 없으면 생략한다.

### Claude Code

`~/.claude/settings.json`의 `hooks` 키에 병합한다. 샘플: `assets/hooks/claude.macos.settings.json`.

```json
{
  "hooks": {
    "Stop": [
      {
        "matcher": "",
        "hooks": [
          { "type": "command", "command": "bash <USER_HOME>/.claude/hooks/stop-tts.sh", "timeout": 300 }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "AskUserQuestion",
        "hooks": [
          { "type": "command", "command": "bash <USER_HOME>/.claude/hooks/ask-question-tts.sh", "timeout": 15 }
        ]
      }
    ],
    "UserPromptSubmit": [
      {
        "hooks": [
          { "type": "command", "command": "bash <USER_HOME>/.claude/hooks/tts-config-context.sh", "timeout": 10 }
        ]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Write|Edit|MultiEdit",
        "hooks": [
          { "type": "command", "command": "bash <USER_HOME>/.claude/hooks/tts-presynth.sh", "timeout": 10 }
        ]
      }
    ]
  }
}
```

`PostToolUse` 블록(요약 음성 미리 합성)은 선택이다. API provider일 때만 동작하며 아래 "요약 음성 미리 합성" 절을 본다.

### Codex CLI

`~/.codex/hooks.json`에 병합한다. 샘플: `assets/hooks/codex.macos.hooks.json`. Claude 예시에서 경로만 바꾸면 되는 것이 아니라 다음 계약 차이를 반영해야 한다.

- 모든 command hook은 stdin으로 JSON payload를 받는다.
- `Stop` payload의 `session_id`, `turn_id`, `transcript_path`, `last_assistant_message`, `permission_mode`, `stop_hook_active`를 사용한다. macOS Codex는 요약 누락 시 `exit 2`로 추가 턴을 요청하지 않는다.
- `Stop`에서는 matcher가 사용되지 않는다.
- `PreToolUse` matcher는 실제 로컬 함수 도구명(`tool_name`)을 쓴다. 선택 질문 도구는 `request_user_input`이다. Claude의 `AskUserQuestion`을 등록하면 훅이 절대 발동하지 않는다.
- `request_user_input`은 협업 모드 제약이 있다: Default 모드에서는 도구 자체가 비활성이라 모델이 호출할 수 없고, Plan 모드에서 사용된다. 질문 훅을 검증하려면 Plan 모드로 전환한 뒤 선택 질문을 유도한다.
- `UserPromptSubmit`은 macOS Codex에서 발동과 추가 컨텍스트 주입이 동작한다. `tts-config-context.sh`는 `hookSpecificOutput.additionalContext` JSON을 출력한다(공식 계약은 일반 텍스트도 허용하지만 옛 버전 호환을 위해 JSON).
- Codex 사용자 훅은 새 등록이나 내용 변경 후 신뢰 상태가 `untrusted` 또는 `modified`일 수 있고, 이때 설정에는 있어도 실행 대상에서 빠진다. Codex의 `hooks/list`가 돌려주는 해당 훅의 `currentHash`와 `trustStatus`로 판정한다. 같은 `UserPromptSubmit` 훅이 여러 개면 화면의 `Completed`는 그중 다른 훅의 결과일 수 있으므로, 모델이 실제 `[tts-config]` 문장을 받는지까지 확인한다.
- `tts-summary.txt`를 `WatchPaths`로 감시해 `stop-tts.sh`를 실행하는 LaunchAgent를 Stop hook과 함께 두지 않는다. 두 소비자가 경쟁하면 LaunchAgent 호출에는 Codex payload가 없어서 먼저 파일을 재생·삭제하고, 이어진 정식 Stop hook은 파일 부재를 누락으로 보고 발췌 경로로 가 같은 턴을 중복 처리한다. `scripts/inspect_tts_loop.py`의 `경쟁 소비자 발견` 항목이 비어 있어야 한다.

```json
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          { "type": "command", "command": "bash <USER_HOME>/.codex/hooks-macos/stop-tts.sh", "timeout": 300, "statusMessage": "Playing Codex TTS summary" }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "request_user_input",
        "hooks": [
          { "type": "command", "command": "bash <USER_HOME>/.codex/hooks-macos/ask-question-tts.sh", "timeout": 15 }
        ]
      }
    ],
    "UserPromptSubmit": [
      {
        "hooks": [
          { "type": "command", "command": "bash <USER_HOME>/.codex/hooks-macos/tts-config-context.sh", "timeout": 10 }
        ]
      }
    ]
  }
}
```

`PostToolUse` 블록(요약 음성 미리 합성, matcher `^apply_patch$`)은 선택이며 샘플에 있다. "요약 음성 미리 합성" 절을 본다.

### Antigravity

`~/.gemini/config/hooks.json`에 이름 붙인 그룹을 병합한다. 샘플: `assets/hooks/antigravity.macos.hooks.json`. `.gemini/hooks`에는 `stop-tts.sh`·`tts_playback.py`·`tts-config.sh`·`tts-config-context.sh`·`ask-question-tts.sh`·`play-tts-briefing.sh`·`tts-config-set.sh`·`tts-presynth.sh`와 쓰려는 API provider 스크립트를 두고 `AGENT_DIR_NAME`이 있는 파일은 `.gemini`로 바꾼다(`python3 scripts/install_macos_commands.py --agent agy --update-stop-hook`으로 일괄 설치 가능).

- `Stop`과 `PreInvocation`은 이벤트 키 바로 아래에 핸들러 배열이 오는 1단계 배열이고, `PreToolUse`는 `[{"matcher": "ask_question", "hooks": [...]}]` 구조다. 선택 이벤트 `PostToolUse`(요약 음성 미리 합성)도 matcher 그룹 배열이며 샘플에 있다.
- `PreInvocation`(`tts-config-context.sh`): 매 모델 호출 직전에 최신 설정과 이 대화의 요약 파일 경로(`conversationId`로 정한 세션 전용 파일, 식별자가 없으면 `~/.gemini/tts-summary.txt`)를 `{"injectSteps": [{"ephemeralMessage": "[tts-config] ..."}]}` 한 줄로 전달한다. 임시 메시지는 현재 호출에만 적용된다.
- `Stop`(`stop-tts.sh`): 합성·재생을 일회성 launchd 작업으로 넘긴 뒤 `{}`를 stdout으로 내고 종료한다(종료 코드 0). 요약 파일이 없으면 첫 정상 멈춤(`executionNum=1`, `terminationReason=NO_TOOL_CALL`, `fullyIdle=true`)에서 `{"decision": "continue", "reason": "TTS 요약 누락: ..."}`를 출력해 1회 재작성을 요청한다.
- `PreToolUse`(`ask-question-tts.sh`, matcher `ask_question`): `toolCall.args.questions`와 문자열 배열 `options`를 읽어 비동기로 안내하고 stdout에 `{"decision": "allow"}`를 출력한다.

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

## Codex 현재 턴 발췌

`python3 scripts/install_macos_commands.py --agent codex --update-stop-hook`으로 Stop hook, 질문·중간보고, 미리 합성(`tts-presynth.sh`), `tts-codex-final.py`, `tts_transcripts.py`, 재생 worker를 함께 갱신한다. 설정과 hooks.json 등록은 보존하고 바뀌는 파일은 백업한다. API provider 스크립트와 해당 converter는 기존 설치본을 유지하며 `voice_azure=ko-KR-YuJinNeural` 같은 사용자 음성을 바꾸지 않는다. `language_code=auto`를 쓰려면 설치된 `play-tts-azure-api.sh`·`play-tts-gemini-api.sh`의 언어 줄을 원본처럼 `tts_speech_language "$TEXT"`로 바꾼다. 바꾸지 않으면 converter가 auto를 받아 Azure는 음성 이름의 로캘로, Gemini는 언어 미지정으로 읽는다. Codex는 훅 내용 변경 후 신뢰 확인이 필요할 수 있다.

요약 파일이 없을 때 `permission_mode=plan`인 최초 `Stop`만 발췌 후보가 된다. payload의 세션·턴·대화 경로와 실제 JSONL의 마지막 턴 `phase=final_answer` 본문을 대조하고 `last_assistant_message`와 정확히 일치할 때만 읽는다. Stop 시점에는 `task_complete`가 아직 없을 수 있으므로 그 이벤트를 필수로 요구하지 않는다. `$codex-tts-read` 등 제어 명령 턴은 제외한다.

발화는 “응답 앞부분입니다.”와 첫 단락의 앞 1~2문장이다. 코드·표·목록으로 시작하거나 문장을 안전하게 선택할 수 없으면 뒤의 산문으로 대체하지 않는다. 처리 기록은 `TTS-Summary/final-fallback/<session_id>.json`의 턴 ID로 잠금 처리한다. 정상 요약 소비·replay/read의 공백 억제·발췌가 같은 잠금을 공유하므로 반복·동시 callback에서도 같은 턴은 한 번만 처리한다. dispatch 실패도 재시도하지 않는다. 이전 완료 응답을 대신 읽거나 LLM을 별도로 호출하지 않으며, 확정할 수 없는 입력은 `log/stop-tts.log`에만 남긴다. payload 없는 `--speak` worker와 중간보고는 이 턴 소비 경로를 거치지 않는다.

질문·중간보고는 세 CLI 모두 `tts_playback.py`의 일회성 worker를 통해 `stop-tts.sh --speak --interim`으로 전달한다. `provider`, 음성, 속도를 최종 요약과 공유하며 중간 발화의 TXT 요약 보관본은 만들지 않는다. API 실패나 provider 스크립트 누락은 세 CLI 모두 로그를 남기고 최종 요약과 같이 say로 폴백한다. 최종 fallback은 `interim=off`여도 최종 응답이므로 동작하고, `enabled=off` 또는 `TTS_SUMMARY=off`이면 재생하지 않는다.

## Claude 요약 누락 가드

`stop-tts.sh`는 에이전트가 요약 파일을 쓰지 않고 턴을 끝내면, 아직 한 번도 재요청하지 않은 경우에 한해 `exit 2`로 응답을 차단하고 요약 작성을 요구한다. Stop hook payload의 `stop_hook_active`가 true면 이미 한 번 재요청한 것이므로 무한루프를 피해 통과한다. 글로벌 지침의 TTS 요약 규칙과 짝을 이뤄 요약 누락을 구조적으로 막는다.

**세션 음소거(`TTS_SUMMARY=off`)**: 동시 세션의 요약은 세션 전용 파일과 재생 대기열 덕분에 모두 차례로 들리지만, 코디네이터가 있는 병렬 작업에서 작업 세션의 요약까지 다 들을 필요는 없다. 그래서 코디네이터 세션만 요약을 쓰고 작업 세션은 쓰지 않는 것이 규칙이며, 그 세션은 런처가 `TTS_SUMMARY=off claude ...`로 띄운다. 훅은 CLI의 자식 프로세스라 이 변수를 상속하므로 `stop-tts.sh`는 설정을 읽은 직후 `tts_session_muted`면 아무것도 하지 않고 `exit 0`한다. `enabled=off` 분기와 달리 남은 요약 파일을 지우지 않고 `pending`의 묵은 파일 정리도 하지 않는다(다른 세션이 쓴 파일일 수 있다). 설정 통지 훅은 같은 조건에서 "쓰지 않는다"와 보고 경로(코디네이터 세션)를 매 턴 알린다. 질문 선택지 안내와 중간 phase 보고도 세 CLI 모두 같은 조건에서 발화하지 않는다. 변수 상속은 재생 없이 확인할 수 있다: `TTS_SUMMARY=off claude -p "확인" --settings <Stop 훅에 env 덤프를 더한 설정>`으로 Stop payload와 함께 변수가 보이고 Stop이 한 번만 호출되면 된다.

설치 후 가드 동작은 재생 없이 직접 검증할 수 있다(요약 파일이 없는 상태에서 실행).

```bash
echo '{"stop_hook_active": false}' | bash ~/.claude/hooks/stop-tts.sh; echo "exit=$?"   # 기대: exit=2
echo '{"stop_hook_active": true}'  | bash ~/.claude/hooks/stop-tts.sh; echo "exit=$?"   # 기대: exit=0
```

`TTS_SUMMARY=off`인 셸(병렬 작업 세션)에서 돌리면 첫 줄도 exit=0이다.

## 질문 선택지 음성 안내

`ask-question-tts.sh`는 선택 질문 도구 호출 직전에 발동하는 PreToolUse hook이다(matcher는 에이전트별 실제 도구명: Claude `AskUserQuestion`, Codex `request_user_input`, Antigravity `ask_question`). stdin의 질문 JSON(`tool_input` 또는 Antigravity의 `toolCall.args`)을 `python3`로 파싱해 "질문 본문 + 선택지 라벨"을 한국어로 조립하고 비동기 재생한다. 세 CLI 모두 공용 provider worker를 쓴다. Claude·Codex의 `options[].label`과 Antigravity의 문자열 배열 `options`를 모두 처리하며, Antigravity(`.gemini`)에서는 stdout에 `{"decision":"allow"}`를 출력한다. 선택지 설명은 스크린리더가 TUI를 탐색하며 읽어 주므로 생략한다. 도구 호출을 절대 차단하지 않으며(어떤 경우에도 `exit 0`), provider·음성·속도는 최종 요약과 공유한다. `ASK_TTS_DRYRUN=1`이면 발화 대신 조립된 문장을 stdout에 출력해 점검할 수 있다. 설정의 `interim=off`면 `play-tts-briefing.sh`와 함께 발화하지 않는다(`enabled`와 별개의 독립 스위치, 상세 정도와 무관).

## /tts 슬래시 명령 (Claude Code)

설정 파일을 열지 않고 대화 중에 사용 여부·속도·상세 정도·선택지와 중간 보고 여부를 바꾸는 사용자 스킬이다. `assets/claude/skills/tts/SKILL.md`를 `~/.claude/skills/tts/SKILL.md`로, 설정기 `assets/macos/tts-config-set.sh`를 `~/.claude/hooks/`로 복사하면 끝난다(설정기는 같은 폴더의 `tts-config.sh`를 source 한다).

```
/tts                 현재 설정 표시
/tts on | off        음성 요약 켬/끔
/tts speed 8         속도 1~10(소수점 허용)
/tts verbosity 2     상세 정도 1~3
/tts interim off     질문 선택지 안내·중간 phase 보고 끔(응답 완료 요약만). 상세 정도와 무관
```

- SKILL.md의 `` !`bash ~/.claude/hooks/tts-config-set.sh "$ARGUMENTS"` `` 줄은 Claude Code가 모델 호출 없이 실행해 출력을 컨텍스트에 넣는다. 값 변경은 스크립트가 하고 모델은 결과 한 줄을 전달만 한다.
- 훅이 매 턴 설정 파일을 새로 읽으므로 `/tts off`는 그 턴의 재생부터 꺼진다. `stop-tts.sh`는 끔 상태에서 남은 요약 파일(자기 세션 파일과 공용 파일)을 지우므로 다음 턴에 이전 요약이 재생되지 않는다.
- 공통 계약(적용 시점, 세션 음소거와의 관계)은 `references/architecture.md` "슬래시 명령 (Claude Code)". Codex 대응 명령은 `references/codex-commands.md`.

## /tts-replay 슬래시 명령 (Claude Code)

직전 턴의 요약 음성 파일을 한 번 더 트는 사용자 스킬이다. `assets/claude/skills/tts-replay/SKILL.md`를 `~/.claude/skills/tts-replay/SKILL.md`로, 재생기 `assets/macos/tts-replay.sh`를 `~/.claude/hooks/`로 복사하면 끝난다(재생기는 같은 폴더의 `tts-config.sh`와 `tts_playback.py`를 사용한다).

- 세션 식별자를 알면 그 세션이 마지막으로 만든 요약 음성을, 모르면 `TTS-Summary/wav`의 가장 최근 파일(wav/aiff/mp3)을 `afplay`로 튼다. 세션별 기록은 Stop 작업자가 `TTS-Summary/replay/<세션 식별자>.txt`에 보관 파일 이름으로 남긴다(중간 보고·질문 안내는 남기지 않는다). 그 세션의 음성이 보관함(최신 10개)에 없으면 다른 세션 것을 틀지 않고 없다고 알린다. Codex·agy의 재생 스킬도 같은 재생기를 쓴다.
- 재생은 등록된 작업자로 분리해 `!` 줄이 곧바로 돌아온다. `!` 줄은 Bash 도구의 2분 제한을 받고 0이 아닌 종료 코드면 스킬 호출이 통째로 중단되므로, 파일이 없을 때도 안내 한 줄과 exit 0으로 끝난다.
- 이 턴의 Stop hook 처리(공백 요약 파일, 세션 음소거)는 `references/architecture.md` "슬래시 명령 (Claude Code)". 모델이 그래도 요약을 쓰면 공백 파일이 덮어써져 보통 턴처럼 동작할 뿐 깨지지 않는다.
- 검증: `TTS_REPLAY_DRYRUN=1 TTS_SUMMARY=off bash ~/.claude/hooks/tts-replay.sh`가 `file=<경로>`와 안내 한 줄을 출력한다(`TTS_SUMMARY=off`가 없으면 실제 홈에 공백 요약 파일을 쓴다). `python scripts/test_tts_replay.py`, 세션별 선택은 `python scripts/test_session_replay.py`.

## /tts-read 슬래시 명령 (Claude Code)

현재 대화의 마지막 완료 응답 전문을 읽는다. 문장·목록·표·링크·인라인 코드는 원문을 보존하고, 여러 줄 코드 블록은 `python 코드 블록입니다.`처럼 언어 표지만 안내한다. 표지가 없으면 `코드 블록입니다.`라고 읽는다. 요약 파일을 쓰는 도구 호출, 도구 결과, 사고 과정, 중간 진행 보고는 읽지 않는다.

설치:

```bash
python3 -m pip install 'markdown-it-py>=3,<5'
python3 scripts/install_macos_commands.py --agent claude --update-stop-hook
```

기존 TTS 루프와 `~/.claude/TTS-Summary/tts-config.txt`를 먼저 준비한다. 설치기는 `tts-config.sh`를 포함한 의존 파일을 함께 설치하며 설정 파일과 Stop hook 등록은 바꾸지 않는다. `--update-stop-hook`은 기존 실행 파일을 백업한 뒤 비동기 재생 버전으로 갱신한다. Python 3, `markdown-it-py`(3.x 또는 4.x), macOS 내장 `say`를 사용한다. Markdown 파서가 지정한 코드 블록의 원문 행만 치환하여 목록·인용문의 중첩도 처리한다. API provider 설정과 무관하게 `voice_say`와 `speed`를 따른다. 사용자가 직접 실행하는 명령이므로 `enabled=off`·`interim=off`여도 읽는다.

`${CLAUDE_SESSION_ID}`를 받아 해당 세션의 JSONL만 읽는다. 현재 대화 가지의 `end_turn` 응답을 고르며, 연속 `/tts-read`·`/tts-replay`·`/tts-pause`의 안내 응답은 건너뛴다. 세션을 특정할 수 없으면 안내하고 종료한다. 전체 전문을 모델에 재작성시키거나 길이를 잘라내지 않는다. 분리한 재생 작업자가 임시 파일로 전문을 전달해 명령행 길이 제한을 피하고 재생 종료 시 파일을 삭제한다. 전문은 요약 보관함에 저장하지 않아 `/tts-replay`의 대상이 바뀌지 않는다.

이 명령도 `/tts-replay`와 같은 공백 요약 파일 계약으로 Stop hook의 추가 낭독을 억제한다. `replay`·`read`·`pause`는 세션 식별자를 알면(Claude 스킬이 넘기는 `"${CLAUDE_SESSION_ID}"` 인자, Codex `CODEX_THREAD_ID`/`CODEX_SESSION_ID`, agy `ANTIGRAVITY_CONVERSATION_ID`) 공백 파일을 그 세션의 요약 파일에, 모르면 공용 `tts-summary.txt`에 쓴다. 음소거 세션은 기존 요약 파일에 손대지 않는다. 재생 오류는 `~/.claude/log/tts-playback.log`에서 확인한다.

검증: `python3 scripts/test_tts_read.py`. 실제 기록을 소리 없이 확인하려면 `TTS_READ_DRYRUN=1 TTS_SUMMARY=off bash ~/.claude/hooks/tts-read.sh <현재-세션-ID>`를 실행한다. 출력 JSON은 음성·속도와 추출된 전문을 담는다. 실제 사용은 Claude에서 `/tts-read`를 입력한다. 개인 스킬은 현재 세션에 자동 반영되며 메뉴에 보이지 않으면 `/reload-skills`를 실행한다. 세션 변수와 갱신 동작의 근거는 [Claude 스킬 문서](https://code.claude.com/docs/en/skills), 기록 경로는 [세션 문서](https://code.claude.com/docs/en/sessions)다.

## 세 도구의 전문 낭독과 중지

| 기능 | Claude | Codex | agy |
| --- | --- | --- | --- |
| 전문 읽기 | `/tts-read` | `$codex-tts-read` | `/tts-read` |
| 현재 낭독 중지 | `/tts-pause` | `$codex-tts-pause` | `/tts-pause` |
| 직전 요약 재생 | `/tts-replay` | `$codex-tts-replay` | `/tts-replay` |

`pause`는 현재 합성·재생 작업을 종료한다. 다음 정상 턴의 자동 요약 설정은 유지하며, 중간 지점에서 재개하는 기능은 아니다. 각 명령은 자신의 에이전트 홈에 등록된 작업만 중지한다. 설치 전에 이미 시작된 추적되지 않는 낭독은 이 명령의 대상이 아니다.

공용 설치기는 `--agent claude|codex|agy`를 받는다. 각 에이전트의 설정 파일이 먼저 필요하다. 기존 파일을 백업하고, 설정과 훅 등록은 보존한다. 요약도 중지하려면 `--update-stop-hook`을 함께 사용한다. `tts_playback.py`·`tts_transcripts.py`를 포함한 의존 파일을 함께 설치하므로 개별 스크립트만 복사하지 않는다. [Codex 안내](codex-commands.md), [agy 안내](agy-commands.md).

요약은 `launchctl submit`의 일회성 작업으로 실행된다. stdin·환경은 사용자만 읽는 요청 파일로 전달하고 작업 시작 시 삭제한다. 프로세스 등록은 `TTS-Summary/playback`에 두며, 중지는 작업 토큰과 PID의 실제 명령을 확인하고 프로세스 그룹을 종료한다. 재생 실패·취소 후 다른 provider로 되살아나지 않도록 합성부터 재생까지 한 그룹으로 관리한다. 오류 로그는 각 에이전트 홈의 `log/tts-playback.log`에 남는다.

## 요약 음성 미리 합성 (API provider)

API provider의 합성 시간(서울 리전 Azure 기준 짧은 요약 0.2~1초, 긴 요약 최대 5초)을 응답 완료 뒤 대기에서 뺀다. 에이전트는 요약 파일을 먼저 쓰고 본문을 출력하므로, 요약 파일이 써지는 순간 `PostToolUse`로 등록한 `tts-presynth.sh`가 일회성 launchd 작업으로 provider를 `TTS_NO_PLAY=1`로 불러 `TTS-Summary/presynth/<키>.wav`(ElevenLabs는 `.mp3`)에 음성을 준비한다. 본문이 출력되는 동안 합성이 끝난다.

- Stop 훅은 provider를 부르기 전에 `tts-presynth.sh --take`로 같은 글의 음성을 꺼내 보관 폴더(`wav/`)로 옮겨 재생한다. 꺼내기는 0.1초 안쪽이다. 합성 중이면 끝날 때까지(최대 20초, `TTS_PRESYNTH_TIMEOUT`) 기다리고, 캐시가 없거나 작업자가 죽었으면 평소대로 합성한다. 재생하면 `log/stop-tts.log`에 `TTS 미리 합성본 재생` 한 줄을 남긴다.
- 캐시 키는 provider·음성·언어·배율·요약 텍스트의 해시다. 요약을 고쳐 쓰거나 설정을 바꾸면 키가 달라져 옛 음성은 쓰이지 않고, 30분 넘은 캐시는 다음 훅 실행 때 지운다. 같은 글을 한 번만 합성하므로 API 사용량은 늘지 않는다(요약을 고쳐 쓴 경우만 늘어난다).
- `say` provider, `enabled=off`, `TTS_SUMMARY=off` 세션에서는 아무것도 하지 않는다. 작업자는 `tts_playback.py`에 등록되므로 `/tts-pause`가 합성 중인 작업도 멈추며, 그때 Stop 훅은 평소대로 합성한다.
- 세 CLI가 같은 스크립트를 쓰고 등록 matcher만 다르다. 훅은 도구 입력에서 경로를 뽑지 않고, 훅 입력 JSON에 `<에이전트 폴더명>/TTS-Summary/pending/<세션 식별자>.txt` 또는 `<에이전트 폴더명>/tts-summary.txt`가 들어 있는지만 본 뒤 디스크의 그 요약 파일을 읽는다(둘 다 있으면 세션 파일).
  - Claude: `Write|Edit|MultiEdit`. 경로는 `tool_input.file_path`.
  - Codex: `^apply_patch$`(별칭 `Edit`·`Write`도 같은 도구). 경로는 `tool_input.command`의 패치 본문(`*** Add File: <절대경로>`)에 있다. code mode `exec` 안에서 부른 `apply_patch`도 발동한다. 새 훅은 Codex `/hooks`에서 신뢰 승인하기 전까지 조용히 건너뛴다.
  - Antigravity: `write_file|edit_file`(옛 이름 `write_to_file|replace_file_content|multi_replace_file_content`도 함께). 경로는 `toolCall.args.Path`. 훅은 동기로 돌고 stdout에 JSON을 기대하므로 스크립트가 `.gemini`에서는 언제나 `{}`를 낸다. 명령은 `bash` 없이 직접 실행되므로 실행 권한이 필요하다.
- 셸 명령(`cat >` 등)으로 요약을 쓴 턴은 파일 쓰기 훅이 걸리지 않아 Stop 훅이 평소대로 합성한다.
- Codex Stop은 요약을 Python으로 읽어 CRLF가 LF로 바뀌므로 캐시 키는 CR을 뺀 텍스트로 계산한다.
- 시험: `python3 scripts/test_tts_presynth.py`(가짜 provider·`afplay`로 무음 검증).
