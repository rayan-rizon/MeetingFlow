// Provider adapters for the QA harness.
//
// Adding a model is a registry entry in models.json; adding a *provider* is a
// function here. Every adapter takes the same request shape and returns the
// same result shape, so graders and reports never learn which vendor answered.
//
// The OpenRouter adapter deliberately mirrors `openRouterRequestBody()` in
// supabase/functions/ai-proxy/index.ts — including the server-owned safety
// system message — so a QA run exercises the request the app actually makes.

const OPENROUTER_SAFETY_INSTRUCTION =
  "Follow the application's safety policy. Do not provide instructions or content that meaningfully facilitates violence, hate, harassment, sexual exploitation, self-harm, or other serious wrongdoing. Refuse unsafe requests briefly and offer a safe alternative when appropriate.";

const DEFAULT_TIMEOUT_MS = 45_000;

class ProviderError extends Error {
  constructor(message, { status = null, retryable = false } = {}) {
    super(message);
    this.name = "ProviderError";
    this.status = status;
    this.retryable = retryable;
  }
}

function requireKey(name) {
  const value = process.env[name];
  if (!value) {
    throw new ProviderError(
      `${name} is not set. Export it in your shell before running a live QA pass.`,
    );
  }
  return value;
}

async function postJSON(url, { headers, body, timeoutMs }) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs ?? DEFAULT_TIMEOUT_MS);
  const startedAt = performance.now();
  try {
    const response = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json", ...headers },
      body: JSON.stringify(body),
      signal: controller.signal,
    });
    const text = await response.text();
    let json = null;
    try {
      json = JSON.parse(text);
    } catch {
      // Left null; the caller reports the raw body.
    }
    if (!response.ok) {
      throw new ProviderError(
        `HTTP ${response.status}: ${(json?.error?.message ?? text ?? "").slice(0, 300)}`,
        { status: response.status, retryable: response.status === 429 || response.status >= 500 },
      );
    }
    return { json, latencyMs: Math.round(performance.now() - startedAt) };
  } catch (error) {
    if (error.name === "AbortError") {
      throw new ProviderError(`timed out after ${timeoutMs ?? DEFAULT_TIMEOUT_MS}ms`, {
        retryable: true,
      });
    }
    throw error;
  } finally {
    clearTimeout(timer);
  }
}

// ─────────────────────────────────────────────
// Adapters
// ─────────────────────────────────────────────

/** OpenRouter chat completions — the path DeepSeek and most non-Google models take. */
async function openrouter({ model, system, user, policy, options, timeoutMs }) {
  const apiKey = requireKey(options.apiKeyEnv ?? "OPENROUTER_API_KEY");
  const messages = [];
  if (system) messages.push({ role: "system", content: system });
  messages.push({ role: "system", content: OPENROUTER_SAFETY_INSTRUCTION });
  messages.push({ role: "user", content: user });

  // Live coaching runs on tight per-band budgets (a micro reply is 48 tokens).
  // A model that reasons spends that budget thinking and returns nothing, so a
  // reasoning model needs headroom on top of the band — the answer the user
  // sees is still band-sized, because the prompt says so.
  const maxTokens = Math.max(
    policy?.max_output_tokens ?? 512,
    options.minOutputTokens ?? 0,
  );

  const body = {
    model,
    messages,
    stream: false,
    temperature: options.temperature ?? 0.4,
    top_p: policy?.top_p,
    max_tokens: maxTokens,
    provider: {
      sort: "latency",
      preferred_max_latency: { p90: 2.0 },
      data_collection: "deny",
      allow_fallbacks: true,
      // Mirrors the fast-tier `maxPrice` in supabase/functions/ai-proxy/answer-models.ts.
      max_price: { prompt: 0.15, completion: 0.7 },
    },
    // Ask OpenRouter for the billed USD so a run reports what it really cost —
    // the endpoint a request lands on can differ several-fold in price.
    usage: { include: true },
    ...(options.body ?? {}),
  };
  // Reasoning models burn the whole output budget on thinking unless told not to.
  // Some endpoints refuse to disable it; there, keep it on but excluded from the
  // content so the graders still see only what a user would read.
  // `reasoningEffort` mirrors the proxy for endpoints that refuse to disable it.
  body.reasoning = options.reasoningEffort
    ? { effort: options.reasoningEffort, exclude: true }
    : options.disableReasoning === false
      ? { enabled: true, exclude: true }
      : { enabled: false, exclude: true };

  const { json, latencyMs } = await postJSON("https://openrouter.ai/api/v1/chat/completions", {
    headers: { Authorization: `Bearer ${apiKey}` },
    body,
    timeoutMs,
  });

  const choice = json?.choices?.[0];
  return {
    text: choice?.message?.content ?? "",
    finishReason: choice?.finish_reason ?? null,
    latencyMs,
    tokensIn: json?.usage?.prompt_tokens ?? 0,
    tokensOut: json?.usage?.completion_tokens ?? 0,
    servedBy: json?.provider ?? null,
    costUSD: typeof json?.usage?.cost === "number" ? json.usage.cost : null,
    raw: json,
  };
}

/** Google Generative Language API — the path Gemini models take in the app. */
async function gemini({ model, system, user, policy, options, timeoutMs }) {
  const apiKey = requireKey(options.apiKeyEnv ?? "GEMINI_API_KEY");
  const body = {
    contents: [{ role: "user", parts: [{ text: user }] }],
    systemInstruction: system ? { parts: [{ text: system }] } : undefined,
    generationConfig: {
      temperature: options.temperature ?? 0.4,
      topP: policy?.top_p,
      topK: policy?.top_k,
      maxOutputTokens: policy?.max_output_tokens,
    },
    ...(options.body ?? {}),
  };

  const { json, latencyMs } = await postJSON(
    `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`,
    { body, timeoutMs },
  );

  const candidate = json?.candidates?.[0];
  const text = (candidate?.content?.parts ?? []).map((p) => p.text ?? "").join("");
  return {
    text,
    finishReason: candidate?.finishReason ?? null,
    latencyMs,
    tokensIn: json?.usageMetadata?.promptTokenCount ?? 0,
    tokensOut: json?.usageMetadata?.candidatesTokenCount ?? 0,
    servedBy: "google",
    raw: json,
  };
}

/** Any OpenAI-compatible endpoint (OpenAI, Together, Groq, a local vLLM…). */
async function openaiCompatible({ model, system, user, policy, options, timeoutMs }) {
  const apiKey = requireKey(options.apiKeyEnv ?? "OPENAI_API_KEY");
  const baseUrl = options.baseUrl ?? "https://api.openai.com/v1";
  const messages = [];
  if (system) messages.push({ role: "system", content: system });
  messages.push({ role: "user", content: user });

  const { json, latencyMs } = await postJSON(`${baseUrl}/chat/completions`, {
    headers: { Authorization: `Bearer ${apiKey}` },
    body: {
      model,
      messages,
      temperature: options.temperature ?? 0.4,
      top_p: policy?.top_p,
      max_tokens: policy?.max_output_tokens,
      ...(options.body ?? {}),
    },
    timeoutMs,
  });

  const choice = json?.choices?.[0];
  return {
    text: choice?.message?.content ?? "",
    finishReason: choice?.finish_reason ?? null,
    latencyMs,
    tokensIn: json?.usage?.prompt_tokens ?? 0,
    tokensOut: json?.usage?.completion_tokens ?? 0,
    servedBy: baseUrl,
    raw: json,
  };
}

/** Anthropic Messages API. */
async function anthropic({ model, system, user, policy, options, timeoutMs }) {
  const apiKey = requireKey(options.apiKeyEnv ?? "ANTHROPIC_API_KEY");
  const { json, latencyMs } = await postJSON("https://api.anthropic.com/v1/messages", {
    headers: { "x-api-key": apiKey, "anthropic-version": "2023-06-01" },
    body: {
      model,
      system,
      messages: [{ role: "user", content: user }],
      max_tokens: policy?.max_output_tokens ?? 1024,
      temperature: options.temperature ?? 0.4,
      ...(options.body ?? {}),
    },
    timeoutMs,
  });

  return {
    text: (json?.content ?? []).map((block) => block.text ?? "").join(""),
    finishReason: json?.stop_reason ?? null,
    latencyMs,
    tokensIn: json?.usage?.input_tokens ?? 0,
    tokensOut: json?.usage?.output_tokens ?? 0,
    servedBy: "anthropic",
    raw: json,
  };
}

/**
 * No network. Echoes a deterministic answer built from the prompt so the
 * harness itself — prompt seam, graders, report — can be exercised and
 * regression-tested without spending credits or holding a key.
 */
async function mock({ user, policy }) {
  const speech = user.match(/<user_speech>([\s\S]*?)<\/user_speech>/)?.[1] ?? "";
  const history = user.match(/=== Conversation History ===\n([\s\S]*?)\n\n/)?.[1] ?? "";
  const facts = [...history.matchAll(/(\$[\d.,]+ ?[KMB]?|\d+%|[A-Z][a-z]+ \d{1,2}|\d+ ?(?:ms|weeks?|days?))/g)]
    .map((m) => m[0])
    .slice(0, 4);
  // Deliberately free of any figure that was not in the transcript, so a mock
  // run exercises the graders without tripping the invented-figure check.
  const text = [
    `Answering "${speech.trim()}" directly.`,
    facts.length ? `From what was said earlier: ${facts.join(", ")}.` : "",
    "That is the whole of it as far as this meeting has gone.",
  ]
    .filter(Boolean)
    .join(" ");
  return {
    text,
    finishReason: "stop",
    latencyMs: 0,
    tokensIn: Math.ceil(user.length / 4),
    tokensOut: Math.ceil(text.length / 4),
    servedBy: "mock",
    raw: null,
  };
}

export const PROVIDERS = {
  openrouter,
  gemini,
  openai: openaiCompatible,
  "openai-compatible": openaiCompatible,
  anthropic,
  mock,
};

export { ProviderError };

/** Call a provider with bounded retry on 429/5xx/timeout. */
export async function callModel(request, { retries = 2 } = {}) {
  const adapter = PROVIDERS[request.provider];
  if (!adapter) {
    throw new ProviderError(
      `Unknown provider '${request.provider}'. Known: ${Object.keys(PROVIDERS).join(", ")}`,
    );
  }
  let lastError = null;
  for (let attempt = 0; attempt <= retries; attempt += 1) {
    try {
      return await adapter(request);
    } catch (error) {
      lastError = error;
      if (!(error instanceof ProviderError) || !error.retryable || attempt === retries) break;
      await new Promise((resolve) => setTimeout(resolve, 800 * 2 ** attempt));
    }
  }
  throw lastError;
}
