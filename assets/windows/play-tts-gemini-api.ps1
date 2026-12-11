#
# Gemini API TTS provider (Windows) - OS 내장 SAPI 대신 고품질 Gemini 음색을 쓰고 싶을 때 사용한다.
# Claude·Codex·Antigravity 어디서나 설정 파일의 provider에 "gemini-api"를 적으면 stop-tts.ps1이 호출한다.
# 이 스킬에 동봉된 assets/tts/gemini_tts.py를 호출해 WAV를 만들고, SAPI provider와 같은 "Saved to:" 형식을 출력한다.
#
# 전제: 환경 변수 GEMINI_API_KEY 설정(유료 API), $ConverterScript 경로 존재, (선택) ffmpeg로 속도 보정.
# 이식 방법: $AgentDirName, $ConverterScript 두 곳을 환경에 맞게 바꾼다.
# 음성·언어·속도는 TTS-Summary 폴더의 tts-config.txt에서 읽는다(voice_gemini, language_code, speed).
# 파싱은 같은 폴더의 tts-config.ps1이 담당하며, CLI 인자가 기본값이 아니면 인자가 우선한다.
# 검증된 구성: 모델 gemini-3.1-flash-tts-preview, 음성 Puck (references/windows.md 참고).
#

param(
    [Parameter(Mandatory = $true)]
    [string]$Text,

    [Parameter(Mandatory = $false)]
    [string]$Voice = "Puck",

    [Parameter(Mandatory = $false)]
    [string]$Model = "gemini-3.1-flash-tts-preview",

    [Parameter(Mandatory = $false)]
    [string]$LanguageCode = "ko-KR"
)

$ErrorActionPreference = "Stop"

$AgentDirName    = ".codex"   # <-- 이식 시 변경 (.claude / .codex / .gemini)
$ConverterScript = "<SKILL_DIR>\assets\tts\gemini_tts.py"  # <-- 이 스킬 설치 폴더에 동봉된 gemini_tts.py의 절대 경로로 바꾼다(예: %USERPROFILE%\.claude\skills\agent-cli-tts-summary\assets\tts\gemini_tts.py)

$AgentDir  = "$env:USERPROFILE\$AgentDirName"
$AudioDir  = "$AgentDir\TTS-Summary\wav"
$TempDir   = "$AgentDir\TTS-Summary\tmp"
$LogDir    = "$AgentDir\log"
$LogFile   = "$LogDir\gemini-api-tts.log"
. (Join-Path $PSScriptRoot "tts-config.ps1")
$TtsConfig = Get-TtsConfig $AgentDir
$MaxAudioFiles = 10

# CLI 인자가 기본값 그대로면 설정 파일 값이 우선한다.
if ($Voice -eq "Puck") {
    $ConfiguredVoice = "$($TtsConfig.voice_gemini)".Trim()
    if ($ConfiguredVoice) { $Voice = $ConfiguredVoice }
}
if ($LanguageCode -eq "ko-KR") {
    $ConfiguredLanguage = "$($TtsConfig.language_code)".Trim()
    if ($ConfiguredLanguage) { $LanguageCode = $ConfiguredLanguage }
}
# auto면 읽을 요약 글에서 판정하고, 판정할 수 없으면 ko-KR.
if ($LanguageCode -eq "auto") {
    $LanguageCode = Get-TtsDetectedLanguage $Text
    if (-not $LanguageCode) { $LanguageCode = "ko-KR" }
}

New-Item -ItemType Directory -Path $AudioDir, $TempDir, $LogDir -Force | Out-Null

function Write-Log {
    param([string]$Message)
    "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $Message" | Out-File -FilePath $LogFile -Append -Encoding UTF8
}

function Apply-Tempo {
    param([string]$AudioFile)
    $tempo = ConvertTo-TtsTempo $TtsConfig.speed
    if ([Math]::Abs($tempo - 1.0) -lt 0.01) { return }
    $ffmpeg = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if (-not $ffmpeg) {
        Write-Log "ffmpeg not found; skipping tempo adjustment tempo=$tempo"
        return
    }
    # 2.0을 넘는 배율은 체인으로 나눈다(옛 ffmpeg는 상한이 2.0이라 단일 필터를 거부한다).
    $tempoText = Get-AtempoFilter $tempo
    $AdjustedFile = [System.IO.Path]::ChangeExtension($AudioFile, ".tempo.wav")
    $PreviousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $Result = & $ffmpeg.Source -y -i $AudioFile -filter:a "$tempoText" $AdjustedFile 2>&1
    $ExitCode = $LASTEXITCODE
    $ErrorActionPreference = $PreviousErrorActionPreference
    ($Result | Out-String).Trim() | Out-File -FilePath $LogFile -Append -Encoding UTF8
    if ($ExitCode -eq 0 -and (Test-Path $AdjustedFile)) {
        Move-Item -LiteralPath $AdjustedFile -Destination $AudioFile -Force
    } else {
        Remove-Item -LiteralPath $AdjustedFile -Force -ErrorAction SilentlyContinue
        Write-Log "Tempo adjustment failed exitCode=$ExitCode; keeping original WAV"
    }
}

try {
    if (-not $env:GEMINI_API_KEY) { throw "GEMINI_API_KEY is not set." }
    if (-not (Test-Path $ConverterScript)) { throw "Converter script not found: $ConverterScript" }

    $CleanText = ($Text -replace '\s+', ' ').Trim()
    if (-not $CleanText) { throw "Text is empty after normalization." }

    $Timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-ffff'
    $InputFile = Join-Path $TempDir "tts-$Timestamp.txt"
    $ExpectedOutput = Join-Path $TempDir "tts-$Timestamp`_gemini_tts.wav"
    $AudioFile = Join-Path $AudioDir "tts-$Timestamp.wav"

    Set-Content -LiteralPath $InputFile -Value $CleanText -Encoding UTF8
    $env:PYTHONUTF8 = "1"

    # 지정 모델이 404면 검증된 preview 모델로 폴백한다.
    $ModelsToTry = @($Model)
    if ($Model -ne "gemini-3.1-flash-tts-preview") {
        $ModelsToTry += "gemini-3.1-flash-tts-preview"
    }

    $UsedModel = ""
    foreach ($CandidateModel in $ModelsToTry) {
        Remove-Item -LiteralPath $ExpectedOutput -Force -ErrorAction SilentlyContinue
        $Args = @($ConverterScript, $InputFile, "--model", $CandidateModel, "--voice", $Voice, "--language-code", $LanguageCode)
        Write-Log "Starting Gemini API TTS model=$CandidateModel voice=$Voice language=$LanguageCode chars=$($CleanText.Length)"
        $PreviousErrorActionPreference = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        $Result = & python @Args 2>&1
        $ExitCode = $LASTEXITCODE
        $ErrorActionPreference = $PreviousErrorActionPreference
        ($Result | Out-String).Trim() | Out-File -FilePath $LogFile -Append -Encoding UTF8
        if (Test-Path $ExpectedOutput) {
            $UsedModel = $CandidateModel
            break
        }
        Write-Log "No WAV output from model=$CandidateModel exitCode=$ExitCode"
    }

    if (-not $UsedModel) { throw "Expected output was not created after trying: $($ModelsToTry -join ', ')" }

    Move-Item -LiteralPath $ExpectedOutput -Destination $AudioFile -Force
    Remove-Item -LiteralPath $InputFile -Force -ErrorAction SilentlyContinue
    Apply-Tempo -AudioFile $AudioFile

    Write-Host "[OK] Saved to: $AudioFile"
    Write-Host "[VOICE] Voice used: $Voice (Gemini API TTS / $UsedModel)"
    Write-Log "Saved to: $AudioFile"

    # WAV만 생성하고 재생은 생략하려면 환경 변수 TTS_NO_PLAY=1 (SAPI provider와 동일 규약).
    # 합성은 성공했으므로 재생 실패는 provider 실패로 치지 않는다(폴백 재합성 방지).
    if (-not $env:TTS_NO_PLAY) {
        try {
            $player = New-Object System.Media.SoundPlayer $AudioFile
            $player.PlaySync()
            $player.Dispose()
        } catch {
            Write-Log "Playback failed (WAV archived): $_"
        }
    }
} catch {
    Write-Host "[ERROR] Gemini API TTS failed: $_"
    Write-Log "ERROR: $_"
    exit 1
} finally {
    Get-ChildItem -Path $TempDir -Filter "tts-*.txt" -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddHours(-6) } |
        Remove-Item -Force -ErrorAction SilentlyContinue

    $wavFiles = Get-ChildItem -Path $AudioDir -Filter "tts-*.wav" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending
    if ($wavFiles.Count -gt $MaxAudioFiles) {
        $wavFiles | Select-Object -Skip $MaxAudioFiles | ForEach-Object {
            Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}

# stop-tts.ps1이 exit code로 성공/실패를 판정하므로 성공을 명시한다.
exit 0
