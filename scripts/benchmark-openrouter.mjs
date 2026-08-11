#!/usr/bin/env node

const apiKey = process.env.OPENROUTER_API_KEY;
const model = process.env.OPENROUTER_MODEL ?? "deepseek/deepseek-v4-flash-0731";
if (!apiKey) {
  console.error("Set OPENROUTER_API_KEY in the process environment.");
  process.exit(2);
}

const prompts = [
  "In 70-100 words, answer this interview question naturally: Tell me about a production incident you resolved. Use a clear situation, action, and measurable result.",
  "Give a concise system-design answer for a rate limiter. Include exactly these concepts: token bucket, Redis, atomic update, fail-open tradeoff, and observability.",
  "A meeting transcript says: 'We may ship Thursday, but security review is still pending.' State only what is confirmed and what is uncertain, in two short bullets.",
  "Answer as a helpful interview copilot: What is the difference between optimistic and pessimistic locking? Keep the first useful sentence under 20 words.",
  "Draft a natural 60-second answer to: Why do you want this role? Do not invent company facts; use placeholders when context is missing.",
];

function percentile(values, p) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.ceil(sorted.length * p) - 1)];
}

function evaluateQuality(index, text) {
  const lower = text.toLowerCase();
  const words = text.trim().split(/\s+/).filter(Boolean);
  switch (index) {
    case 0:
      return words.length >= 55 && words.length <= 125 &&
        /(incident|production)/.test(lower) && /(result|reduced|improved|restored|percent|%)/.test(lower);
    case 1:
      return ["token bucket", "redis", "atomic", "fail-open", "observability"]
        .every((term) => lower.includes(term));
    case 2:
      return (text.match(/^\s*[-*•]/gm)?.length ?? 0) === 2 &&
        lower.includes("thursday") && /(uncertain|pending|not confirmed|may)/.test(lower);
    case 3: {
      const firstSentence = text.split(/[.!?]/)[0].trim().split(/\s+/).filter(Boolean);
      return firstSentence.length <= 20 && lower.includes("optimistic") && lower.includes("pessimistic");
    }
    case 4:
      return words.length >= 70 && words.length <= 180 &&
        !/(your company is|you are the leading|your award-winning)/.test(lower);
    default:
      return false;
  }
}

async function run(prompt, index) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 20_000);
  const started = performance.now();
  let ttftMs = null;
  let text = "";
  let usage = null;

  try {
    const response = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model,
        messages: [
          { role: "system", content: "Be accurate, concise, and never invent missing meeting context." },
          { role: "user", content: prompt },
        ],
        stream: true,
        reasoning: { enabled: false, exclude: true },
        usage: { include: true },
        temperature: 0.3,
        max_tokens: 240,
        provider: {
          sort: "latency",
          preferred_max_latency: { p90: 2.0 },
          data_collection: "deny",
          allow_fallbacks: true,
        },
      }),
      signal: controller.signal,
    });
    if (!response.ok || !response.body) {
      throw new Error(`HTTP ${response.status}: ${(await response.text()).slice(0, 200)}`);
    }

    const decoder = new TextDecoder();
    let buffer = "";
    for await (const chunk of response.body) {
      buffer += decoder.decode(chunk, { stream: true });
      const lines = buffer.split("\n");
      buffer = lines.pop() ?? "";
      for (const line of lines) {
        if (!line.startsWith("data: ")) continue;
        const raw = line.slice(6).trim();
        if (!raw || raw === "[DONE]") continue;
        const event = JSON.parse(raw);
        if (event.error) throw new Error(event.error.message ?? "OpenRouter stream error");
        const token = event.choices?.[0]?.delta?.content ?? "";
        if (token && ttftMs === null) ttftMs = performance.now() - started;
        text += token;
        usage = event.usage ?? usage;
      }
    }

    return {
      run: index + 1,
      ok: text.trim().length > 0,
      quality_ok: evaluateQuality(index, text),
      ttft_ms: Math.round(ttftMs ?? performance.now() - started),
      e2e_ms: Math.round(performance.now() - started),
      output_chars: text.length,
      prompt_tokens: usage?.prompt_tokens ?? null,
      completion_tokens: usage?.completion_tokens ?? null,
    };
  } finally {
    clearTimeout(timeout);
  }
}

const results = [];
for (let i = 0; i < prompts.length; i += 1) {
  try {
    const result = await run(prompts[i], i);
    results.push(result);
    console.log(JSON.stringify(result));
  } catch (error) {
    const result = { run: i + 1, ok: false, error: error.message };
    results.push(result);
    console.log(JSON.stringify(result));
  }
}

const successful = results.filter((result) => result.ok);
const summary = {
  model,
  successful_runs: successful.length,
  total_runs: results.length,
  quality_passed: successful.filter((result) => result.quality_ok).length,
  ttft_p50_ms: successful.length ? percentile(successful.map((r) => r.ttft_ms), 0.5) : null,
  ttft_p95_ms: successful.length ? percentile(successful.map((r) => r.ttft_ms), 0.95) : null,
  e2e_p50_ms: successful.length ? percentile(successful.map((r) => r.e2e_ms), 0.5) : null,
  e2e_p95_ms: successful.length ? percentile(successful.map((r) => r.e2e_ms), 0.95) : null,
};
console.log(JSON.stringify({ summary }));
process.exit(successful.length === prompts.length ? 0 : 1);
