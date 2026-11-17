#!/usr/bin/env node
// Time-to-first-word probe for answer models. The QA harness measures whole
// responses; a live meeting cares about how soon the first word streams.
//
//   OPENROUTER_API_KEY=... node scripts/qa-eval/ttft-probe.mjs \
//       --models gpt-6-luna,claude-haiku-5.5 --runs 12
//   node scripts/qa-eval/ttft-probe.mjs --selftest        # no key, no network
//
// Models are registry keys from models.json (same routing, reasoning and body
// as the quality run). `--context-kb N` pads the prompt with N KB of distinct
// filler to show how first-word time grows with a long meeting. Each call
// carries a nonce so a provider's prompt cache cannot flatter the numbers.
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = fileURLToPath(new URL(".", import.meta.url));
const URL_DEFAULT = "https://openrouter.ai/api/v1/chat/completions";

const QUESTIONS = [
  "Tell me about a time you reduced operational risk on a critical system.",
  "How would you make a payout API safe against duplicate retries?",
  "Why do you want to join our claims platform team?",
  "What's the difference between a process and a thread?",
  "Walk me through how you would debug a latency regression after a deploy.",
  "How do you handle disagreement with a teammate on a design?",
  "Describe a system you owned end to end, including on-call.",
  "What would you do in your first ninety days here?",
  "Explain eventual consistency to a product manager.",
  "How did you decide between Kafka and a managed queue?",
  "What is your biggest weakness as an engineer?",
  "How would you shard a table that no longer fits on one machine?",
];

function parseArgs(argv) {
  const a = { models: ["gpt-6-luna"], runs: 10, contextKb: 0, url: URL_DEFAULT, selftest: false };
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    if (k === "--models") a.models = argv[++i].split(",").map((s) => s.trim()).filter(Boolean);
    else if (k === "--runs") a.runs = Number(argv[++i]);
    else if (k === "--context-kb") a.contextKb = Number(argv[++i]);
    else if (k === "--base-url") a.url = argv[++i];
    else if (k === "--selftest") a.selftest = true;
    else throw new Error(`unknown argument ${k}`);
  }
  if (!Number.isInteger(a.runs) || a.runs < 1) throw new Error("--runs must be a positive integer");
  return a;
}

function systemPrompt(contextKb, nonce) {
  const suite = JSON.parse(readFileSync(`${HERE}suites/profile-context.json`, "utf8"));
  const p = suite[0].profile;
  let s = "You are a live interview copilot. Reply with the words the candidate should say next: " +
    "short, spoken, plain, grounded only in the profile below. Never invent facts or figures. " +
    `Return only the words to say.\n\nRESUME:\n${p.resume_text}\n\nJOB DESCRIPTION:\n${p.job_description}\n`;
  // Distinct filler (not a repeated block) so the length is real input, not a cache hit.
  let seed = [...nonce].reduce((n, c) => (n * 31 + c.charCodeAt(0)) >>> 0, 7);
  const words = ["queue", "ledger", "claim", "retry", "shard", "index", "cache", "audit", "batch", "stream", "token", "lease"];
  const target = contextKb * 1024;
  if (target > 0) s += "\nEARLIER MEETING NOTES:\n";
  while (s.length < target) {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    s += `${words[seed % words.length]}${(seed >>> 8) % 97} `;
    if (seed % 17 === 0) s += "\n";
  }
  return s;
}

function bodyFor(entry, system, user) {
  const maxTokens = Math.max(120, entry.minOutputTokens ?? 0);
  const body = {
    model: entry.model,
    messages: [{ role: "system", content: system }, { role: "user", content: user }],
    stream: true,
    temperature: 0.4,
    max_tokens: maxTokens,
    provider: {
      sort: "latency", preferred_max_latency: { p90: 2.0 }, data_collection: "deny",
      allow_fallbacks: true, max_price: { prompt: 0.15, completion: 0.7 },
    },
    usage: { include: true },
    ...(entry.body ?? {}),
  };
  body.reasoning = entry.reasoningEffort
    ? { effort: entry.reasoningEffort, exclude: true }
    : entry.disableReasoning === false ? { enabled: true, exclude: true } : { enabled: false, exclude: true };
  return body;
}

/** One streamed request. Returns timings from request start, in ms. */
export async function probeOnce({ url, key, entry, system, user, now = () => performance.now() }) {
  const t0 = now();
  const res = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(key ? { Authorization: `Bearer ${key}` } : {}) },
    body: JSON.stringify(bodyFor(entry, system, user)),
  });
  if (!res.ok || !res.body) return { ok: false, status: res.status, error: (await res.text()).slice(0, 160) };
  const reader = res.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "", ttft = null, chars = 0, usage = null, provider = null;
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, { stream: true });
    let nl;
    while ((nl = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, nl).trim();
      buffer = buffer.slice(nl + 1);
      if (!line.startsWith("data:")) continue;
      const data = line.slice(5).trim();
      if (data === "[DONE]") continue;
      let chunk;
      try { chunk = JSON.parse(data); } catch { continue; }
      provider ??= chunk.provider ?? null;
      if (chunk.usage) usage = chunk.usage;
      const text = chunk.choices?.[0]?.delta?.content;
      if (typeof text === "string" && text.length > 0) {
        if (ttft === null) ttft = now() - t0;
        chars += text.length;
      }
    }
  }
  const total = now() - t0;
  if (ttft === null) return { ok: false, status: res.status, error: "no content streamed (reasoning only or empty)" };
  const outTokens = usage?.completion_tokens ?? Math.round(chars / 4);
  return {
    ok: true, ttft, total, outTokens,
    tokPerSec: total > ttft ? outTokens / ((total - ttft) / 1000) : null,
    cost: typeof usage?.cost === "number" ? usage.cost : null,
    inTokens: usage?.prompt_tokens ?? null, provider,
  };
}

const pct = (xs, p) => { const s = [...xs].sort((a, b) => a - b); return s.length ? s[Math.min(s.length - 1, Math.floor(p * s.length))] : NaN; };
const fmt = (n, d = 0) => (Number.isFinite(n) ? n.toFixed(d) : "n/a");

export async function runModel({ name, entry, runs, contextKb, url, key }) {
  const results = [];
  for (let i = 0; i < runs + 1; i++) { // the first call warms the connection and is not scored
    const nonce = `${name}-${i}-${Math.random().toString(36).slice(2)}`;
    const user = `${QUESTIONS[i % QUESTIONS.length]} (${nonce})`;
    const r = await probeOnce({ url, key, entry, system: systemPrompt(contextKb, nonce), user });
    if (i > 0) results.push(r);
  }
  const ok = results.filter((r) => r.ok);
  const providers = {};
  for (const r of ok) providers[r.provider ?? "unknown"] = (providers[r.provider ?? "unknown"] ?? 0) + 1;
  return {
    name, n: results.length, ok: ok.length, failures: results.filter((r) => !r.ok).map((r) => `${r.status} ${r.error}`).slice(0, 2),
    ttft: ok.map((r) => r.ttft), total: ok.map((r) => r.total), tps: ok.map((r) => r.tokPerSec).filter(Number.isFinite),
    outTokens: ok.map((r) => r.outTokens), inTokens: ok.map((r) => r.inTokens).filter(Number.isFinite),
    costs: ok.map((r) => r.cost).filter(Number.isFinite), providers,
  };
}

export function render(rows, contextKb) {
  const out = [`\nFirst-word probe  (prompt ~${contextKb ? `${contextKb} KB padded` : "résumé + job description"}, answers streamed)\n`];
  for (const r of rows) {
    out.push(r.name);
    out.push(`  calls ok         ${r.ok}/${r.n}${r.failures.length ? `   failures: ${r.failures.join(" | ")}` : ""}`);
    if (r.ok) {
      out.push(`  first word       p50 ${fmt(pct(r.ttft, 0.5))}ms  p90 ${fmt(pct(r.ttft, 0.9))}ms  max ${fmt(Math.max(...r.ttft))}ms`);
      out.push(`  full answer      p50 ${fmt(pct(r.total, 0.5))}ms  (${fmt(pct(r.outTokens, 0.5))} output tokens, ${fmt(pct(r.inTokens, 0.5))} input)`);
      out.push(`  speed            ${fmt(pct(r.tps, 0.5))} tokens/s after the first word`);
      out.push(`  cost per answer  ${r.costs.length ? "$" + (r.costs.reduce((a, b) => a + b, 0) / r.costs.length).toFixed(6) : "n/a"}`);
      out.push(`  served by        ${Object.entries(r.providers).map(([k, v]) => `${k} x${v}`).join(", ")}`);
    }
    out.push("");
  }
  return out.join("\n");
}

// ── Self-test: a local SSE server proves the timing and parsing without a key ──
async function selftest() {
  const FIRST_WORD_DELAY = 180;
  const server = createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      const sent = JSON.parse(body);
      if (sent.stream !== true || sent.reasoning?.enabled !== false) { res.writeHead(400).end("bad request shape"); return; }
      res.writeHead(200, { "Content-Type": "text/event-stream" });
      const send = (o) => res.write(`data: ${JSON.stringify(o)}\n\n`);
      send({ provider: "MockHost", choices: [{ delta: { role: "assistant", content: "" } }] }); // empty: must not count as the first word
      send({ provider: "MockHost", choices: [{ delta: { reasoning: "thinking..." } }] });        // reasoning: must not count either
      setTimeout(() => {
        send({ provider: "MockHost", choices: [{ delta: { content: "I owned " } }] });
        setTimeout(() => {
          send({ provider: "MockHost", choices: [{ delta: { content: "the ledger." } }] });
          send({ choices: [], usage: { prompt_tokens: 900, completion_tokens: 40, cost: 0.00012 } });
          res.end("data: [DONE]\n\n");
        }, 100);
      }, FIRST_WORD_DELAY);
    });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const url = `http://127.0.0.1:${server.address().port}/v1/chat/completions`;
  try {
    const row = await runModel({ name: "mock", entry: { model: "mock/model" }, runs: 3, contextKb: 0, url, key: "x" });
    const checks = [
      ["3 of 3 calls ok", row.ok === 3],
      ["first word waits for real content (>=170ms, not the empty/reasoning chunks)", pct(row.ttft, 0.5) >= 170 && pct(row.ttft, 0.5) < 400],
      ["full answer takes longer than first word", pct(row.total, 0.5) > pct(row.ttft, 0.5) + 80],
      ["output tokens and cost read from the usage chunk", row.outTokens[0] === 40 && Math.abs(row.costs[0] - 0.00012) < 1e-9],
      ["serving host captured", row.providers.MockHost === 3],
      ["a refused request is reported, not scored", !(await probeOnce({ url, key: "x", entry: { model: "m", disableReasoning: false }, system: "s", user: "u" })).ok],
    ];
    for (const [name, pass] of checks) console.log(`${pass ? "PASS" : "FAIL"}  ${name}`);
    console.log(render([row], 0));
    process.exitCode = checks.every(([, p]) => p) ? 0 : 1;
  } finally { server.close(); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = parseArgs(process.argv.slice(2));
  if (args.selftest) await selftest();
  else {
    const key = process.env.OPENROUTER_API_KEY;
    if (!key) { console.error("Set OPENROUTER_API_KEY in the environment."); process.exit(2); }
    const registry = JSON.parse(readFileSync(`${HERE}models.json`, "utf8"));
    const rows = [];
    for (const name of args.models) {
      const entry = registry[name];
      if (!entry || entry.provider !== "openrouter") { console.error(`${name}: not an openrouter entry in models.json`); process.exit(2); }
      rows.push(await runModel({ name, entry, runs: args.runs, contextKb: args.contextKb, url: args.url, key }));
    }
    console.log(render(rows, args.contextKb));
  }
}
