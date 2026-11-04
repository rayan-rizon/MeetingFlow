#!/usr/bin/env python3
"""Live-latency benchmark for Soniox real-time STT (optionally vs Deepgram Flux).

Streams each 16 kHz mono WAV at real time in 80 ms frames (the same pacing the
app uses) and reports, per fixture:

- connect_ms: socket open (Soniox has no Connected event).
- first_words_ms: first speech frame sent -> first non-empty token/transcript.
- turn_end_ms: last speech frame sent -> end of turn (Soniox `<end>` token,
  Flux `EndOfTurn`). This is what gates the AI answer.
- early_turn_ends: turn ends fired before the speech actually finished; a
  fixture with a mid-sentence pause shows whether a question gets split.
- wer against the reference text.

SONIOX_ENDPOINT_SENSITIVITIES (comma list, empty entry = default) sweeps
`endpoint_sensitivity`.

Keys come from SONIOX_API_KEY / DEEPGRAM_API_KEY, or ~/.soniox_key and
~/.deepgram_key. They are never printed. Fixtures default to the scratch clips
made with `say`; pass a directory as argv[1] to override.

An external JSON manifest may replace that directory. SONIOX_MODELS selects a
comma-separated paired comparison; SONIOX_ONLY=1 excludes Flux. Set
REQUIRE_EXACT_MODEL=stt-rt-v6 to fail on missing/incomplete runs or word errors.
See docs/qa/soniox-benchmark.md for timing, references and corpus limitations.
"""

from __future__ import annotations

import asyncio
import hashlib
import itertools
import json
import os
import re
import ssl
import statistics
import sys
import time
import wave
from dataclasses import dataclass
from pathlib import Path

import certifi
import websockets

SONIOX_URL = "wss://stt-rt.soniox.com/transcribe-websocket"
SONIOX_MODEL = os.environ.get("SONIOX_MODEL", "stt-rt-v6")
FLUX_URL = (
    "wss://api.deepgram.com/v2/listen?model={model}"
    "&encoding=linear16&sample_rate=16000&eot_threshold=0.7"
    "&eager_eot_threshold=0.5&eot_timeout_ms=1800"
)
FRAME_SECONDS = 0.08
FRAME_BYTES = int(16_000 * FRAME_SECONDS) * 2
LOUD_PEAK = 1_500
TAIL_SILENCE_SECONDS = 4.0


@dataclass(frozen=True)
class Fixture:
    name: str
    pcm: bytes
    reference: str
    language: str
    diarization: bool = False
    speech_start_s: float | None = None
    speech_end_s: float | None = None


def key(env: str, file: str) -> str:
    value = os.environ.get(env, "").strip()
    if value:
        return value
    path = Path(file).expanduser()
    return path.read_text().strip() if path.exists() else ""


def words(text: str) -> list[str]:
    return re.findall(r"[\w']+", text.casefold(), flags=re.UNICODE)


def word_error_count(reference: str, actual: str) -> int:
    source, target = words(reference), words(actual)
    row = list(range(len(target) + 1))
    for i, expected in enumerate(source, start=1):
        diagonal, row[0] = row[0], i
        for j, observed in enumerate(target, start=1):
            above = row[j]
            row[j] = diagonal if expected == observed else 1 + min(diagonal, row[j - 1], above)
            diagonal = above
    return row[-1]


def word_error_rate(reference: str, actual: str) -> float | None:
    count = len(words(reference))
    return word_error_count(reference, actual) / count if count else None


def read_pcm(path: Path) -> bytes:
    with wave.open(str(path), "rb") as audio:
        if (audio.getnchannels(), audio.getsampwidth(), audio.getframerate()) != (1, 2, 16_000):
            raise ValueError(f"{path} must be mono 16-bit PCM at 16 kHz")
        return audio.readframes(audio.getnframes())


def silence(seconds: float) -> bytes:
    return bytes(int(16_000 * seconds) * 2)


def is_loud(frame: bytes) -> bool:
    peak = 0
    for i in range(0, len(frame) - 1, 16):
        peak = max(peak, abs(int.from_bytes(frame[i : i + 2], "little", signed=True)))
    return peak > LOUD_PEAK


def fixtures(root: Path) -> list[Fixture]:
    if root.is_file():
        return manifest_fixtures(root)
    lead = silence(0.5)
    return [
        Fixture("short-question", lead + read_pcm(root / "q_short.wav"),
                "So tell me about a time you had to handle a difficult stakeholder on a project.", "en"),
        Fixture("long-question", lead + read_pcm(root / "q_long.wav"),
                "Great, thanks for that. Next topic. Your resume says you led the database migration "
                "last year. Walk me through how you planned the cutover, and what you would do "
                "differently if you had to run it again.", "en"),
        # 1.2 s hesitation mid-question: a turn end here splits the question.
        Fixture("mid-sentence-pause",
                lead + read_pcm(root / "pause_a.wav") + silence(1.2) + read_pcm(root / "pause_b.wav"),
                "What would you do if the migration failed halfway through the weekend, and nobody "
                "on the team was answering their phone?", "en"),
        Fixture("spanish-question", lead + read_pcm(root / "q_es.wav"),
                "Cuéntame sobre un proyecto difícil en el que trabajaste y cómo resolviste los "
                "problemas del equipo.", "es"),
    ]


def manifest_fixtures(path: Path) -> list[Fixture]:
    result = []
    for item in json.loads(path.read_text())["fixtures"]:
        audio_path = path.parent / item["path"]
        pcm = read_pcm(audio_path) if audio_path.suffix.lower() == ".wav" else audio_path.read_bytes()
        if not pcm or len(pcm) % 2:
            raise ValueError("PCM must contain complete 16-bit samples")
        start, end = item.get("speech_start_s"), item.get("speech_end_s")
        if (start is None) != (end is None):
            raise ValueError("Supply both speech_start_s and speech_end_s")
        if start is not None and not 0 <= start < end <= len(pcm) / 32000:
            raise ValueError("Speech timing must lie within the fixture")
        result.append(Fixture(item["name"], pcm, item["reference"], item.get("language", "en"), item.get("diarization", False), start, end))
    if not result:
        raise ValueError("The fixture manifest is empty")
    return result


def speech_frame(fixture: Fixture, offset: int, frame: bytes) -> bool:
    if fixture.speech_start_s is None:
        return is_loud(frame)
    return offset / 32000 < fixture.speech_end_s and (offset + len(frame)) / 32000 > fixture.speech_start_s


class Clock:
    """Speech onset/offset as seen by the sender, to time provider events against."""

    def __init__(self) -> None:
        self.started = time.perf_counter()
        self.connected: float | None = None
        self.first_speech: float | None = None
        self.last_speech: float | None = None
        self.speech_done = False
        self.first_words: float | None = None
        self.turn_ends: list[float] = []
        self.finished = False

    def ms(self, a: float | None, b: float | None) -> int | None:
        return None if a is None or b is None else round((b - a) * 1000)


async def pace(socket, fixture: Fixture, clock: Clock, stop: asyncio.Event) -> None:
    for offset in range(0, len(fixture.pcm), FRAME_BYTES):
        frame = fixture.pcm[offset : offset + FRAME_BYTES]
        await socket.send(frame)
        if speech_frame(fixture, offset, frame):
            now = time.perf_counter()
            clock.first_speech = clock.first_speech or now
            clock.last_speech = now
        await asyncio.sleep(FRAME_SECONDS)
    clock.speech_done = True
    deadline = time.perf_counter() + TAIL_SILENCE_SECONDS
    while time.perf_counter() < deadline and not stop.is_set():
        await socket.send(bytes(FRAME_BYTES))
        await asyncio.sleep(FRAME_SECONDS)


def report(provider: str, fixture: Fixture, clock: Clock, text: str) -> dict[str, object]:
    ends_after = [t for t in clock.turn_ends if clock.last_speech and t >= clock.last_speech]
    early = [t for t in clock.turn_ends if clock.last_speech and t < clock.last_speech]
    return {
        "provider": provider,
        "fixture": fixture.name,
        "connect_ms": clock.ms(clock.started, clock.connected),
        "first_words_ms": clock.ms(clock.first_speech, clock.first_words),
        "turn_end_ms": clock.ms(clock.last_speech, ends_after[0] if ends_after else None),
        "early_turn_ends": len(early),
        "wer": word_error_rate(fixture.reference, text),
        "word_errors": word_error_count(fixture.reference, text),
        "reference_words": len(words(fixture.reference)),
        "sha256": hashlib.sha256(fixture.pcm).hexdigest(),
        "settled": clock.finished,
        "timing_source": "reference_window" if fixture.speech_start_s is not None else "energy_estimate",
        "text": text,
    }


async def soniox(
    fixture: Fixture, api_key: str, endpoint_delay_ms: int, sensitivity: float | None = None,
    model: str = SONIOX_MODEL,
) -> dict[str, object]:
    clock = Clock()
    final_text: list[str] = []
    stop = asyncio.Event()
    async with websockets.connect(
        SONIOX_URL, ssl=ssl.create_default_context(cafile=certifi.where()),
        # The key travels with the connection; `api_key` in the config is
        # refused from 2027-01-15 (same protocol list the relay sends).
        subprotocols=["soniox-api-key", api_key],
        open_timeout=10, close_timeout=3, max_size=2**22,
    ) as socket:
        clock.connected = time.perf_counter()
        config = {
            "model": model,
            "audio_format": "pcm_s16le",
            "sample_rate": 16_000,
            "num_channels": 1,
            "language_hints": [fixture.language],
            "language_hints_strict": True,
            "enable_speaker_diarization": fixture.diarization,
            "enable_endpoint_detection": True,
            "max_endpoint_delay_ms": endpoint_delay_ms,
        }
        if sensitivity is not None:
            config["endpoint_sensitivity"] = sensitivity
        await socket.send(json.dumps(config))

        async def receive() -> None:
            async for raw in socket:
                event = json.loads(raw)
                if event.get("error_code"):
                    raise RuntimeError(f"Soniox {event['error_code']}: {event.get('error_message')}")
                now = time.perf_counter()
                for token in event.get("tokens", []):
                    text = token.get("text", "")
                    if text == "<end>":
                        clock.turn_ends.append(now)
                        if clock.speech_done:
                            stop.set()
                        continue
                    if text == "<fin>":
                        continue
                    if text.strip() and clock.first_words is None and clock.first_speech:
                        clock.first_words = now
                    if token.get("is_final"):
                        final_text.append(text)
                if event.get("finished"):
                    clock.finished = True
                    return

        receiver = asyncio.create_task(receive())
        try:
            await pace(socket, fixture, clock, stop)
        except websockets.ConnectionClosed:
            # Soniox reports refusals (auth, balance) as a JSON error then closes.
            await receiver
            raise
        await socket.send("")
        try:
            await asyncio.wait_for(receiver, timeout=5)
        except asyncio.TimeoutError:
            receiver.cancel()
    label = f"soniox-{model}-ep{endpoint_delay_ms}"
    if sensitivity is not None:
        label += f"-s{sensitivity:+.1f}"
    return report(label, fixture, clock, "".join(final_text).strip())


async def flux(fixture: Fixture, api_key: str) -> dict[str, object]:
    clock = Clock()
    turns: list[str] = []
    stop = asyncio.Event()
    model = "flux-general-en" if fixture.language == "en" else "flux-general-multi"
    async with websockets.connect(
        FLUX_URL.format(model=model),
        additional_headers={"Authorization": f"Token {api_key}"},
        ssl=ssl.create_default_context(cafile=certifi.where()),
        open_timeout=10, close_timeout=3, max_size=2**20,
    ) as socket:
        async def receive() -> None:
            async for raw in socket:
                event = json.loads(raw)
                now = time.perf_counter()
                if event.get("type") == "Connected":
                    clock.connected = now
                if event.get("type") != "TurnInfo":
                    continue
                text = str(event.get("transcript", "")).strip()
                if text and clock.first_words is None and clock.first_speech:
                    clock.first_words = now
                if event.get("event") == "EndOfTurn":
                    clock.turn_ends.append(now)
                    turns.append(text)
                    if clock.speech_done:
                        stop.set()

        receiver = asyncio.create_task(receive())
        await pace(socket, fixture, clock, stop)
        # Flux has no Soniox-style finished response: a final covering the
        # last voiced frame is the completion evidence on this protocol.
        clock.finished = bool(clock.turn_ends and clock.last_speech and clock.turn_ends[-1] >= clock.last_speech)
        receiver.cancel()
        try:
            await receiver
        except asyncio.CancelledError:
            pass
    return report(f"flux-{model}", fixture, clock, " ".join(turns).strip())


def summarize(rows: list[dict[str, object]]) -> None:
    print("\nprovider / fixture                first_words  turn_end  word_errors  unsettled")
    for provider, fixture in dict.fromkeys((r["provider"], r["fixture"]) for r in rows):
        mine = [r for r in rows if (r["provider"], r["fixture"]) == (provider, fixture)]
        med = lambda k: statistics.median([r[k] for r in mine if r[k] is not None] or [float("nan")])
        print(f"{provider} / {fixture}: {med('first_words_ms'):.0f}ms / {med('turn_end_ms'):.0f}ms"
              f" / {sum(r['word_errors'] for r in mine)} / {sum(not r['settled'] for r in mine)}")


def exact_model_passes(rows, model) -> bool:
    checked = [r for r in rows if str(r["provider"]).startswith(f"soniox-{model}-")]
    return bool(checked) and all(r["settled"] and r["word_errors"] == 0 for r in checked)


async def compare_fixture(fixture, credentials, variants):
    rows = []
    soniox_key, deepgram_key = credentials
    for model, delay, sensitivity in variants:
        row = await with_retry(lambda: soniox(fixture, soniox_key, delay, sensitivity, model))
        rows.append(row)
        print(json.dumps(row, ensure_ascii=False), flush=True)
    if deepgram_key:
        row = await flux(fixture, deepgram_key)
        rows.append(row)
        print(json.dumps(row, ensure_ascii=False), flush=True)
    return rows


async def with_retry(run, attempts: int = 3):
    """Retry a handshake deadline finitely; other failures propagate."""
    for attempt in range(1, attempts + 1):
        try:
            return await run()
        except TimeoutError:
            if attempt == attempts:
                raise
            print(f"handshake timed out (attempt {attempt}/{attempts}); retrying", file=sys.stderr)


async def main() -> int:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(os.environ.get("STT_FIXTURES", "."))
    soniox_key = key("SONIOX_API_KEY", "~/.soniox_key")
    deepgram_key = "" if os.environ.get("SONIOX_ONLY") == "1" else key("DEEPGRAM_API_KEY", "~/.deepgram_key")
    if not soniox_key:
        print("Missing SONIOX_API_KEY (or ~/.soniox_key)", file=sys.stderr)
        return 2
    delays = [int(d) for d in os.environ.get("SONIOX_ENDPOINT_DELAYS", "500,1000").split(",")]
    # Empty entry = the provider default (no endpoint_sensitivity sent).
    sensitivities = [
        float(v) if v else None
        for v in os.environ.get("SONIOX_ENDPOINT_SENSITIVITIES", "").split(",")
    ]
    runs = int(os.environ.get("RUNS", "2"))
    rows: list[dict[str, object]] = []
    models = os.environ.get("SONIOX_MODELS", SONIOX_MODEL).split(",")
    for run in range(runs):
        ordered = models if run % 2 == 0 else list(reversed(models))
        for fixture in fixtures(root):
            rows.extend(await compare_fixture(fixture, (soniox_key, deepgram_key), itertools.product(ordered, delays, sensitivities)))
    summarize(rows)
    candidate = os.environ.get("REQUIRE_EXACT_MODEL")
    if candidate and not exact_model_passes(rows, candidate):
        return 1
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(asyncio.run(main()))
    except RuntimeError as error:
        print(error, file=sys.stderr)
        raise SystemExit(1)
