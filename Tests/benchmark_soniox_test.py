"""Offline checks for the opt-in provider benchmark (no provider calls)."""
import importlib.util
import asyncio
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import AsyncMock, patch

spec = importlib.util.spec_from_file_location("soniox_benchmark", Path(__file__).parents[1] / "scripts/benchmark-soniox-live.py")
benchmark = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = benchmark
spec.loader.exec_module(benchmark)


class BenchmarkTests(unittest.TestCase):
    def test_external_manifest_retains_reference_language_and_diarization(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "quiet.pcm").write_bytes(bytes(3200))
            manifest = root / "manifest.json"
            manifest.write_text(json.dumps({"fixtures": [{"name": "quiet", "path": "quiet.pcm", "reference": "", "language": "bn", "diarization": True}]}))
            fixture, = benchmark.fixtures(manifest)
            self.assertEqual((fixture.name, fixture.reference, fixture.language, fixture.diarization), ("quiet", "", "bn", True))
            self.assertEqual(len(fixture.pcm), 3200)

    def test_empty_reference_reports_phantom_words_without_fabricating_wer(self):
        row = benchmark.report("v6", benchmark.Fixture("echo", bytes(3200), "", "en"), benchmark.Clock(), "Alright.")
        self.assertIsNone(row["wer"])
        self.assertEqual(row["word_errors"], 1)

    def test_missing_finished_response_is_not_a_pass(self):
        clock = benchmark.Clock()
        row = benchmark.report("v6", benchmark.Fixture("answer", bytes(3200), "Yes.", "en"), clock, "Yes.")
        self.assertFalse(row["settled"])

    def test_known_word_error_count(self):
        self.assertEqual(benchmark.word_error_count("What would you monitor?", "What will the monitor?"), 2)

    def test_quiet_speech_can_use_independently_marked_timing(self):
        fixture = benchmark.Fixture("quiet", bytes(32000), "Yes.", "en", speech_start_s=0.2, speech_end_s=0.5)
        self.assertFalse(benchmark.speech_frame(fixture, 0, bytes(2560)))
        self.assertTrue(benchmark.speech_frame(fixture, 6400, bytes(2560)))
        self.assertFalse(benchmark.speech_frame(fixture, 16000, bytes(2560)))

    def test_exact_gate_rejects_phantoms_incomplete_runs_and_missing_models(self):
        row = {"provider": "soniox-stt-rt-v6-ep1000", "settled": True, "word_errors": 0}
        self.assertTrue(benchmark.exact_model_passes([row], "stt-rt-v6"))
        self.assertFalse(benchmark.exact_model_passes([{**row, "word_errors": 1}], "stt-rt-v6"))
        self.assertFalse(benchmark.exact_model_passes([{**row, "settled": False}], "stt-rt-v6"))
        self.assertFalse(benchmark.exact_model_passes([row], "stt-rt-v5"))


class StreamTests(unittest.IsolatedAsyncioTestCase):
    async def test_pacing_preserves_pcm_and_uses_quiet_reference_timing(self):
        class Socket:
            def __init__(self):
                self.audio = bytearray()
            async def send(self, frame):
                self.audio.extend(frame)
        socket = Socket()
        fixture = benchmark.Fixture("quiet", bytes(5120), "Yes.", "en", speech_start_s=0.01, speech_end_s=0.1)
        clock, stop = benchmark.Clock(), asyncio.Event()
        stop.set()
        with patch.object(benchmark.asyncio, "sleep", new_callable=AsyncMock):
            await benchmark.pace(socket, fixture, clock, stop)
        self.assertEqual(bytes(socket.audio), fixture.pcm)
        self.assertIsNotNone(clock.first_speech)
        self.assertIsNotNone(clock.last_speech)


if __name__ == "__main__":
    unittest.main()
