#!/usr/bin/env python3
"""글의 문자 구성으로 언어 코드를 판정한다(language_code=auto용).

설정 통지 훅은 사용자 프롬프트를, 음성 provider는 요약 글을 넘긴다. 모델의 답변 언어는 보지 않는다.
판정은 문자 종류만 센다: 한글 → ko-KR, 가나 → ja-JP, 한자만 → zh-CN, 라틴 문자 → en-US.
라틴 문자 언어(영어·스페인어 등)는 구별하지 않고 en-US로 본다.
슬래시 명령은 판정하지 않고, 코드 블록·인라인 코드·URL·경로·식별자는 글의 언어가 아니므로 빼고 센다. 판정할 수 없으면 빈 문자열을 낸다.

사용법: tts_language.py [--file 경로]   (없으면 stdin)
       tts_language.py --prompt-json    (stdin의 훅 payload JSON에서 prompt를 읽는다)
"""

from __future__ import annotations

import json
import re
import sys

_STRIP = [
    re.compile(r"```.*?(```|$)", re.S),          # 코드 블록
    re.compile(r"`[^`\n]*`"),                     # 인라인 코드
    re.compile(r"\bhttps?://\S+"),                # URL
    re.compile(r"\S*[/\\_]\S*"),                  # 경로·식별자·슬래시 명령
    re.compile(r"\S+\.[A-Za-z0-9]{1,5}(?![A-Za-z0-9])"),  # 파일 이름(조사가 붙어도: README.md를)
]
_HANGUL = re.compile(r"[가-힣ᄀ-ᇿ㄰-㆏]")
_KANA = re.compile(r"[぀-ヿ]")
_HAN = re.compile(r"[一-鿿]")
_LATIN = re.compile(r"[A-Za-zÀ-ɏ]")

# 한글 한 글자는 라틴 문자 몇 글자 분량의 뜻을 담는다. "README 고쳐 줘"를 한국어로 보게 한다.
SYLLABLE_WEIGHT = 3
# 라틴 문자가 이보다 적으면("ok") 판정하지 않는다.
MIN_LATIN = 4


def detect(text: str) -> str:
    # 슬래시 명령("/tts language en")은 명령 인자일 뿐 사용자의 언어가 아니다.
    if text.lstrip().startswith("/"):
        return ""
    for pattern in _STRIP:
        text = pattern.sub(" ", text)
    hangul = len(_HANGUL.findall(text))
    kana = len(_KANA.findall(text))
    han = len(_HAN.findall(text))
    latin = len(_LATIN.findall(text))
    if kana and (kana + han) * SYLLABLE_WEIGHT >= latin and kana + han >= hangul:
        return "ja-JP"
    if hangul and hangul * SYLLABLE_WEIGHT >= latin:
        return "ko-KR"
    if han and han * SYLLABLE_WEIGHT >= latin:
        return "zh-CN"
    # 한글·가나·한자가 있는데 라틴 문자에 밀렸으면("PowerShell 확인", 영어 오류 붙여넣기) 영어로 단정하지 않는다.
    if latin >= MIN_LATIN and not (hangul or kana or han):
        return "en-US"
    return ""


def main(argv: list[str]) -> int:
    if argv[:1] == ["--file"] and len(argv) == 2:
        with open(argv[1], encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    elif argv == ["--prompt-json"]:
        try:
            data = json.loads(sys.stdin.read())
        except Exception:
            data = {}
        prompt = data.get("prompt") if isinstance(data, dict) else None
        text = prompt if isinstance(prompt, str) else ""
    else:
        text = sys.stdin.read()
    print(detect(text), end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
