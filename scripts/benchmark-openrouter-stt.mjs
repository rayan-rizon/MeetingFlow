#!/usr/bin/env node

// Compare STT engines on the three axes that decide this app's choice: how fast
// a final comes back, how accurate it is, and what it costs per minute.
//
// Usage:
//   OPENROUTER_API_KEY=... \
//   STT_AUDIO_PATH=./sample.wav \
//   STT_EXPECTED_TEXT="the exact words spoken in the sample" \
//   node scripts/benchmark-openrouter-stt.mjs
//
// Optional:
//   STT_MODELS=deepgram/nova-3,openai/gpt-4o-mini-transcribe   (override the set)
//   STT_RUNS=3                                                 (median of N runs)
//
// Use 20-40s of real meeting audio, not a clean studio read — WER on clean
// speech is near-identical across these models and tells you nothing. Cross-talk,
// accents, and conference-codec artifacts are what separate them.
//
// NOTE: this measures *batch* transcription, which is what the app does today.
// It cannot measure the dominant real-world cost of a live assistant — waiting
// for end-of-turn before the request is even sent. A streaming model with
// built-in turn detection removes that wait entirely and will beat every row
// here on perceived latency regardless of its batch number.

import { readFile } from "node:fs/promises";

const apiKey = process.env.OPENROUTER_API_KEY;
const audioPath = process.env.STT_AUDIO_PATH;
const reference = (process.env.STT_EXPECTED_TEXT ?? "").trim();
const runs = Math.max(1, Number(process.env.STT_RUNS ?? "3"));

// Published list prices, USD per minute of audio, for the cost column. Update
// alongside provider pricing changes — they are not returned by every response.
const PRICE_PER_MINUTE = {
  "deepgram/nova-3": 0.0043,
  // Microsoft prices MAI-Transcribe 2 by the audio *hour* ($0.10/hour), unlike
  // every other row here. Normalised to a per-minute figure so the cost column
  // stays comparable — do not copy the $0.10 across verbatim.
  "microsoft/mai-transcribe-2": 0.1 / 60,
  "deepgram/nova-2": 0.0043,
  "openai/whisper-1": 0.006,
  "openai/gpt-4o-mini-transcribe": 0.003,
  "openai/gpt-4o-transcribe": 0.006,
};

const models = (
  process.env.STT_MODELS ??
  "deepgram/nova-3,microsoft/mai-transcribe-2,openai/gpt-4o-mini-transcribe,openai/gpt-4o-transcribe,openai/whisper-1"
)
  .split(",")
  .map((model) => model.trim())
  .filter(Boolean);

if (!apiKey || !audioPath || !reference) {
  console.error("Set OPENROUTER_API_KEY, STT_AUDIO_PATH, and STT_EXPECTED_TEXT.");
  process.exit(2);
}

function words(text) {
  return text
    .toLowerCase()
    .replace(/[^\p{L}\p{N}' ]/gu, " ")
    .split(/\s+/)
    .filter(Boolean);
}

function wordErrorRate(expected, actual) {
  const source = words(expected);
  const target = words(actual);
  const row = Array.from({ length: target.length + 1 }, (_, index) => index);
  for (let i = 1; i <= source.length; i += 1) {
    let diagonal = row[0];
    row[0] = i;
    for (let j = 1; j <= target.length; j += 1) {
      const above = row[j];
      row[j] = source[i - 1] === target[j - 1]
        ? diagonal
        : 1 + Math.min(diagonal, row[j - 1], above);
      diagonal = above;
    }
  }
  return source.length ? row[target.length] / source.length : 0;
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

/// Rough duration of a PCM WAV, for the per-minute cost column.
function wavDurationSeconds(buffer) {
  if (buffer.length < 44 || buffer.toString("ascii", 0, 4) !== "RIFF") return null;
  const byteRate = buffer.readUInt32LE(28);
  return byteRate ? (buffer.length - 44) / byteRate : null;
}

const audio = await readFile(audioPath);
const audioBase64 = audio.toString("base64");
const extension = audioPath.split(".").pop()?.toLowerCase() || "wav";
const durationSeconds = wavDurationSeconds(audio);
const results = [];

async function transcribeOnce(model) {
  const started = performance.now();
  const response = await fetch("https://openrouter.ai/api/v1/audio/transcriptions", {
    method: "POST",
    headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      model,
      input_audio: { data: audioBase64, format: extension },
      language: "en",
      temperature: 0,
    }),
  });
  const payload = await response.json();
  if (!response.ok) throw new Error(payload?.error?.message ?? `HTTP ${response.status}`);
  return { latencyMs: performance.now() - started, text: payload.text ?? "", payload };
}

for (const model of models) {
  const latencies = [];
  let lastText = "";
  let reportedCost = null;
  try {
    for (let run = 0; run < runs; run += 1) {
      const attempt = await transcribeOnce(model);
      latencies.push(attempt.latencyMs);
      lastText = attempt.text;
      reportedCost = attempt.payload?.usage?.cost ?? reportedCost;
    }

    const listPrice = PRICE_PER_MINUTE[model] ?? null;
    results.push({
      model,
      ok: true,
      latency_ms_median: Math.round(median(latencies)),
      latency_ms_worst: Math.round(Math.max(...latencies)),
      wer: Number(wordErrorRate(reference, lastText).toFixed(4)),
      usd_per_minute: listPrice,
      usd_per_hour: listPrice === null ? null : Number((listPrice * 60).toFixed(3)),
      measured_cost_usd: reportedCost,
      audio_seconds: durationSeconds === null ? null : Number(durationSeconds.toFixed(1)),
      text: lastText,
    });
  } catch (error) {
    results.push({ model, ok: false, error: error.message });
  }
}

for (const result of results) console.log(JSON.stringify(result));

const successful = results.filter((result) => result.ok);
if (successful.length) {
  // Accuracy first — a fast wrong transcript sends the wrong question to the LLM.
  // Latency breaks ties, then price.
  const ranked = [...successful].sort(
    (a, b) =>
      a.wer - b.wer ||
      a.latency_ms_median - b.latency_ms_median ||
      (a.usd_per_minute ?? Infinity) - (b.usd_per_minute ?? Infinity),
  );
  console.log(
    JSON.stringify({
      winner: ranked[0].model,
      ranking: ranked.map((r) => r.model),
      compared: models.length,
      runs,
    }),
  );
}

process.exit(successful.length === models.length ? 0 : 1);
