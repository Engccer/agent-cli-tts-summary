#!/usr/bin/env bash
#
# TTS 설정 파일(<에이전트 홈>/TTS-Summary/tts-config.txt)을 터미널에서 바꾸는 설정기(macOS).
# 슬래시 명령(/tts)이 이 스크립트를 부른다. 훅이 매 턴 설정 파일을 새로 읽으므로
# 여기서 바꾼 값은 같은 턴의 재생부터(verbosity·language는 다음 턴의 설정 통지부터) 적용되고 세션 재시작이 필요 없다.
#
# 사용법:
#   tts-config-set.sh                 현재 설정 표시
#   tts-config-set.sh on | off        음성 요약 켬/끔
#   tts-config-set.sh speed <1~10>    말하기 속도(소수점 허용)
#   tts-config-set.sh verbosity <1~3> 요약 상세 정도
#   tts-config-set.sh interim on | off 질문 선택지 안내·중간 phase 보고 여부
#   tts-config-set.sh language <언어>  요약 언어(auto, ko, en, 영어, ja-JP 같은 이름이나 언어 코드)
#
# 주석과 나머지 줄은 그대로 두고 해당 "키=값" 줄만 바꾼다. 키가 없으면 끝에 덧붙인다.
# 첫 줄의 UTF-8 BOM은 벗겨 저장하고(파서는 있든 없든 읽는다), CRLF 줄은 CRLF로 유지한다.
# 슬래시 명령은 인자 전체를 따옴표로 감싼 한 문자열로 넘기므로 아래에서 공백 기준으로 다시 나눈다.
#
# 이식 방법: AGENT_DIR_NAME 기본값을 대상 에이전트 폴더명으로 바꾼다(.claude / .codex / .gemini).
# 테스트나 임시 점검에서는 같은 이름의 환경 변수로 덮어쓸 수 있다.
#
set -e

AGENT_DIR_NAME="${AGENT_DIR_NAME:-.claude}"   # <-- 이식 시 기본값만 변경

AGENT_DIR="$HOME/$AGENT_DIR_NAME"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_FILE="$AGENT_DIR/TTS-Summary/tts-config.txt"

. "$SCRIPT_DIR/tts-config.sh"

# 인자를 공백 기준으로 다시 나눈다(글로브 확장 없이). "speed 8" 한 덩어리로 와도 두 인자가 된다.
set -f; set -- $*; set +f

usage() {
  cat <<'EOF'
사용법: tts [on|off] | tts speed <1~10> | tts verbosity <1~3> | tts interim <on|off> | tts language <언어>
언어는 auto(사용자 메시지 언어에 맞춤), ko·en·ja·zh·es·fr·de, 한국어·영어 같은 이름, 또는 ja-JP 같은 언어 코드로 준다.
인자 없이 실행하면 현재 설정을 보여준다.
EOF
}

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

# 설정 파일의 "키=값" 줄 하나를 바꾼다. 주석·빈 줄·다른 키는 그대로 둔다.
set_key() {
  local key="$1" value="$2" tmp
  [ -f "$CONFIG_FILE" ] || fail "설정 파일이 없습니다: $CONFIG_FILE"
  tmp="$(mktemp "$CONFIG_FILE.XXXXXX")"
  # macOS 기본 awk는 정규식의 \x 이스케이프를 모르므로 BOM은 awk에 넘기기 전에 bash에서 벗긴다.
  if [ "$(head -c 3 "$CONFIG_FILE")" = $'\xef\xbb\xbf' ]; then
    tail -c +4 "$CONFIG_FILE"
  else
    cat "$CONFIG_FILE"
  fi | awk -v key="$key" -v value="$value" '
    BEGIN { done = 0 }
    {
      line = $0
      cr = ""
      if (sub(/\r$/, "", line)) cr = "\r"
      if (line ~ /^[[:space:]]*#/ || line !~ /=/) { print; next }
      split(line, kv, "=")
      k = kv[1]
      gsub(/[[:space:]]/, "", k)
      if (tolower(k) == key) {
        if (!done) { print key "=" value cr; done = 1 }
        next
      }
      print
    }
    END { if (!done) print key "=" value }
  ' > "$tmp"
  mv "$tmp" "$CONFIG_FILE"
}

# 언어 이름·짧은 코드를 language_code 값으로 바꾼다. 알 수 없는 값이면 빈 문자열.
normalize_language() {
  local v
  v="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$v" in
    auto|자동)            printf 'auto' ;;
    ko|kor|korean|한국어) printf 'ko-KR' ;;
    en|eng|english|영어)  printf 'en-US' ;;
    ja|jpn|japanese|일본어) printf 'ja-JP' ;;
    zh|chinese|중국어)    printf 'zh-CN' ;;
    es|spanish|스페인어)  printf 'es-ES' ;;
    fr|french|프랑스어)   printf 'fr-FR' ;;
    de|german|독일어)     printf 'de-DE' ;;
    *)
      # ll-RR 꼴(예: pt-br)은 언어를 소문자, 지역을 대문자로 맞춘다.
      if printf '%s' "$v" | grep -Eq '^[a-z]{2,3}-[a-z]{2}$'; then
        printf '%s-%s' "${v%%-*}" "$(printf '%s' "${v#*-}" | tr '[:lower:]' '[:upper:]')"
      fi
      ;;
  esac
}

# 지금 provider의 음성이 새 요약 언어와 다르면 바꿀 곳을 알린다. 언어를 확인할 수 있는 음성만 본다.
warn_voice_language() {
  local code="$1" lang voice_lang
  if [ "$code" = "auto" ]; then
    # 자동에서는 언어마다 음성이 바뀌지 않으므로 Azure는 다국어 음성이어야 모든 언어를 자연스럽게 읽는다.
    [ "$(tts_provider)" = "azure-api" ] || return 0
    case "${TTS_VOICE_AZURE:-ko-KR-SunHiNeural}" in *Multilingual*) return 0 ;; esac
    printf '지금 음성(%s)은 한 언어 음성이라 다른 언어 요약은 어색하게 읽습니다. 여러 언어를 쓰면 설정 파일 %s의 voice_azure를 다국어 음성(이름에 Multilingual이 든 음성)으로 바꾸세요.\n' \
      "${TTS_VOICE_AZURE:-ko-KR-SunHiNeural}" "$CONFIG_FILE"
    return 0
  fi
  lang="$(printf '%s' "${code%%-*}" | tr '[:upper:]' '[:lower:]')"
  case "$(tts_provider)" in
    azure-api)
      # Azure 음성 이름은 로캘로 시작한다(ko-KR-SoonBokNeural). 다국어 음성은 언어를 가리지 않는다.
      # 비어 있으면 재생기 기본 음성(play-tts-azure-api.sh)으로 본다.
      local voice="${TTS_VOICE_AZURE:-ko-KR-SunHiNeural}"
      case "$voice" in *Multilingual*) return 0 ;; esac
      voice_lang="$(printf '%s' "${voice%%-*}" | tr '[:upper:]' '[:lower:]')"
      [ "$voice_lang" = "$lang" ] && return 0
      printf '음성 %s의 언어가 요약 언어와 다릅니다. 설정 파일 %s의 voice_azure를 %s 음성으로 바꾸세요(목록: azure_tts.py --list-voices --language-code %s).\n' \
        "$voice" "$CONFIG_FILE" "$code" "$code"
      ;;
    say)
      # say -v '?' 한 줄: "Yuna (Premium)      ko_KR    # 안녕하세요...". 음성 이름 뒤 첫 칸이 로캘이다.
      # say는 짧은 이름(Minsu)과 소문자도 받으므로, 정확히 같은 이름이 없으면 대소문자를 무시하고
      # "이름" 또는 "이름 ("으로 시작하는 줄을 본다. 그런 줄들의 언어가 갈리면(Eddy 등) 판정하지 않는다.
      [ -n "$TTS_VOICE_SAY" ] || return 0
      voice_lang="$(say -v '?' 2>/dev/null | awk -v name="$TTS_VOICE_SAY" '
        BEGIN { lname = tolower(name) }
        { line = $0; sub(/[[:space:]]*#.*$/, "", line)
          n = split(line, f, /[[:space:]]+/); loc = f[n]
          sub(/[[:space:]]+[^[:space:]]+$/, "", line)
          split(loc, p, "_"); l = tolower(p[1])
          if (line == name) { exact = l; exit }
          ll = tolower(line)
          if (ll == lname || index(ll, lname " (") == 1) {
            if (loose == "") loose = l; else if (loose != l) mixed = 1
          } }
        END { if (exact != "") print exact; else if (!mixed) print loose }')"
      [ -n "$voice_lang" ] && [ "$voice_lang" != "$lang" ] || return 0
      printf '음성 %s의 언어가 요약 언어와 다릅니다. 설정 파일 %s의 voice_say를 %s 음성으로 바꾸세요(목록: say -v %s).\n' \
        "$TTS_VOICE_SAY" "$CONFIG_FILE" "$code" "'?'"
      ;;
  esac
}

show() {
  tts_config_load "$AGENT_DIR"
  local state interim
  if tts_enabled; then state="켬"; else state="끔"; fi
  if tts_interim_enabled; then interim="켬"; else interim="끔"; fi
  printf 'TTS 음성 요약 %s, 언어 %s, 속도 %s(%swpm), 상세 %s단계, 선택지·중간 보고 %s, 프로바이더 %s' \
    "$state" "$(tts_language_label)" "$TTS_SPEED" "$(tts_rate_wpm)" "$TTS_VERBOSITY" "$interim" "$(tts_provider)"
  case "$(tts_provider)" in
    say)            [ -n "$TTS_VOICE_SAY" ] && printf ', 음성 %s' "$TTS_VOICE_SAY" ;;
    gemini-api)     [ -n "$TTS_VOICE_GEMINI" ] && printf ', 음성 %s' "$TTS_VOICE_GEMINI" ;;
    elevenlabs-api) [ -n "$TTS_VOICE_ELEVENLABS" ] && printf ', 음성 %s' "$TTS_VOICE_ELEVENLABS" ;;
    azure-api)      [ -n "$TTS_VOICE_AZURE" ] && printf ', 음성 %s' "$TTS_VOICE_AZURE" ;;
  esac
  printf '\n'
}

case "${1:-}" in
  '')
    show
    ;;
  on|off)
    [ $# -eq 1 ] || fail "$(usage)"
    set_key enabled "$1"
    show
    ;;
  speed)
    [ $# -eq 2 ] || fail "$(usage)"
    case "$2" in
      *[!0-9.]*|''|.|*.*.*) fail "속도는 1~10 사이 숫자여야 합니다(소수점 허용): $2" ;;
    esac
    awk -v v="$2" 'BEGIN { exit !(v >= 1 && v <= 10) }' || fail "속도는 1~10 사이여야 합니다: $2"
    set_key speed "$2"
    show
    ;;
  verbosity)
    [ $# -eq 2 ] || fail "$(usage)"
    case "$2" in
      1|2|3) ;;
      *) fail "상세 정도는 1, 2, 3 중 하나여야 합니다: $2" ;;
    esac
    set_key verbosity "$2"
    show
    ;;
  interim)
    [ $# -eq 2 ] || fail "$(usage)"
    case "$2" in
      on|off) ;;
      *) fail "interim 값은 on 또는 off여야 합니다: $2" ;;
    esac
    set_key interim "$2"
    show
    ;;
  language)
    [ $# -eq 2 ] || fail "$(usage)"
    code="$(normalize_language "$2")"
    [ -n "$code" ] || fail "알 수 없는 언어입니다: $2. auto, ko·en 같은 짧은 코드, 한국어·영어 같은 이름, ja-JP 같은 언어 코드로 주세요."
    set_key language_code "$code"
    show
    warn_voice_language "$code"
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    fail "$(usage)"
    ;;
esac
