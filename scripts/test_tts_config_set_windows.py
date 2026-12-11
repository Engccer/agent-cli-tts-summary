#!/usr/bin/env python3
"""Windows TTS 설정기(tts-config-set.ps1)가 macOS 판과 같은 계약을 지키는지 검증한다.
PowerShell이 있는 환경(Windows)에서만 돌고, 없으면 건너뛴다.
실행: python scripts/test_tts_config_set_windows.py
"""

from __future__ import annotations

from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
WINDOWS = ROOT / "assets" / "windows"
POWERSHELL = shutil.which("powershell") or shutil.which("pwsh")


@unittest.skipUnless(POWERSHELL, "PowerShell이 없는 환경")
class WindowsTtsConfigSetTests(unittest.TestCase):
    def setUp(self) -> None:
        self.home = Path(tempfile.mkdtemp(prefix="tts-config-set-win-"))
        self.addCleanup(shutil.rmtree, self.home, ignore_errors=True)
        self.hooks = self.home / "hooks"
        self.hooks.mkdir()
        for name in ("tts-config.ps1", "tts-config-set.ps1"):
            shutil.copy(WINDOWS / name, self.hooks / name)
        self.config = self.home / ".claude" / "TTS-Summary" / "tts-config.txt"
        self.config.parent.mkdir(parents=True)
        shutil.copy(WINDOWS / "tts-config.txt", self.config)

    def run_setter(self, *args: str) -> subprocess.CompletedProcess:
        env = dict(os.environ, USERPROFILE=str(self.home))
        return subprocess.run(
            [POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass",
             "-File", str(self.hooks / "tts-config-set.ps1"), *args],
            env=env, capture_output=True, text=True, encoding="utf-8", errors="replace")

    def value(self, key: str) -> str:
        for line in self.config.read_text(encoding="utf-8-sig").splitlines():
            if line.startswith(f"{key}="):
                return line.split("=", 1)[1]
        raise AssertionError(f"{key} 줄이 없다")

    def test_show_without_args(self) -> None:
        completed = self.run_setter()
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertIn("TTS 음성 요약 켬", completed.stdout)
        self.assertIn("속도 5(SAPI Rate 0)", completed.stdout)
        self.assertIn("상세 2단계", completed.stdout)

    def test_toggle_and_set_values(self) -> None:
        self.assertEqual(self.run_setter("off").returncode, 0)
        self.assertEqual(self.value("enabled"), "off")
        self.assertEqual(self.run_setter("speed", "7.5").returncode, 0)
        self.assertEqual(self.value("speed"), "7.5")
        self.assertEqual(self.run_setter("verbosity", "3").returncode, 0)
        self.assertEqual(self.value("verbosity"), "3")
        completed = self.run_setter("on")
        self.assertEqual(self.value("enabled"), "on")
        self.assertIn("속도 7.5(SAPI Rate 5), 상세 3단계", completed.stdout)

    def test_preserves_comments_and_other_keys(self) -> None:
        before = self.config.read_text(encoding="utf-8-sig").splitlines()
        self.run_setter("speed", "8")
        after = self.config.read_text(encoding="utf-8-sig").splitlines()
        self.assertEqual(len(before), len(after))
        changed = [(b, a) for b, a in zip(before, after) if b != a]
        self.assertEqual(changed, [("speed=5", "speed=8")])

    def test_rejects_invalid_values(self) -> None:
        for args in (("speed", "11"), ("speed", "abc"), ("speed", "0.5"),
                     ("verbosity", "4"), ("bogus",), ("on", "extra")):
            with self.subTest(args=args):
                completed = self.run_setter(*args)
                self.assertNotEqual(completed.returncode, 0)
        self.assertEqual(self.value("speed"), "5")
        self.assertEqual(self.value("verbosity"), "2")
        self.assertEqual(self.value("enabled"), "on")

    def test_bom_and_line_endings_are_preserved(self) -> None:
        self.config.write_bytes(b"\xef\xbb\xbf# \xec\xa3\xbc\xec\x84\x9d\r\nenabled=on\r\nspeed=5\r\n")
        for _ in range(3):
            self.assertEqual(self.run_setter("speed", "8").returncode, 0)
        self.assertEqual(self.config.read_bytes(),
                         b"\xef\xbb\xbf# \xec\xa3\xbc\xec\x84\x9d\r\nenabled=on\r\nspeed=8\r\n")
        self.config.write_bytes(b"enabled=on\nspeed=5\n")
        self.assertEqual(self.run_setter("off").returncode, 0)
        self.assertEqual(self.config.read_bytes(), b"enabled=off\nspeed=5\n")

    def test_single_argument_string_is_split(self) -> None:
        # 슬래시 명령은 "$ARGUMENTS" 한 덩어리로 넘긴다.
        self.assertEqual(self.run_setter("speed 8").returncode, 0)
        self.assertEqual(self.value("speed"), "8")
        completed = self.run_setter("")
        self.assertEqual(completed.returncode, 0)
        self.assertIn("속도 8(SAPI Rate 6)", completed.stdout)

    def test_interim_toggle(self) -> None:
        completed = self.run_setter("interim", "on")
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertEqual(self.value("interim"), "on")
        self.assertIn("선택지·중간 보고 켬", completed.stdout)
        self.assertEqual(self.run_setter("interim", "off").returncode, 0)
        self.assertIn("선택지·중간 보고 끔", self.run_setter().stdout)
        self.assertNotEqual(self.run_setter("interim", "maybe").returncode, 0)
        self.assertEqual(self.value("interim"), "off")

    def test_language_accepts_names_and_codes(self) -> None:
        for arg, code in {"en": "en-US", "영어": "en-US", "pt-br": "pt-BR", "ko": "ko-KR"}.items():
            with self.subTest(arg=arg):
                completed = self.run_setter("language", arg)
                self.assertEqual(completed.returncode, 0, completed.stdout)
                self.assertEqual(self.value("language_code"), code)
        self.assertIn("언어 한국어(ko-KR)", self.run_setter().stdout)
        self.assertNotEqual(self.run_setter("language", "xx").returncode, 0)
        self.assertEqual(self.value("language_code"), "ko-KR")

    def test_language_auto(self) -> None:
        completed = self.run_setter("language", "auto")
        self.assertEqual(completed.returncode, 0, completed.stdout)
        self.assertEqual(self.value("language_code"), "auto")
        self.assertIn("언어 자동(사용자 메시지 언어)", completed.stdout)
        text = self.config.read_text(encoding="utf-8-sig").replace(
            "provider=windows-sapi", "provider=azure-api").replace(
            "voice_azure=", "voice_azure=ko-KR-SoonBokNeural")
        self.config.write_text(text, encoding="utf-8")
        self.assertIn("다국어 음성", self.run_setter("language", "자동").stdout)

    def test_language_warns_when_azure_voice_differs(self) -> None:
        text = self.config.read_text(encoding="utf-8-sig").replace(
            "provider=windows-sapi", "provider=azure-api").replace(
            "voice_azure=", "voice_azure=ko-KR-SoonBokNeural")
        self.config.write_text(text, encoding="utf-8")
        output = self.run_setter("language", "en").stdout
        self.assertIn("음성 ko-KR-SoonBokNeural의 언어가", output)
        self.assertIn("voice_azure를 en-US 음성으로", output)
        self.assertNotIn("voice_azure", self.run_setter("language", "ko").stdout)

    def test_appends_missing_key(self) -> None:
        self.config.write_text("# 주석만 있는 파일\nenabled=on\n", encoding="utf-8")
        self.run_setter("verbosity", "1")
        self.assertEqual(self.value("verbosity"), "1")
        self.assertEqual(self.value("enabled"), "on")


if __name__ == "__main__":
    unittest.main()
