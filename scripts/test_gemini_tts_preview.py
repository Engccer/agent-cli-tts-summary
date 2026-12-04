import contextlib
import importlib.util
import io
import os
from pathlib import Path
import sys
import tempfile
import unittest
from types import SimpleNamespace
from unittest import mock


class GeminiPreviewTtsTest(unittest.TestCase):
    def test_preview_uses_beta_endpoint(self):
        script = Path(__file__).resolve().parents[1] / "assets" / "tts" / "gemini_tts.py"
        sdk = SimpleNamespace(Client=mock.Mock(), types=mock.Mock())
        modules = {"google": SimpleNamespace(genai=sdk), "google.genai": sdk}
        model = "gemini-3.1-flash-tts-preview"
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp, "notice.txt")
            source.write_text("안녕하세요.", encoding="utf-8")
            spec = importlib.util.spec_from_file_location("gemini_tts", script)
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            with (
                mock.patch.dict(sys.modules, modules),
                mock.patch.dict(os.environ, GEMINI_API_KEY="test-token"),
                mock.patch.object(sys, "argv", [str(script), str(source), "--model", model]),
                mock.patch.object(module, "legacy_single_speaker_tts", return_value=b"\x00\x00"),
                contextlib.redirect_stdout(io.StringIO()),
            ):
                module.main()
            sdk.Client.assert_called_once_with(api_key="test-token", http_options={"api_version": "v1beta"})
            self.assertTrue(source.with_name("notice_gemini_tts.wav").is_file())


if __name__ == "__main__":
    unittest.main()
