#!/usr/bin/env python3
"""macOS TTS 설정기(tts-config-set.sh)의 값 변경·검증·주석 보존 계약을 검증한다."""

from __future__ import annotations
import sys
import unittest

if sys.platform != "darwin":
    raise unittest.SkipTest("macOS 전용 스크립트를 실행하는 테스트다")


from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SETTER = ROOT / "assets" / "macos" / "tts-config-set.sh"
TEMPLATE = ROOT / "assets" / "macos" / "tts-config.txt"


class TtsConfigSetTests(unittest.TestCase):
    def setUp(self) -> None:
        self.home = Path(tempfile.mkdtemp(prefix="tts-config-set-"))
        self.addCleanup(shutil.rmtree, self.home, ignore_errors=True)
        config_dir = self.home / ".claude" / "TTS-Summary"
        config_dir.mkdir(parents=True)
        self.config = config_dir / "tts-config.txt"
        shutil.copy(TEMPLATE, self.config)

    def run_setter(self, *args: str) -> subprocess.CompletedProcess[str]:
        env = dict(os.environ, HOME=str(self.home), AGENT_DIR_NAME=".claude")
        return subprocess.run(
            ["bash", str(SETTER), *args],
            env=env,
            capture_output=True,
            text=True,
        )

    def value(self, key: str) -> str:
        for line in self.config.read_text(encoding="utf-8").splitlines():
            if line.startswith(f"{key}="):
                return line.split("=", 1)[1]
        raise AssertionError(f"{key} 줄이 없다")

    def test_show_without_args(self) -> None:
        completed = self.run_setter()
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertIn("TTS 음성 요약 켬", completed.stdout)
        self.assertIn("속도 5(200wpm)", completed.stdout)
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
        self.assertIn("속도 7.5(400wpm), 상세 3단계", completed.stdout)

    def test_preserves_comments_and_other_keys(self) -> None:
        before = self.config.read_text(encoding="utf-8").splitlines()
        self.run_setter("speed", "8")
        after = self.config.read_text(encoding="utf-8").splitlines()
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

    def test_bom_first_line_is_updated_without_duplicate(self) -> None:
        self.config.write_bytes(b"\xef\xbb\xbfenabled=on\nspeed=5\nverbosity=2\n")
        for _ in range(3):
            self.assertEqual(self.run_setter("off").returncode, 0)
        lines = self.config.read_bytes().splitlines()
        self.assertEqual(lines, [b"enabled=off", b"speed=5", b"verbosity=2"])

    def test_crlf_lines_are_preserved(self) -> None:
        self.config.write_bytes(b"# \xec\xa3\xbc\xec\x84\x9d\r\nenabled=on\r\nspeed=5\r\n")
        self.assertEqual(self.run_setter("speed", "8").returncode, 0)
        self.assertEqual(self.config.read_bytes(),
                         b"# \xec\xa3\xbc\xec\x84\x9d\r\nenabled=on\r\nspeed=8\r\n")

    def test_single_quoted_argument_string_is_split(self) -> None:
        # 슬래시 명령은 "$ARGUMENTS" 한 덩어리로 넘긴다.
        self.assertEqual(self.run_setter("speed 8").returncode, 0)
        self.assertEqual(self.value("speed"), "8")
        completed = self.run_setter("")
        self.assertEqual(completed.returncode, 0)
        self.assertIn("속도 8(460wpm)", completed.stdout)

    def test_interim_toggle(self) -> None:
        completed = self.run_setter("interim", "off")
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertEqual(self.value("interim"), "off")
        self.assertIn("선택지·중간 보고 끔", completed.stdout)
        self.assertEqual(self.run_setter("interim", "on").returncode, 0)
        self.assertIn("선택지·중간 보고 켬", self.run_setter().stdout)
        self.assertNotEqual(self.run_setter("interim", "maybe").returncode, 0)
        self.assertEqual(self.value("interim"), "on")

    def test_language_accepts_names_and_codes(self) -> None:
        cases = {"en": "en-US", "영어": "en-US", "English": "en-US", "일본어": "ja-JP",
                 "pt-br": "pt-BR", "ko": "ko-KR"}
        for arg, code in cases.items():
            with self.subTest(arg=arg):
                completed = self.run_setter("language", arg)
                self.assertEqual(completed.returncode, 0, completed.stderr)
                self.assertEqual(self.value("language_code"), code)
                self.assertIn(f"({code})" if code != "pt-BR" else "언어 pt-BR", completed.stdout)

    def test_language_auto(self) -> None:
        for arg in ("auto", "자동", "AUTO"):
            with self.subTest(arg=arg):
                completed = self.run_setter("language", arg)
                self.assertEqual(completed.returncode, 0, completed.stderr)
                self.assertEqual(self.value("language_code"), "auto")
                self.assertIn("언어 자동(사용자 메시지 언어)", completed.stdout)
        text = self.config.read_text(encoding="utf-8").replace("provider=say", "provider=azure-api")
        self.config.write_text(text.replace("voice_azure=", "voice_azure=ko-KR-SoonBokNeural"), encoding="utf-8")
        self.assertIn("다국어 음성", self.run_setter("language", "auto").stdout)
        self.config.write_text(text.replace("voice_azure=", "voice_azure=en-US-AvaMultilingualNeural"),
                               encoding="utf-8")
        self.assertNotIn("다국어 음성", self.run_setter("language", "auto").stdout)

    def test_speech_language_resolves_auto_from_text(self) -> None:
        lib = ROOT / "assets" / "macos" / "tts-config.sh"
        script = ('. "$1"; TTS_LANGUAGE_CODE="$2"; tts_speech_language "$3"')
        for code, text, expected in (("auto", "Hello there friend", "en-US"), ("auto", "안녕하세요", "ko-KR"),
                                     ("auto", "1", "ko-KR"), ("en-US", "안녕하세요", "en-US")):
            with self.subTest(code=code, text=text):
                out = subprocess.run(["bash", "-c", script, "x", str(lib), code, text],
                                     capture_output=True, text=True).stdout
                self.assertEqual(out, expected)

    def test_language_rejects_unknown_value(self) -> None:
        for args in (("language", "xx"), ("language",), ("language", "en", "extra")):
            with self.subTest(args=args):
                self.assertNotEqual(self.run_setter(*args).returncode, 0)
        self.assertEqual(self.value("language_code"), "ko-KR")

    def test_language_warns_when_azure_voice_differs(self) -> None:
        text = self.config.read_text(encoding="utf-8")
        text = text.replace("provider=say", "provider=azure-api").replace(
            "voice_azure=", "voice_azure=ko-KR-SoonBokNeural")
        self.config.write_text(text, encoding="utf-8")
        self.assertIn("voice_azure를 en-US 음성으로", self.run_setter("language", "en").stdout)
        self.assertNotIn("voice_azure", self.run_setter("language", "ko").stdout)
        self.config.write_text(text.replace("ko-KR-SoonBokNeural", "en-US-AvaMultilingualNeural"),
                               encoding="utf-8")
        self.assertNotIn("voice_azure", self.run_setter("language", "ja").stdout)

    def test_language_warns_for_empty_azure_voice(self) -> None:
        # 빈 voice_azure는 재생기 기본 음성 ko-KR-SunHiNeural이다.
        text = self.config.read_text(encoding="utf-8").replace("provider=say", "provider=azure-api")
        self.config.write_text(text, encoding="utf-8")
        self.assertIn("음성 ko-KR-SunHiNeural의 언어가", self.run_setter("language", "en").stdout)

    def test_language_matches_short_say_voice_names(self) -> None:
        bin_dir = self.home / "bin"
        bin_dir.mkdir()
        fake = bin_dir / "say"
        fake.write_text("#!/bin/sh\ncat <<'EOF'\n"
                        "Minsu (Enhanced)    ko_KR    # 안녕하세요\n"
                        "Eddy (English (US)) en_US    # Hello\n"
                        "Eddy (Korean (South Korea)) ko_KR    # 안녕하세요\n"
                        "EOF\n", encoding="utf-8")
        fake.chmod(0o755)
        text = self.config.read_text(encoding="utf-8")
        cases = {"Minsu": True, "minsu (enhanced)": True, "Eddy": False}
        for voice, warns in cases.items():
            with self.subTest(voice=voice):
                self.config.write_text(text.replace("voice_say=", f"voice_say={voice}"), encoding="utf-8")
                env = dict(os.environ, HOME=str(self.home), AGENT_DIR_NAME=".claude",
                           PATH=f"{bin_dir}:{os.environ['PATH']}")
                out = subprocess.run(["bash", str(SETTER), "language", "en"], env=env,
                                     capture_output=True, text=True).stdout
                self.assertEqual("voice_say를" in out, warns, out)

    def test_appends_missing_key(self) -> None:
        self.config.write_text("# 주석만 있는 파일\nenabled=on\n", encoding="utf-8")
        self.run_setter("verbosity", "1")
        self.assertEqual(self.value("verbosity"), "1")
        self.assertEqual(self.value("enabled"), "on")


if __name__ == "__main__":
    unittest.main()
