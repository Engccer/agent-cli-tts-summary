#
# tts-config-set.ps1 (Windows)
#
# TTS 설정 파일(<에이전트 홈>\TTS-Summary\tts-config.txt)을 터미널에서 바꾸는 설정기.
# 슬래시 명령(/tts)이 이 스크립트를 부른다. 훅이 매 턴 설정 파일을 새로 읽으므로
# 여기서 바꾼 값은 같은 턴의 재생부터(verbosity·language는 다음 턴의 설정 통지부터) 적용되고 세션 재시작이 필요 없다.
#
# 사용법:
#   tts-config-set.ps1                  현재 설정 표시
#   tts-config-set.ps1 on | off         음성 요약 켬/끔
#   tts-config-set.ps1 speed 8          말하기 속도 1~10(소수점 허용)
#   tts-config-set.ps1 verbosity 2      요약 상세 정도 1~3
#   tts-config-set.ps1 interim on|off   질문 선택지 안내·중간 phase 보고 여부
#   tts-config-set.ps1 language en      요약 언어(ko, en, 영어, ja-JP 같은 이름이나 언어 코드)
#
# 주석과 나머지 줄은 그대로 두고 해당 "키=값" 줄만 바꾼다. 키가 없으면 끝에 덧붙인다.
# 원본 파일의 BOM 유무와 줄 끝(CRLF/LF)은 그대로 유지한다(파서는 둘 다 읽는다).
# 슬래시 명령은 인자 전체를 따옴표로 감싼 한 문자열로 넘기므로 아래에서 공백 기준으로 다시 나눈다.
#
# 이식 방법: $AgentDirName 한 줄만 대상 에이전트 폴더명으로 바꾼다(.claude / .codex / .gemini).
#

param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Args_)

$ErrorActionPreference = "Stop"

$AgentDirName = ".claude"   # <-- 이식 시 이 한 줄만 변경

$AgentDir = "$env:USERPROFILE\$AgentDirName"
$ConfigFile = Join-Path (Join-Path $AgentDir "TTS-Summary") "tts-config.txt"
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

. (Join-Path $PSScriptRoot "tts-config.ps1")

# "speed 8" 한 덩어리로 와도 두 인자가 되도록 공백 기준으로 다시 나눈다.
$tokens = @()
foreach ($a in $Args_) { foreach ($t in ("$a" -split '\s+')) { if ($t) { $tokens += $t } } }

$Usage = "사용법: /tts [on|off] | /tts speed <1~10> | /tts verbosity <1~3> | /tts interim <on|off> | /tts language <언어>(auto, ko·en·ja·zh·es·fr·de, 한국어·영어 같은 이름, ja-JP 같은 언어 코드). 인자 없이 실행하면 현재 설정을 보여준다."

function Fail {
    param([string]$Message)
    Write-Output $Message
    exit 1
}

# 설정 파일의 "키=값" 줄 하나를 바꾼다. 주석·빈 줄·다른 키는 그대로 둔다.
function Set-TtsKey {
    param([string]$Key, [string]$Value)
    if (-not (Test-Path -LiteralPath $ConfigFile)) { Fail "설정 파일이 없습니다: $ConfigFile" }
    # 원본의 BOM 유무와 줄 끝을 그대로 되돌려 쓰기 위해 바이트로 읽는다.
    $bytes = [System.IO.File]::ReadAllBytes($ConfigFile)
    $hadBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $body = [System.Text.Encoding]::UTF8.GetString($bytes)
    if ($hadBom) { $body = $body.Substring(1) }
    $newline = if ($body -match "`r`n") { "`r`n" } else { "`n" }
    $lines = @($body -split "`r?`n")
    if ($lines.Count -gt 0 -and $lines[-1] -eq "") { $lines = $lines[0..($lines.Count - 2)] }
    $done = $false
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) {
        $trimmed = "$line".Trim()
        if (-not $trimmed -or $trimmed.StartsWith("#") -or ($trimmed.IndexOf("=") -lt 1)) {
            $out.Add($line); continue
        }
        $k = $trimmed.Substring(0, $trimmed.IndexOf("=")).Trim().ToLowerInvariant()
        if ($k -eq $Key) {
            if (-not $done) { $out.Add("$Key=$Value"); $done = $true }
            continue
        }
        $out.Add($line)
    }
    if (-not $done) { $out.Add("$Key=$Value") }
    $text = ($out -join $newline) + $newline
    [System.IO.File]::WriteAllText($ConfigFile, $text, (New-Object System.Text.UTF8Encoding($hadBom)))
}

# 언어 이름·짧은 코드를 language_code 값으로 바꾼다. 알 수 없는 값이면 빈 문자열.
function ConvertTo-TtsLanguageCode {
    param([string]$Value)
    $v = $Value.ToLowerInvariant()
    $aliases = @{
        "auto" = @("auto", "자동"); "ko-KR" = @("ko", "kor", "korean", "한국어"); "en-US" = @("en", "eng", "english", "영어")
        "ja-JP" = @("ja", "jpn", "japanese", "일본어"); "zh-CN" = @("zh", "chinese", "중국어")
        "es-ES" = @("es", "spanish", "스페인어"); "fr-FR" = @("fr", "french", "프랑스어")
        "de-DE" = @("de", "german", "독일어")
    }
    foreach ($code in $aliases.Keys) { if ($v -in $aliases[$code]) { return $code } }
    if ($v -match '^([a-z]{2,3})-([a-z]{2})$') { return "$($Matches[1])-$($Matches[2].ToUpperInvariant())" }
    return ""
}

# 지금 provider가 Azure이고 음성 로캘이 새 요약 언어와 다르면 바꿀 곳을 알린다. 다국어 음성은 언어를 가리지 않는다.
function Write-TtsVoiceLanguageWarning {
    param([string]$Code)
    $config = Get-TtsConfig $AgentDir
    if ((Get-TtsProvider $config) -ne "azure-api") { return }
    # 비어 있으면 재생기 기본 음성(play-tts-azure-api.ps1)으로 본다.
    $voice = "$($config.voice_azure)".Trim()
    if (-not $voice) { $voice = "ko-KR-SunHiNeural" }
    if ($voice -match "Multilingual") { return }
    if ($Code -eq "auto") {
        # 자동에서는 언어마다 음성이 바뀌지 않으므로 다국어 음성이어야 모든 언어를 자연스럽게 읽는다.
        Write-Output "지금 음성($voice)은 한 언어 음성이라 다른 언어 요약은 어색하게 읽습니다. 여러 언어를 쓰면 설정 파일 $($ConfigFile)의 voice_azure를 다국어 음성(이름에 Multilingual이 든 음성)으로 바꾸세요."
        return
    }
    if ($voice.Split("-")[0].ToLowerInvariant() -eq $Code.Split("-")[0].ToLowerInvariant()) { return }
    Write-Output "음성 $($voice)의 언어가 요약 언어와 다릅니다. 설정 파일 $($ConfigFile)의 voice_azure를 $Code 음성으로 바꾸세요(목록: azure_tts.py --list-voices --language-code $Code)."
}

function Show-TtsConfig {
    $config = Get-TtsConfig $AgentDir
    $state = if (Test-TtsEnabled $config) { "켬" } else { "끔" }
    $interim = if (Test-TtsInterimEnabled $config) { "켬" } else { "끔" }
    $rate = ConvertTo-SapiRate $config.speed
    $provider = Get-TtsProvider $config
    $voice = switch ($provider) {
        "gemini-api"     { $config.voice_gemini }
        "elevenlabs-api" { $config.voice_elevenlabs }
        "azure-api"      { $config.voice_azure }
        default          { $config.voice_sapi }
    }
    $line = "TTS 음성 요약 $state, 언어 $(Get-TtsLanguageLabel $config), 속도 $($config.speed)(SAPI Rate $rate), 상세 $($config.verbosity)단계, 선택지·중간 보고 $interim, 프로바이더 $provider"
    if ("$voice".Trim()) { $line += ", 음성 $($voice.Trim())" }
    Write-Output $line
}

if ($tokens.Count -eq 0) { Show-TtsConfig; exit 0 }

switch ($tokens[0].ToLowerInvariant()) {
    { $_ -in @("on", "off") } {
        if ($tokens.Count -ne 1) { Fail $Usage }
        Set-TtsKey "enabled" $tokens[0].ToLowerInvariant()
    }
    "speed" {
        if ($tokens.Count -ne 2) { Fail $Usage }
        $value = 0.0
        if (-not [double]::TryParse($tokens[1], [ref]$value)) { Fail "속도는 1~10 사이 숫자여야 합니다(소수점 허용): $($tokens[1])" }
        if ($value -lt 1 -or $value -gt 10) { Fail "속도는 1~10 사이여야 합니다: $($tokens[1])" }
        Set-TtsKey "speed" $tokens[1]
    }
    "verbosity" {
        if ($tokens.Count -ne 2) { Fail $Usage }
        if ($tokens[1] -notin @("1", "2", "3")) { Fail "상세 정도는 1, 2, 3 중 하나여야 합니다: $($tokens[1])" }
        Set-TtsKey "verbosity" $tokens[1]
    }
    "interim" {
        if ($tokens.Count -ne 2) { Fail $Usage }
        $value = $tokens[1].ToLowerInvariant()
        if ($value -notin @("on", "off")) { Fail "interim 값은 on 또는 off여야 합니다: $($tokens[1])" }
        Set-TtsKey "interim" $value
    }
    "language" {
        if ($tokens.Count -ne 2) { Fail $Usage }
        $code = ConvertTo-TtsLanguageCode $tokens[1]
        if (-not $code) { Fail "알 수 없는 언어입니다: $($tokens[1]). auto, ko·en 같은 짧은 코드, 한국어·영어 같은 이름, ja-JP 같은 언어 코드로 주세요." }
        Set-TtsKey "language_code" $code
        Show-TtsConfig
        Write-TtsVoiceLanguageWarning $code
        exit 0
    }
    { $_ -in @("-h", "--help", "help") } { Write-Output $Usage; exit 0 }
    default { Fail $Usage }
}

Show-TtsConfig
