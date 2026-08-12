#!/usr/bin/env python3
"""Low-burn, real-audio comparison of the app's Nova and Flux paths.

The script intentionally performs one request/stream per fixture. It compares
Nova through the same authenticated Supabase proxy used by the app with Flux's
live WebSocket protocol, then prints only timings, transcripts, and WER. API
credentials are read from environment variables and are never printed.
"""

from __future__ import annotations

import asyncio
import json
import os
import re
import ssl
import sys
import time
import urllib.error
import urllib.request
import wave
from dataclasses import dataclass
from pathlib import Path

import websockets
import certifi


PROXY_URL = "https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/ai-proxy"
FLUX_URL = (
    "wss://api.deepgram.com/v2/listen?model=flux-general-en"
    "&encoding=linear16&sample_rate=16000&eot_threshold=0.7"
    "&eager_eot_threshold=0.5&eot_timeout_ms=1800"
)


@dataclass(frozen=True)
class Fixture:
    name: str
    path: Path
    reference: str


def words(text: str) -> list[str]:
    return re.findall(r"[\w']+", text.casefold(), flags=re.UNICODE)


def word_error_rate(reference: str, actual: str) -> float:
    source, target = words(reference), words(actual)
    row = list(range(len(target) + 1))
    for i, expected in enumerate(source, start=1):
        diagonal, row[0] = row[0], i
        for j, observed in enumerate(target, start=1):
            above = row[j]
            row[j] = diagonal if expected == observed else 1 + min(diagonal, row[j - 1], above)
            diagonal = above
    return row[-1] / max(1, len(source))


def wav_pcm(path: Path) -> tuple[bytes, float]:
    with wave.open(str(path), "rb") as audio:
        if (audio.getnchannels(), audio.getsampwidth(), audio.getframerate()) != (1, 2, 16_000):
            raise ValueError(f"{path} must be mono 16-bit PCM at 16 kHz")
        frames = audio.readframes(audio.getnframes())
        return frames, audio.getnframes() / audio.getframerate()


def nova(fixture: Fixture, access_token: str, anon_key: str) -> dict[str, object]:
    body = fixture.path.read_bytes()
    request = urllib.request.Request(
        PROXY_URL,
        data=body,
        method="POST",
        headers={
            "Authorization": f"Bearer {access_token}",
            "apikey": anon_key,
            "content-type": "application/octet-stream",
            "x-request-type": "openrouter_stt",
            "x-model": "deepgram/nova-3",
            "x-language": "en",
        },
    )
    started = time.perf_counter()
    try:
        tls = ssl.create_default_context(cafile=certifi.where())
        with urllib.request.urlopen(request, timeout=30, context=tls) as response:
            payload = json.loads(response.read())
    except urllib.error.HTTPError as error:
        raise RuntimeError(f"Nova HTTP {error.code}: {error.read().decode()[:240]}") from error
    text = str(payload.get("text", "")).strip()
    return {
        "provider": "nova-3-via-app-proxy",
        "fixture": fixture.name,
        "latency_ms": round((time.perf_counter() - started) * 1000),
        "wer": round(word_error_rate(fixture.reference, text), 4),
        "text": text,
    }


async def flux(fixture: Fixture, api_key: str) -> dict[str, object]:
    pcm, duration = wav_pcm(fixture.path)
    connected_at = first_draft_at = last_audio_at = None
    ended_at: float | None = None
    final_turns: list[str] = []

    started = time.perf_counter()
    async with websockets.connect(
        FLUX_URL,
        additional_headers={"Authorization": f"Token {api_key}"},
        ssl=ssl.create_default_context(cafile=certifi.where()),
        open_timeout=10,
        close_timeout=3,
        max_size=2**20,
    ) as socket:
        async def receive() -> None:
            nonlocal connected_at, first_draft_at, ended_at
            async for raw in socket:
                event = json.loads(raw)
                now = time.perf_counter()
                if event.get("type") == "Connected":
                    connected_at = now
                    continue
                if event.get("type") != "TurnInfo":
                    continue
                text = str(event.get("transcript", "")).strip()
                if event.get("event") == "Update" and text and first_draft_at is None:
                    first_draft_at = now
                if event.get("event") == "EndOfTurn" and text:
                    final_turns.append(text)
                    ended_at = now

        receiver = asyncio.create_task(receive())
        # Provider guidance is 80 ms. Pacing matters: bursting a complete file
        # measures upload throughput, not live-assistant latency.
        bytes_per_frame = int(16_000 * 0.08) * 2
        for offset in range(0, len(pcm), bytes_per_frame):
            await socket.send(pcm[offset : offset + bytes_per_frame])
            await asyncio.sleep(0.08)
        last_audio_at = time.perf_counter()

        # Flux needs continuous silence to close the last turn.
        silence = bytes(bytes_per_frame)
        deadline = time.perf_counter() + 3.0
        last_final_count = len(final_turns)
        while time.perf_counter() < deadline:
            await socket.send(silence)
            await asyncio.sleep(0.08)
            if len(final_turns) > last_final_count:
                break
        await asyncio.sleep(0.15)
        receiver.cancel()
        try:
            await receiver
        except asyncio.CancelledError:
            pass

    text = " ".join(final_turns).strip()
    return {
        "provider": "flux-live",
        "fixture": fixture.name,
        "audio_seconds": round(duration, 2),
        "connect_ms": None if connected_at is None else round((connected_at - started) * 1000),
        "first_draft_from_start_ms": None if first_draft_at is None else round((first_draft_at - started) * 1000),
        "last_final_relative_to_file_end_ms": None if ended_at is None else round((ended_at - last_audio_at) * 1000),
        "wer": round(word_error_rate(fixture.reference, text), 4),
        "text": text,
    }


async def main() -> int:
    required = {
        "MEETINGFLOW_ACCESS_TOKEN": os.environ.get("MEETINGFLOW_ACCESS_TOKEN", ""),
        "MEETINGFLOW_ANON_KEY": os.environ.get("MEETINGFLOW_ANON_KEY", ""),
        "DEEPGRAM_TEMP_KEY": os.environ.get("DEEPGRAM_TEMP_KEY", ""),
    }
    missing = [name for name, value in required.items() if not value]
    if missing:
        print(f"Missing environment variables: {', '.join(missing)}", file=sys.stderr)
        return 2

    fixtures = [
        Fixture(
            "bueller",
            Path(os.environ.get("BUELLER_WAV", "/tmp/meetingflow-bueller-16k.wav")),
            "Life moves pretty fast. If you don't stop and look around once in a while, you could miss it.",
        ),
        Fixture(
            "nasa-interview",
            Path(os.environ.get("NASA_WAV", "/tmp/meetingflow-nasa-16k.wav")),
            (
                "Yeah. As much as it's worth celebrating the first spacewalk with an all female team, "
                "I think many of us are looking forward to it just being normal. And I think if it "
                "signifies anything, it is to honor the women who came before us who were skilled and "
                "qualified and didn't get the same opportunities that we have today."
            ),
        ),
    ]
    for fixture in fixtures:
        print(json.dumps(nova(fixture, required["MEETINGFLOW_ACCESS_TOKEN"], required["MEETINGFLOW_ANON_KEY"])))
        print(json.dumps(await flux(fixture, required["DEEPGRAM_TEMP_KEY"])))
    return 0


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
