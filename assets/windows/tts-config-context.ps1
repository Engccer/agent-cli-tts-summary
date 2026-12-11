#
# UserPromptSubmit / PreInvocation hook - TTS 설정의 사용 여부·요약 언어·상세 정도를 에이전트에게 한 줄로 알린다.
# 재생은 Stop hook이 담당하고, 이 훅은 "요약을 쓸지, 어떤 언어로 얼마나 자세히 쓸지"만 전달한다.
# 설정을 바꾸면 다음 턴부터 바로 반영된다.
#
# 이식 방법: $AgentDirName 한 줄만 대상 에이전트 폴더명으로 바꾼다(.claude / .codex / .gemini).
#

$ErrorActionPreference = "SilentlyContinue"

$AgentDirName = ".claude"   # <-- 이식 시 이 한 줄만 변경

# 훅 입출력은 UTF-8로 읽히므로 콘솔 인코딩을 맞춘다(한글 깨짐 방지).
try { [Console]::InputEncoding = [System.Text.Encoding]::UTF8 } catch {}
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

function Write-TtsContext {
    param([string]$Message)
    if ($AgentDirName -eq ".codex") {
        @{ hookSpecificOutput = @{
            hookEventName = "UserPromptSubmit"
            additionalContext = $Message
        } } | ConvertTo-Json -Depth 3 -Compress
    } elseif ($AgentDirName -eq ".gemini") {
        @{ injectSteps = @(
            @{ ephemeralMessage = $Message }
        ) } | ConvertTo-Json -Depth 4 -Compress
    } else {
        Write-Output $Message
    }
}

try {
    . (Join-Path $PSScriptRoot "tts-config.ps1")
    $AgentDir = "$env:USERPROFILE\$AgentDirName"
    $config = Get-TtsConfig $AgentDir

    if (Test-TtsSessionMuted) {
        Write-TtsContext "[tts-config] TTS 음성 요약 끔(병렬 작업 세션, TTS_SUMMARY=off). tts-summary.txt를 쓰지 않는다. 사용자에게 꼭 닿아야 하는 보고는 코디네이터 세션에 SendMessage로 보낸다."
        exit 0
    }
    if (-not (Test-TtsEnabled $config)) {
        Write-TtsContext "[tts-config] TTS 음성 요약 끔. tts-summary.txt를 쓰지 않는다."
        exit 0
    }

    switch ($config.verbosity.Trim()) {
        "1"     { $detail = "1단계(1~2문장, 결과만)" }
        "3"     { $detail = "3단계(7문장 이상, 근거·트레이드오프·후속 과제 포함)" }
        default { $detail = "2단계(3~6문장, 과정과 결정 포함)" }
    }
    # 세션 식별자를 받으면 세션 전용 요약 파일 경로를 알려 준다. 같은 CLI를 여러 터미널에서
    # 동시에 돌려도 요약이 서로 덮어써지지 않는다. Stop hook이 같은 규칙으로 그 파일을 읽는다.
    $hookInput = ""
    try { if ([Console]::IsInputRedirected) { $hookInput = [Console]::In.ReadToEnd() } } catch {}
    $language = Get-TtsLanguageLabel $config
    if (Test-TtsLanguageAuto $config) {
        # 사용자 메시지의 문자로 판정한다. 모델 답변의 언어는 보지 않는다(사용자와 다른 언어로 답할 때가 있다).
        $prompt = ""
        try { $prompt = "$((ConvertFrom-Json $hookInput).prompt)" } catch {}
        $detected = Get-TtsDetectedLanguage $prompt
        $language = if ($detected) { "$(Get-TtsLanguageLabel $config $detected), 이번 사용자 메시지 기준" } else { "자동(이번 사용자 메시지의 언어로 쓴다. 답변 언어를 따르지 않는다)" }
    }
    $detail = "언어 $language, 상세 정도 $detail"
    $sessionFile = Get-TtsSessionSummaryFile $AgentDir (Get-TtsSessionId $hookInput $AgentDirName)
    if ($sessionFile) {
        # 에이전트의 파일 쓰기 도구가 폴더 부재로 실패하지 않게 미리 만들어 둔다.
        New-Item -ItemType Directory -Path (Split-Path -Parent $sessionFile) -Force | Out-Null
        if ($AgentDirName -eq ".gemini") {
            Write-TtsContext "[tts-config] TTS 음성 요약 켬, $detail. 응답을 마치기 전에 이 세션 전용 파일 $($sessionFile)에 브리핑체 요약을 먼저 쓰고 본문 답변을 마지막으로 낸다."
        } else {
            Write-TtsContext "[tts-config] TTS 음성 요약 켬, $detail. 요약은 이 세션 전용 파일 $($sessionFile)에 쓴다."
        }
    } elseif ($AgentDirName -eq ".gemini") {
        Write-TtsContext "[tts-config] TTS 음성 요약 켬, $detail. 응답을 마치기 전에 $AgentDir\tts-summary.txt에 브리핑체 요약을 먼저 쓰고 본문 답변을 마지막으로 낸다."
    } else {
        Write-TtsContext "[tts-config] TTS 음성 요약 켬, $detail. tts-summary.txt를 쓴다."
    }
} catch {}

exit 0
