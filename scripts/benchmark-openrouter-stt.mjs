#!/usr/bin/env node

import { readFile } from "node:fs/promises";

const apiKey = process.env.OPENROUTER_API_KEY;
const audioPath = process.env.STT_AUDIO_PATH;
const reference = (process.env.STT_EXPECTED_TEXT ?? "").trim();
const models = (process.env.STT_MODELS ?? "deepgram/nova-3,openai/gpt-4o-mini-transcribe")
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

const audio = await readFile(audioPath);
const audioBase64 = audio.toString("base64");
const extension = audioPath.split(".").pop()?.toLowerCase() || "wav";
const results = [];

for (const model of models) {
  const started = performance.now();
  try {
    const response = await fetch("https://openrouter.ai/api/v1/audio/transcriptions", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model,
        input_audio: { data: audioBase64, format: extension },
        language: "en",
        temperature: 0,
      }),
    });
    const payload = await response.json();
    if (!response.ok) throw new Error(payload?.error?.message ?? `HTTP ${response.status}`);
    results.push({
      model,
      ok: true,
      latency_ms: Math.round(performance.now() - started),
      wer: Number(wordErrorRate(reference, payload.text ?? "").toFixed(4)),
      cost_usd: payload.usage?.cost ?? null,
      text: payload.text ?? "",
    });
  } catch (error) {
    results.push({ model, ok: false, error: error.message });
  }
}

for (const result of results) console.log(JSON.stringify(result));
const successful = results.filter((result) => result.ok);
const winner = successful.toSorted((a, b) => a.wer - b.wer || a.latency_ms - b.latency_ms)[0] ?? null;
console.log(JSON.stringify({ winner: winner?.model ?? null, compared: models.length }));
process.exit(successful.length === models.length ? 0 : 1);
