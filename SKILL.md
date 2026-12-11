---
name: agent-cli-tts-summary
description: "Claude Code, Codex CLI, Antigravity CLI, pi 같은 로컬 코딩 에이전트 CLI에 TTS 턴 요약 기능(요약 언어 선택 가능, 기본 한국어)을 설치, 점검, 이식, 복구할 때 사용한다. 새 컴퓨터 셋업, 훅 기반 TTS 요약 루프 마이그레이션, 각 에이전트 폴더 안에서 루프가 완결되는지 검증, 음성 재생 실패 디버깅, 음성 요약 켜고 끄기·속도·상세 정도·프로바이더·음성을 한 설정 파일(tts-config.txt)로 관리, OS 내장 음성 대신 고품질 Gemini API·ElevenLabs API·Azure AI Speech 음성으로 전환, 요약 누락 방지 가드나 질문 선택지 음성 안내 같은 보조 훅 추가, 훅/스크립트/글로벌 지침 관계 정리에 적합하다."
metadata:
  version: "1.31.0"
---

# Agent CLI TTS Summary

## 개요

이 스킬은 코딩 에이전트 CLI의 응답 요약을 음성으로 듣기 위한 훅 기반 TTS 루프를 재사용 가능한 형태로 정리한다. 에이전트가 턴 종료 시 요약 파일에 요약을 쓰고, Stop hook이 그 파일을 읽어 음성을 생성·재생한 뒤 TXT와 WAV 보관본을 각 에이전트 홈 폴더 아래에 정리한다. 요약 파일은 세션마다 따로 두고 재생은 대기열로 차례를 세우므로, 여러 세션·여러 CLI를 동시에 돌려도 요약이 사라지거나 겹치지 않는다(`references/architecture.md` "동시 세션"). 요약 언어는 설정 파일의 `language_code`로 고르고(`/tts language <언어>`로도 바꾼다) 기본값은 한국어다.

사용 여부·속도·상세 정도·선택지와 중간 보고 여부·프로바이더·음성은 에이전트 홈의 `TTS-Summary/tts-config.txt` 한 파일이 정본이며, 훅과 재생 스크립트가 모두 이 파일을 읽는다. 글로벌 지침 블록은 최소한의 계약만 담고, 요약을 쓸지와 분량은 매 턴 설정 통지 훅이 알린다.

핵심 설계 원칙은 에이전트별 내부 완결성이다. Claude, Codex, Antigravity가 서로의 스크립트나 보관 폴더를 침범하지 않도록 `.claude`, `.codex`, `.gemini` 안에 가능한 한 완결된 루프를 둔다. 이 루프는 외부 TTS CLI나 앱에 런타임 의존하지 않으며, 기본 재생은 OS 내장 기능(Windows SAPI, macOS `say`)만 쓴다. 설정의 `provider`로 API 음성을 선택할 수 있다. macOS의 요약·질문·중간보고는 세 CLI 모두 같은 provider를 쓴다. API가 실패하면 세 CLI 모두 로그를 남기고 내장 음성으로 폴백한다.

## 이식성 / 외부 의존

새 컴퓨터에서 이 스킬을 그대로 수행하기 전에 무엇이 자체 완결적이고 무엇을 함께 챙겨야 하는지 먼저 파악한다.

- **OS 내장 음성 기반 기본 루프**: Windows는 `stop-tts.ps1` + `play-tts-windows-sapi.ps1` + `tts-config.ps1`과 내장 `System.Speech`를 쓴다. macOS는 `stop-tts.sh` + `tts-config.sh` + `tts_playback.py`, Python 3와 내장 `say`/`afconvert`/`afplay`/`launchctl`을 쓴다. 외부 TTS 앱이나 API 키는 필요 없다.
- **macOS 전문 읽기**: 세 도구 모두 훅이 실행하는 Python 3 환경에 `markdown-it-py` 3.x 또는 4.x가 필요하다. `python3 -m pip install 'markdown-it-py>=3,<5'`로 설치한다. 전문 읽기는 API provider와 무관하게 내장 `say`와 `voice_say`·`speed` 설정을 사용한다.
- **API provider의 전제(스크립트는 동봉, 키·런타임만 준비)**: 고품질 API provider 3종은 이 스킬에 동봉된 `assets/tts/gemini_tts.py`·`assets/tts/elevenlabs_tts.py`·`assets/tts/azure_tts.py`를 호출하므로 다른 스킬이나 저장소를 추가로 설치할 필요가 없다(Gemini·ElevenLabs·Azure 원본은 speech-toolkit 저장소이며 사본을 동봉했다: https://github.com/Engccer/speech-toolkit ). Gemini·ElevenLabs는 유료, Azure는 무료 등급(F0)이 있고, API가 실패하면 OS 내장 provider로 폴백한다.
  - Gemini provider(`play-tts-gemini-api.ps1`/`.sh`): Python + `GEMINI_API_KEY` + (속도 보정 시) `ffmpeg`. macOS 판은 동봉 스크립트의 기본 모델(`gemini-3.8-flash-tts`, REST 직접 호출)을 써서 `google-genai` 패키지가 필요 없고 설정의 `language_code`를 쓰지 않는다. Windows 판은 `gemini-3.1-flash-tts-preview`를 지정해 `google-genai` 패키지가 필요하고 `language_code`를 넘긴다.
  - ElevenLabs provider(`play-tts-elevenlabs-api.ps1`/`.sh`): Python + `elevenlabs` 패키지 + `ELEVENLABS_API_KEY`. Windows 판은 MP3를 WAV로 바꾸기 위해 `ffmpeg`가 필수다(macOS는 `afplay`가 MP3를 재생하므로 선택).
  - Azure provider(`play-tts-azure-api.ps1`/`.sh`): Python(표준 라이브러리만) + `AZURE_SPEECH_KEY`·`AZURE_SPEECH_REGION`. WAV를 직접 받고 속도는 2배까지 SSML `prosody`로 적용한다. `ffmpeg`는 2배를 넘는 속도(speed 7.5 초과)에만 쓰고, 없으면 2배로 재생한다. 키가 프로세스 환경에 없으면 Windows는 사용자 환경 변수에서, macOS는 `~/.zshenv`에서 읽는다(키 저장 뒤 재시작하지 않은 세션 대비).
- **반드시 치환할 값**: `assets/hooks/*.json`의 `<USER_HOME>`은 실제 홈 경로로 바꿔야 한다. `inspect_tts_loop.py`로 실제 홈과 폴더 구조를 먼저 확인한 뒤 치환한다. 그대로 붙여넣지 않는다.
- **인코딩 주의**: `assets/windows/*.ps1`은 한글 주석 때문에 UTF-8 with BOM으로 저장돼 있다. 복사·수정 시 BOM을 보존해야 한다. BOM이 빠지면 Windows PowerShell 5.1이 파일을 ANSI로 읽어, 한글로 끝나는 줄이 다음 줄을 삼키는 파싱 오류가 생길 수 있다(`references/troubleshooting.md` 참고).
- **전제 런타임(스킬 밖이지만 필요)**: Windows는 PowerShell + 최소 1개의 SAPI 음성(기본 음성으로 충족, NaturalVoice는 선택), macOS는 내장 음성 도구와 Python 3가 필요하다. 점검·지침 생성 스크립트, macOS 재생 관리·질문 선택지 안내·Codex 설정 통지, API provider도 Python을 쓴다. 훅 실행 환경에서 `python3`를 찾을 수 있는지 확인한다.

## 작업 흐름

**pi(macOS)** 요청은 [references/pi.md](references/pi.md)를 읽고 `scripts/install_pi_tts.py`를 사용한다. pi 1.1.0의 확장 이벤트로 설정 통지·누락 보충·최종 재생을 연결하므로 아래 Claude·Codex의 훅 JSON 등록이나 글로벌 지침 생성 단계를 적용하지 않는다. 설치 후 실제 선택 모델의 파일 작성과 음성 생성·재생을 검증한다.

1. 기존 에이전트 홈 폴더를 먼저 점검한다.
   - `scripts/inspect_tts_loop.py --root <사용자-홈>`으로 글로벌 지침, 훅 설정, 훅 스크립트, 설정 파일(`TTS-Summary/tts-config.txt`), 보관 폴더를 확인한다.
   - `경쟁 소비자 발견`이 나오면 먼저 제거한다. 특히 macOS에서 `WatchPaths` LaunchAgent와 Codex Stop hook이 같은 `tts-summary.txt`를 함께 읽으면 LaunchAgent가 파일을 먼저 삭제하고, 정식 Stop hook이 같은 턴을 누락으로 잘못 처리해, 계획 모드에서는 발췌가 한 번 더 재생된다. 일회용 요약 파일의 소비자는 에이전트별로 하나만 둔다.
   - Claude, Codex, Antigravity가 각각 `.claude`, `.codex`, `.gemini` 안에서 자체 스크립트와 보관 폴더를 쓰는지 확인한다.

2. 설정 파일을 설치하고 요약 언어와 재생 provider를 사용자와 확인한다.
   - **설정 파일**: `assets/windows/tts-config.txt`(또는 `assets/macos/tts-config.txt`)를 대상 에이전트 홈의 `TTS-Summary/tts-config.txt`로 복사한다. **이미 있으면 덮어쓰지 않는다.** 이 파일이 `enabled`(on/off), `speed`(1~10), `verbosity`(1~3), `interim`(on/off: 질문 선택지 안내·중간 phase 보고 여부), `provider`, 프로바이더별 음성, `language_code`의 유일한 정본이다. 훅이 매 턴 이 파일을 새로 읽으므로 세션을 다시 띄울 필요가 없다. Stop hook이 읽는 값(`enabled`·`speed`·`provider`·음성)은 그 턴의 재생부터, 설정 통지 훅이 읽는 `verbosity`는 다음 턴의 통지부터 적용된다.
   - **요약 언어**: 기본값은 한국어다. 사용자가 다른 언어를 원하는지 한 번 확인하고, 특별한 선택이 없으면 한국어로 진행한다. 선택한 언어는 설정 파일의 `language_code`(요약 언어의 정본, 설정 통지 훅이 매 턴 알린다)와 음성 항목(`voice_sapi`/`voice_say`, `voice_elevenlabs`, `voice_azure`), 5단계 지침 블록의 기본 언어(`--language`)에 함께 반영한다. 질문 선택지 안내는 문장 틀을 한국어로 조립한다.
   - **재생 provider**: 기본값은 OS 내장 음성(Windows SAPI, macOS `say`)이며 무료·오프라인이다. 사용자가 고품질 음성을 원하면 Gemini API·ElevenLabs API(유료 API 키 필요)나 Azure AI Speech(무료 등급 있음)를 선택할 수 있다(세 CLI 공통). 선택 결과는 설정 파일의 `provider`에 적는다: Windows `windows-sapi`(기본)/`gemini-api`/`elevenlabs-api`/`azure-api`, macOS `say`(기본)/`gemini-api`/`elevenlabs-api`/`azure-api`. 값이 인식되지 않으면 OS 내장 음성을 쓴다.
   - **선택지·중간 보고(interim)**: `on`이면 질문 선택지 안내와 중간 phase 보고도 읽고, `off`면 응답 완료 요약만 읽는다. 상세 정도와 무관한 독립 스위치이며, 두 소비자(`ask-question-tts`, `play-tts-briefing`)가 이 값을 결정론적으로 확인한다. 기본값은 macOS `on`, Windows `off`다. Windows에서 질문 선택지 안내를 쓰려면 `on`으로 바꾼다.
   - **상세 정도(verbosity)**: 요약 분량을 1~3단계로 정한다(1은 1~2문장, 2는 3~6문장, 3은 7문장 이상). 이 값이 실제로 반영되려면 아래 "선택 훅"의 설정 통지 훅(Claude·Codex는 `UserPromptSubmit`, Antigravity는 `PreInvocation`)이 필요하다.

3. 플랫폼별 구현 방식을 선택한다.
   - Windows: PowerShell 훅을 기본으로 사용한다. 세 CLI 모두 SAPI/NaturalVoice 음성을 기본으로 쓰고, 설정 파일의 `provider`로 Gemini API·ElevenLabs API·Azure AI Speech TTS로 전환할 수 있다(실패 시 SAPI 폴백). 자세한 내용은 `references/windows.md`를 본다.
   - macOS: shell hook과 `say` 음성을 기본으로 사용한다. 설정 파일의 `provider`로 Gemini API·ElevenLabs API·Azure AI Speech TTS로 전환할 수 있다(실패 시 `say` 폴백). 필요하면 `afplay`나 `ffmpeg` 후처리를 함께 쓴다. 자세한 내용은 `references/macos.md`를 본다.

4. 스크립트를 설치한다.
   - 처음부터 작성하지 말고 `assets/`의 검증된 템플릿을 복사해 경로만 치환한다. 각 파일 상단의 `$AgentDirName`(Windows) 또는 `AGENT_DIR_NAME`(macOS) 한 줄만 대상 에이전트 폴더명으로 바꾸면 된다(복사한 모든 파일에서 같은 값으로).
   - 플랫폼별로 복사할 파일과 Claude Code `/tts`·`/tts-replay` 설치: Windows는 `references/windows.md` "설치", macOS는 `references/macos.md` "설치".
   - macOS 세 도구의 전문 낭독·중지는 `python3 scripts/install_macos_commands.py --agent claude|codex|agy --update-stop-hook`으로 설치한다. 기존 설정을 먼저 준비하고 `references/macos.md`의 "세 도구의 전문 낭독과 중지" 절을 따른다.
   - `$ConverterScript`/`CONVERTER_SCRIPT`에는 이 스킬에 동봉된 `assets/tts/gemini_tts.py`·`assets/tts/elevenlabs_tts.py`·`assets/tts/azure_tts.py`의 절대 경로를 넣는다(예: `~/.claude/skills/agent-cli-tts-summary/assets/tts/gemini_tts.py`). 이 스킬의 실제 설치 폴더를 확인해 치환한다.
   - 파일 지도와 비밀값 금지 등 주의는 `assets/README.md`를 본다.
   - macOS Codex에는 기본 루프를 설치한 뒤 `python3 scripts/install_codex_commands.py`로 설정·재생 명령도 설치한다. 기존 설정과 훅 등록은 보존하고, 바뀌는 명령 파일은 백업한다. `/skills`에서 `codex-tts`·`codex-tts-replay`를 선택하거나 `$codex-tts off`·`$codex-tts-replay`로 호출한다. `/tts`라는 직접 슬래시 별칭과 Claude의 `!` 셸 전처리는 제공하지 않는다. 상세: `references/codex-commands.md`.

5. 글로벌 지침을 갱신한다.
   - `scripts/render_instruction_block.py`로 에이전트·플랫폼·요약 언어에 맞는 TTS 지침 블록을 생성한다(`--language`, 기본 한국어). 블록은 요약 파일 경로, 작성 순서, 일회용 파일, 문체, 통지가 없을 때의 기본값(켬·3~6문장), 병렬 작업 세션 규칙, 중간 보고 명령, 설정 파일 위치를 담는다. 분량·사용 여부·요약 언어는 설정 통지 훅이 매 턴 알리므로 지침에 다시 적지 않는다.
   - 생성한 블록을 `CLAUDE.md`, `AGENTS.md`, `GEMINI.md` 상단 가까이에 넣는다.
   - 지침의 임시 요약 파일 경로와 보관 폴더 경로가 실제 훅 스크립트의 경로와 일치해야 한다.

6. Stop hook을 등록한다.
   - `assets/hooks/`의 설정 샘플을 플랫폼·에이전트에 맞게 고른다(Windows: `claude.windows.settings.json` / `codex.windows.hooks.json` / `antigravity.windows.hooks.json`, macOS: `claude.macos.settings.json` / `codex.macos.hooks.json` / `antigravity.macos.hooks.json`). 경로를 치환해 각 에이전트 설정에 병합한다. 훅 이벤트·matcher 계약은 에이전트마다 다르므로 다른 에이전트의 샘플을 경로만 바꿔 재사용하지 않는다(선택 질문 도구명은 Claude `AskUserQuestion`, Codex `request_user_input`, Antigravity `ask_question`이다. `references/macos.md` 훅 등록 절 참고).
   - 훅은 에이전트가 작성한 임시 요약 파일(세션 전용 `TTS-Summary/pending/<세션 식별자>.txt`, 없으면 공용 `tts-summary.txt`)을 읽고, 같은 홈 아래 `TTS-Summary/txt`·`TTS-Summary/wav`에 보관하며 각각 최신 10개만 남긴다.
   - 템플릿은 실패 시 CLI 턴을 깨지 않도록 조용히 종료하고, 필요하면 fallback 알림음을 낸다.
   - Codex는 새로 추가하거나 내용이 바뀐 사용자 훅을 별도로 신뢰해야 실행한다. 대화형 신뢰 확인을 완료하거나 `hooks/list`의 해당 `key`가 `trustStatus=trusted`인지 확인한다. 같은 이벤트에 다른 훅이 있으면 화면의 `Completed` 한 줄만으로 목표 훅 실행을 판정하지 않는다.

7. 끝까지 검증한다.
   - 짧은 에이전트 응답을 한 번 발생시킨다.
   - 임시 요약 파일이 생성되고 훅에 의해 처리되는지 확인한다.
   - `TTS-Summary/txt`와 `TTS-Summary/wav`에 새 보관본이 생기는지 확인한다.
   - `interim=on`이면 `ASK_TTS_DRYRUN=1`로 질문 선택지 안내가 문장을 조립하는지, `BRIEFING_TTS_DRYRUN=1`로 중간 보고가 설정을 읽는지 확인한다. `TTS_REPLAY_DRYRUN=1`이면 `/tts-replay` 재생기가 소리 없이 고른 파일 경로만 출력하므로 최신 파일 선택을 무음으로 검증할 수 있다. 이 모드도 공백 요약 파일을 쓰므로 실제 홈에서 돌릴 때는 `TTS_SUMMARY=off`를 함께 준다.
   - Claude Code는 새 세션에서 `/tts`를 쳐서 현재 설정 한 줄이 나오는지, `/tts-replay`를 쳐서 직전 음성이 다시 들리고 그 턴에 새 요약이 겹쳐 재생되지 않는지 확인한다(macOS·Windows 공통).
   - Windows에서는 음성 재생 때 별도 콘솔 창이 뜨지 않는지도 확인한다.

## 선택 훅

macOS Claude·Codex·agy의 전문 낭독 명령은 현재 세션의 마지막 완료 응답을 원문 그대로 읽는다. 코드 블록은 종류만 안내하고 요약 작성 도구 호출은 제외한다. `markdown-it-py`와 내장 `say`, 기존 음성·속도 설정을 사용한다. 설치와 검증은 `references/macos.md`의 `/tts-read` 절을 본다.

기본 요약 루프 위에 더하는 보조 기능이다. 모두 같은 설정 파일을 읽으며, 없어도 요약 재생 자체는 동작한다.

- **요약 누락 처리 (Stop hook 내장)**: macOS Codex는 추가 모델 턴을 요청하지 않는다. 요약이 없으면 계획 모드 Stop의 세션·턴·대화 경로·final 본문을 대조해 현재 응답 앞 1~2문장을 한 번만 발췌한다. 확정 불가는 로그만 남긴다. 상세는 `references/macos.md`의 현재 턴 발췌 절을 따른다. Claude와 Windows Codex는 `exit 2`로, Antigravity(`agy`)는 첫 정상 멈춤(`executionNum=1`)에서 `{"decision": "continue", "reason": "..."}` JSON으로 1회 재요청 가드를 걸며, `enabled=off`면 가드와 재생 없이 남은 요약 파일을 지운다.
- **세션 음소거 (`TTS_SUMMARY=off`)**: 환경 변수 `TTS_SUMMARY=off`로 띄운 세션(병렬 작업 세션. `parallel-sessions` 스킬의 런처가 심는다)에서는 Stop hook이 가드도 재생도 하지 않고 요약 파일에 손대지 않으며(남은 파일은 코디네이터 것일 수 있다), 설정 통지 훅이 매 턴 그 사실과 보고 경로(코디네이터 세션)를 알린다. 설정 파일의 `enabled`가 에이전트 홈 전체 스위치라면 이 변수는 그 프로세스 트리 하나의 스위치다. 훅은 CLI의 자식 프로세스라 이 변수를 상속한다. macOS에서는 세 CLI 모두 질문 선택지 안내와 중간 phase 보고도 음소거를 따른다. Windows의 질문 안내·중간 보고(`play-tts-briefing.ps1`)는 `TTS_SUMMARY`를 확인하지 않아 음소거 세션에서도 들린다.
- **설정 통지 (UserPromptSubmit / PreInvocation hook)**: 매 턴 설정 파일을 읽어 사용 여부와 상세 정도를 `[tts-config]`로 시작하는 한 줄로 에이전트에 알린다. Stop hook 시점에는 요약이 이미 쓰인 뒤라 `verbosity`를 반영할 수 없으므로 이 훅이 담당한다. `assets/windows/tts-config-context.ps1`, `assets/macos/tts-config-context.sh`. 통지 한 줄이 상세 정도별 문장 수(1~2 / 3~6 / 7 이상)까지 담으므로 지침 블록에는 분량 표가 없다. Claude는 일반 텍스트, Codex는 `hookSpecificOutput.additionalContext` JSON(`UserPromptSubmit`), Antigravity는 매 모델 호출 직전에 최신 설정을 `injectSteps[0].ephemeralMessage` JSON(`PreInvocation`)으로 전달한다. Windows 등록과 전달 확인은 `references/windows.md` "훅 등록".
- **질문 선택지 음성 안내 (PreToolUse hook)**: 선택 질문 도구 호출 직전, 질문 본문과 선택지 라벨을 한국어로 조립해 음성으로 읽어 준다(선택지 설명은 스크린리더 TUI 탐색과 중복되므로 생략). 도구 호출을 절대 차단하지 않고 백그라운드로 재생한다(Antigravity는 stdout에 `{"decision":"allow"}`를 반환). 설정의 `interim=off`면 발화하지 않는다. 스크립트는 `assets/macos/ask-question-tts.sh`와 `assets/windows/ask-question-tts.ps1` 하나씩으로 세 CLI 공용이며, 등록 matcher만 에이전트별 실제 도구명(Claude `AskUserQuestion`, Codex `request_user_input`, Antigravity `ask_question`)을 쓴다. Windows 판은 같은 폴더의 `play-tts-briefing.ps1`을 숨김 분리 프로세스로 띄워 발화한다.
- **요약 음성 미리 합성 (macOS PostToolUse hook, API provider)**: 세 CLI 공용. 요약 파일이 써지는 순간 `assets/macos/tts-presynth.sh`가 백그라운드로 합성해 두고, Stop hook이 같은 글의 음성을 꺼내 바로 재생한다. 본문 출력 시간 동안 합성이 끝나므로 API 왕복·합성 대기가 응답 완료 뒤에서 사라진다. 상세는 `references/macos.md` "요약 음성 미리 합성".
- **`/tts`·`/tts-replay` 슬래시 명령 (Claude Code, 4단계에서 기본 설치)**: 사용자가 직접 친다. `/tts`(현재 설정), `/tts on|off`, `/tts speed <1~10>`(소수점 허용), `/tts verbosity <1~3>`, `/tts interim on|off`, `/tts language <언어>`(auto, ko·en·영어·ja-JP 같은 이름이나 언어 코드. auto는 사용자 메시지 언어에 맞춘다)로 설정을 바꾸고, `/tts-replay`는 새로 합성하지 않고 직전 요약 음성을 다시 튼다(macOS는 그 세션이 마지막으로 만든 음성, 비용 없음, 그 턴에는 요약을 쓰지 않는다). 상세 계약은 `references/architecture.md` "슬래시 명령 (Claude Code)".

## 훅 제한 시간과 낭독 중지

macOS `stop-tts.sh`는 요약 파일과 누락 가드만 동기로 처리하고, 합성·재생은 `tts_playback.py`가 만든 일회성 `launchctl submit` 작업으로 넘긴다. 훅이 곧바로 반환하므로 같은 CLI에서 중지 명령을 실행할 수 있다. 작업은 완료나 중지 후 launchd 등록까지 정리하며, 상주 서비스를 설치하지 않는다. 일반 자식 프로세스 분리는 CLI의 훅 정리 때 함께 종료될 수 있어 이 경로를 대신 쓰지 않는다.

`/tts-pause`(Codex는 `$codex-tts-pause`)는 해당 에이전트의 요약·replay·read와 질문 안내·중간 보고·미리 합성 작업을 종료한다. 고유 작업 토큰과 프로세스 그룹을 확인하므로 다른 앱이나 다른 에이전트의 소리는 중지하지 않는다. 자동 요약 사용 설정은 유지하며 다음 정상 응답은 다시 읽는다. 재개 지점은 저장하지 않는다.

Windows 기본 Stop hook은 동기 재생이므로 timeout은 합성 시간과 최대 재생 시간, 그리고 다른 세션의 음성이 끝나기를 기다리는 시간(최대 240초)보다 길어야 한다(샘플 300초). Windows Antigravity wrapper는 분리 재생하며 합성만 timeout 안에 끝나면 된다. 전문 낭독·중지 명령은 macOS 전용이다.

## 참고 문서

- `references/pi.md`: macOS pi의 설치·설정·명령·최종 완료 이벤트와 실검증.

- `references/architecture.md`: 공통 루프 구조, 에이전트별 경로, Antigravity 훅, 외부 의존성 원칙, 슬래시 명령 계약.
- `references/windows.md`: Windows 설치, 훅, 음성/provider 파일, 숨김 재생.
- `references/macos.md`: macOS 설치, `say` 기반 구성, 훅 등록.
- `references/agy-commands.md`: macOS agy의 전문 낭독·중지 명령과 세션 기록 계약.
- `references/codex-commands.md`: macOS Codex의 TTS 설정·재생 명령 설치와 실제 호출 검증.
- `references/instruction-blocks.md`: 글로벌 지침에 넣을 표준 TTS 요약 규칙.
- `references/troubleshooting.md`: 실패 유형과 해결책.
- `references/cases.md`: 규칙의 근거가 된 경위.

## 스크립트

- `scripts/install_pi_tts.py`: macOS pi용 확장과 공용 재생기 설치. 기존 설정을 보존하고 변경 파일을 백업한다.
- `scripts/test_install_pi_tts.py`, `scripts/test_pi_extension.mjs`: pi 설치 보존과 완료·누락·중단·설정 변경 계약 검증.

- `scripts/inspect_tts_loop.py`: 로컬 에이전트 TTS 폴더 구조를 진단한다.
- `scripts/render_instruction_block.py`: 대상 에이전트·플랫폼·요약 언어에 맞는 글로벌 지침 블록을 출력한다(`--language`, 기본 한국어. 그 외 언어는 영어 블록에 해당 언어를 지정).
- `scripts/install_macos_commands.py`: macOS Claude·Codex·agy에 전문 읽기·재생·중지 명령을 설치한다. `--update-stop-hook`은 요약 재생도 중지할 수 있도록 실행 파일을 갱신한다.
- `scripts/install_codex_commands.py`: macOS Codex에 `codex-tts`·`codex-tts-replay`·`codex-tts-read`·`codex-tts-pause`를 설치하는 전용 진입점이다.
- `scripts/test_*.py`: 위 스크립트와 `assets/`의 훅·설정기·재생기 계약 시험. `python3 scripts/test_<이름>.py`로 돌린다. `*_windows.py`는 PowerShell이 있는 환경에서만 돌고 없으면 건너뛴다.

## 자산

검증된 훅·재생 스크립트와 훅 설정 샘플을 `assets/`에 둔다. 파일 지도는 `assets/README.md`.

- `assets/windows/`: Windows용 설정 파일 템플릿·파서·통지 훅, `stop-tts.ps1`, provider 4종(SAPI/Gemini API/ElevenLabs API/Azure AI Speech), 질문 선택지 안내, 중간 phase 보고, `/tts` 설정기, `/tts-replay` 재생기, 대기열 분리 재생기(`play-tts-queued.ps1`), Antigravity용 wrapper 2종(`stop-tts-wrapper.ps1`·`.cmd`).
- `assets/macos/`: macOS용 설정·훅·provider·질문 안내·중간 보고, `tts-read`·`tts-replay`·`tts-pause`, 공통 재생 관리(`tts_playback.py`)와 세션 기록 선택(`tts_transcripts.py`), 요약 미리 합성(`tts-presynth.sh`), Codex 현재 턴 발췌(`tts-codex-final.py`).
- `assets/claude/skills/`: Claude Code `/tts`·`/tts-replay` 스킬(macOS `SKILL.md`, Windows `SKILL.windows.md`)과 macOS `/tts-read`·`/tts-pause` 스킬.
- `assets/codex/`: macOS Codex 명령 스킬 템플릿(`install_codex_commands.py`가 설치).
- `assets/agy/skills/`: macOS agy 명령 스킬 템플릿(`install_macos_commands.py --agent agy`가 설치).
- `assets/tts/`: API provider가 부르는 동봉 변환 스크립트.
- `assets/hooks/`: Claude·Codex·Antigravity 훅 등록 샘플(비밀값 미포함).
- `agents/openai.yaml`: Codex/OpenAI 계열 에이전트가 이 스킬을 노출할 때 쓰는 표시 이름·기본 프롬프트.
