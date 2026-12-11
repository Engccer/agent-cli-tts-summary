#!/usr/bin/env python3
"""language_code=auto의 언어 판정 규칙(tts_language.py)과 Windows 판(Get-TtsDetectedLanguage)의 일치를 검증한다."""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "assets" / "macos"))
from tts_language import detect  # noqa: E402

CASES = {
    "오늘 날씨 알려 줘.": "ko-KR",
    "README 업데이트하고 push 해 줘": "ko-KR",
    "`src/foo_bar.py`의 버그 고쳐": "ko-KR",
    "fix https://github.com/a/b 이거": "ko-KR",
    "please update the README file and push 해 줘": "",
    "PowerShell 확인": "",
    "tts-config.ps1에 추가": "ko-KR",
    "foo.py의 버그 고쳐": "ko-KR",
    "What is the weather today?": "en-US",
    "今日の天気を教えて": "ja-JP",
    "今天天气怎么样": "zh-CN",
    "ok": "",
    "👍": "",
    "/tts language en": "",
    "```\nconst x = 1;\n```\n이 코드 설명해 줘": "ko-KR",
}
POWERSHELL = shutil.which("powershell") or shutil.which("pwsh")


class DetectTests(unittest.TestCase):
    def test_cases(self) -> None:
        for text, code in CASES.items():
            with self.subTest(text=text):
                self.assertEqual(detect(text), code)

    def test_prompt_json_cli(self) -> None:
        script = ROOT / "assets" / "macos" / "tts_language.py"
        for payload, code in ((json.dumps({"prompt": "안녕하세요"}), "ko-KR"), ("{}", ""), ("깨진", "")):
            with self.subTest(payload=payload):
                out = subprocess.run([sys.executable, str(script), "--prompt-json"], input=payload,
                                     capture_output=True, text=True, check=True).stdout
                self.assertEqual(out, code)

    @unittest.skipUnless(POWERSHELL, "PowerShell이 있는 환경에서만 돈다")
    def test_windows_port_matches(self) -> None:
        lib = ROOT / "assets" / "windows" / "tts-config.ps1"
        texts = list(CASES)
        script = (f". '{lib}'\n$items = ConvertFrom-Json $env:TTS_CASES\n"
                  "foreach ($t in $items) { Write-Output (\"[\" + (Get-TtsDetectedLanguage $t) + \"]\") }")
        import os
        env = dict(os.environ, TTS_CASES=json.dumps(texts, ensure_ascii=False))
        out = subprocess.run([POWERSHELL, "-NoProfile", "-Command", script], env=env,
                             capture_output=True, text=True, encoding="utf-8", check=True).stdout
        got = [line.strip()[1:-1] for line in out.splitlines() if line.strip().startswith("[")]
        self.assertEqual(got, [CASES[t] for t in texts])


if __name__ == "__main__":
    unittest.main()
