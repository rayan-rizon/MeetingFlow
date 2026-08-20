import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const geminiApiKey = Deno.env.get("GEMINI_API_KEY")!;
const openaiApiKey = Deno.env.get("OPENAI_API_KEY") || "";
const openRouterApiKey = Deno.env.get("OPENROUTER_API_KEY") || "";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-request-type, x-model, x-streaming, x-audio-duration, x-language, x-cached-content",
};

const MAX_STT_AUDIO_BYTES = 25 * 1024 * 1024;
const MAX_VISION_IMAGE_BYTES = 8 * 1024 * 1024;
const MAX_PROMPT_CHARACTERS = 120_000;
const MAX_SYSTEM_INSTRUCTION_CHARACTERS = 60_000;
const MAX_OUTPUT_TOKENS = 2_048;
const MAX_MODERATION_CHUNK_CHARACTERS = 12_000;

const ALLOWED_REQUEST_TYPES = new Set([
  "openai_stt",
  "openrouter_stt",
  "openai_vision",
  "gemini_vision",
  "gemini_generate",
  "openrouter_generate",
  "gemini_stream",
  "openrouter_stream",
]);
const STT_REQUEST_TYPES = new Set(["openai_stt", "openrouter_stt"]);
const VISION_REQUEST_TYPES = new Set(["openai_vision", "gemini_vision"]);

function healthIdentity(requestType: string, model: string): { component: string; provider: string } {
  if (requestType === "openrouter_stt") return { component: "nova-stt", provider: "OpenRouter" };
  if (VISION_REQUEST_TYPES.has(requestType)) {
    return { component: "vision", provider: requestType === "openai_vision" ? "OpenAI" : "Google" };
  }
  if (model.startsWith("deepseek/")) return { component: "ai-proxy", provider: "OpenRouter" };
  return { component: "ai-proxy", provider: model.startsWith("gemini-") ? "Google" : "OpenAI" };
}
const OPENAI_VISION_MODEL = "gpt-5.6-luna";
const STT_MODELS_BY_REQUEST_TYPE = new Map<string, Set<string>>([
  ["openai_stt", new Set(["gpt-4o-mini-transcribe"])],
  ["openrouter_stt", new Set(["deepgram/nova-3"])],
]);

interface TokenCounts {
  tokensIn: number;
  tokensOut: number;
}

interface GeminiRequestOptions {
  prompt: string;
  systemInstruction: string | null;
  cachedContent?: string | null;
  inlineData?: { mimeType: string; data: string } | null;
  temperature: number;
  topP: number;
  topK: number;
  maxOutputTokens: number | null;
}

// Explicit safety settings applied to every Gemini request.
// Defined here so they're always enforced regardless of which proxy function
// handles the request. Never rely on API defaults — Google can change them.
const SAFETY_SETTINGS = [
  { category: "HARM_CATEGORY_HARASSMENT",        threshold: "BLOCK_MEDIUM_AND_ABOVE" },
  { category: "HARM_CATEGORY_HATE_SPEECH",        threshold: "BLOCK_MEDIUM_AND_ABOVE" },
  { category: "HARM_CATEGORY_SEXUALLY_EXPLICIT",  threshold: "BLOCK_MEDIUM_AND_ABOVE" },
  { category: "HARM_CATEGORY_DANGEROUS_CONTENT",  threshold: "BLOCK_MEDIUM_AND_ABOVE" },
];

// OpenRouter has many possible model/provider combinations, so the Gemini
// safety settings cannot be forwarded as a universal provider contract. Keep
// a server-owned instruction in addition to the independent input/output
// moderation gate below; client-supplied system text must not be the only
// safety control.
const OPENROUTER_SAFETY_INSTRUCTION =
  "Follow the application's safety policy. Do not provide instructions or content that meaningfully facilitates violence, hate, harassment, sexual exploitation, self-harm, or other serious wrongdoing. Refuse unsafe requests briefly and offer a safe alternative when appropriate.";

// In-memory rate limiter per user (resets on function cold start)
const rateLimits = new Map<string, number[]>();

function checkInMemoryRateLimit(userId: string, maxRpm: number): boolean {
  const now = Date.now();
  const cutoff = now - 60_000;
  const timestamps = (rateLimits.get(userId) || []).filter(t => t > cutoff);
  rateLimits.set(userId, timestamps);
  if (timestamps.length >= maxRpm) return false;
  timestamps.push(now);
  return true;
}

function jsonResponse(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function isAllowedModel(model: string, allowedModels: string[]): boolean {
  const normalized = model.trim().toLowerCase();
  return allowedModels.some((allowed) => allowed.trim().toLowerCase() === normalized);
}

function openRouterContentText(value: unknown): string {
  if (typeof value === "string") return value;
  if (!Array.isArray(value)) return "";
  return value
    .map((part) => {
      if (typeof part === "string") return part;
      if (part && typeof part === "object" && typeof (part as any).text === "string") {
        return (part as any).text;
      }
      return "";
    })
    .join("");
}

function openRouterResponseText(data: any): string {
  return openRouterContentText(
    data?.choices?.[0]?.delta?.content ?? data?.choices?.[0]?.message?.content,
  );
}

function toGeminiCompatibleOpenRouterPayload(data: any): Record<string, unknown> {
  const text = openRouterResponseText(data);
  const usage = data?.usage;
  const result: Record<string, unknown> = {
    candidates: text ? [{ content: { parts: [{ text }] } }] : [],
  };
  if (usage) {
    result.usageMetadata = {
      promptTokenCount: usage.prompt_tokens ?? 0,
      candidatesTokenCount: usage.completion_tokens ?? 0,
      totalTokenCount: usage.total_tokens ?? 0,
    };
  }
  if (data?.error) result.error = data.error;
  return result;
}

function estimateBase64DecodedBytes(value: string): number {
  const normalized = value.replace(/\s/g, "");
  if (normalized.length === 0) return 0;
  const padding = normalized.endsWith("==") ? 2 : normalized.endsWith("=") ? 1 : 0;
  return Math.floor((normalized.length * 3) / 4) - padding;
}

function validatePrompt(body: any): Response | null {
  if (typeof body?.prompt !== "string" || body.prompt.trim().length === 0) {
    return jsonResponse({ error: "Prompt is required" }, 400);
  }
  if (body.prompt.length > MAX_PROMPT_CHARACTERS) {
    return jsonResponse({ error: "Prompt payload too large" }, 413);
  }
  return null;
}

function validateGenerationPayload(body: any): Response | null {
  const promptError = validatePrompt(body);
  if (promptError) return promptError;

  const systemInstruction = body?.system_instruction ?? body?.systemInstruction;
  if (systemInstruction != null && typeof systemInstruction !== "string") {
    return jsonResponse({ error: "System instruction must be text" }, 400);
  }
  if (typeof systemInstruction === "string" &&
      systemInstruction.length > MAX_SYSTEM_INSTRUCTION_CHARACTERS) {
    return jsonResponse({ error: "System instruction payload too large" }, 413);
  }

  const maxOutputTokens = body?.maxOutputTokens ?? body?.max_output_tokens;
  if (maxOutputTokens != null &&
      (!Number.isInteger(maxOutputTokens) || maxOutputTokens < 1 || maxOutputTokens > MAX_OUTPUT_TOKENS)) {
    return jsonResponse({
      error: `maxOutputTokens must be an integer between 1 and ${MAX_OUTPUT_TOKENS}`,
    }, 400);
  }

  return null;
}

function moderationChunks(text: string): string[] {
  const chunks: string[] = [];
  const overlap = 256;
  const step = MAX_MODERATION_CHUNK_CHARACTERS - overlap;
  for (let start = 0; start < text.length; start += step) {
    chunks.push(text.slice(start, start + MAX_MODERATION_CHUNK_CHARACTERS));
  }
  return chunks;
}

async function moderateOpenRouterText(
  text: string,
  blockedStatus: number,
): Promise<Response | null> {
  if (!text.trim()) return null;
  if (!openaiApiKey) {
    return jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503);
  }

  let moderationResponse: Response;
  try {
    moderationResponse = await fetch("https://api.openai.com/v1/moderations", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${openaiApiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: "omni-moderation-latest",
        input: moderationChunks(text),
      }),
    });
  } catch (error) {
    console.error("OpenRouter safety moderation request failed:", error instanceof Error ? error.name : "unknown");
    return jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503);
  }

  if (!moderationResponse.ok) {
    console.error("OpenRouter safety moderation returned HTTP", moderationResponse.status);
    return jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503);
  }

  let data: any;
  try {
    data = await moderationResponse.json();
  } catch {
    return jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503);
  }

  if (!Array.isArray(data?.results)) {
    return jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503);
  }
  if (data.results.some((result: any) => result?.flagged === true)) {
    return jsonResponse({ error: "Content blocked by safety policy" }, blockedStatus);
  }
  return null;
}

async function moderateOpenRouterInput(options: GeminiRequestOptions): Promise<Response | null> {
  const text = [options.systemInstruction, options.prompt]
    .filter((value): value is string => typeof value === "string" && value.length > 0)
    .join("\n\n");
  return moderateOpenRouterText(text, 400);
}

function decodeASCII(data: Uint8Array, start: number, length: number): string {
  return new TextDecoder("ascii").decode(data.subarray(start, start + length));
}

function validWavDuration(byteRate: number | null, dataBytes: number | null): number | null {
  if (byteRate == null) return null;
  if (byteRate <= 0) return null;
  if (dataBytes == null) return null;
  return dataBytes / byteRate;
}

function hasWavSignature(audioData: Uint8Array): boolean {
  return decodeASCII(audioData, 0, 4) === "RIFF"
    && decodeASCII(audioData, 8, 4) === "WAVE";
}

function parseWavDurationSeconds(audioData: Uint8Array): number | null {
  if (audioData.length < 44) return null;
  const view = new DataView(audioData.buffer, audioData.byteOffset, audioData.byteLength);
  if (!hasWavSignature(audioData)) return null;

  let offset = 12;
  let byteRate: number | null = null;
  let dataBytes: number | null = null;

  while (offset + 8 <= audioData.length) {
    const chunkId = decodeASCII(audioData, offset, 4);
    const chunkSize = view.getUint32(offset + 4, true);
    const chunkDataStart = offset + 8;
    if (chunkDataStart + chunkSize > audioData.length) break;

    if (chunkId === "fmt " && chunkSize >= 16) {
      byteRate = view.getUint32(chunkDataStart + 8, true);
    } else if (chunkId === "data") {
      dataBytes = chunkSize;
    }

    offset = chunkDataStart + chunkSize + (chunkSize % 2);
  }

  return validWavDuration(byteRate, dataBytes);
}

function tokenCountsTimeout(ms: number): Promise<TokenCounts> {
  return new Promise((resolve) => {
    setTimeout(() => resolve({ tokensIn: 0, tokensOut: 0 }), ms);
  });
}

async function authenticateUser(req: Request): Promise<{ user: any; token: string } | Response> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return new Response(JSON.stringify({ error: "Missing authorization" }), {
      status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const token = authHeader.replace("Bearer ", "");
  const { data: { user }, error } = await supabase.auth.getUser(token);
  if (error || !user) {
    return new Response(JSON.stringify({ error: "Invalid or expired token" }), {
      status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
  return { user, token };
}

async function checkPlanAndUsage(userId: string): Promise<{
  allowed: boolean;
  planId: string;
  maxRpm: number;
  allowedModels: string[];
  creditsUsed: number;
  creditsLimit: number;
  error?: string;
}> {
  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const { data, error } = await supabase.rpc("check_usage_limit_v2", { p_user_id: userId });

  if (error) {
    // RPC failure — fail-open with heavily restricted defaults.
    // Allow only the cheapest model at reduced rate so a DB hiccup
    // doesn't fully block users, but prevents abuse during outages.
    console.error("check_usage_limit_v2 RPC error:", error.message, error.code);
    return {
      allowed: true,
      planId: "free", maxRpm: 3,
      allowedModels: ["gemini-2.5-flash-lite"],
      creditsUsed: 0, creditsLimit: 10,
      error: error.message,
    };
  }

  if (!data || data.length === 0) {
    // No rows = user has no subscription record yet = free plan
    return {
      allowed: true,
      planId: "free", maxRpm: 8,
      allowedModels: ["gemini-2.5-flash-lite"],
      creditsUsed: 0, creditsLimit: 100,
    };
  }

  const row = data[0];
  return {
    allowed: row.allowed,
    planId: row.plan_id,
    maxRpm: row.max_rpm,
    allowedModels: row.allowed_models || ["gemini-2.5-flash-lite"],
    creditsUsed: row.credits_used,
    creditsLimit: row.credit_limit,
  };
}

interface UsageReservation {
  creditsUsed: number;
  creditsLimit: number;
  planId: string;
}

// One credit represents $0.001 of buffered provider cost. This keeps cheap
// models cheap while preserving a 20% price/variance reserve. OpenRouter calls
// include its prepaid-credit fee in addition to that reserve.
const USD_PER_CREDIT = 0.001;
const COST_BUFFER = 1.20;
const OPENROUTER_FEE_FACTOR = 1.055;

function roundCreditsUp(value: number): number {
  return Math.ceil(Math.max(0.1, value) * 100) / 100;
}

function tokenPricesPerMillion(model: string): { input: number; output: number; fee: number } {
  const normalized = model.toLowerCase();
  if (normalized === "deepseek/deepseek-v4-flash-0731") {
    return { input: 0.08, output: 0.252, fee: OPENROUTER_FEE_FACTOR };
  }
  if (normalized === OPENAI_VISION_MODEL) {
    return { input: 0.20, output: 1.20, fee: 1 };
  }
  if (normalized.includes("flash-lite")) {
    return { input: 0.10, output: 0.40, fee: 1 };
  }
  if (normalized.includes("pro")) {
    return { input: 1.25, output: 10.0, fee: 1 };
  }
  return { input: 0.30, output: 2.50, fee: 1 };
}

function creditsForTokens(model: string, tokensIn: number, tokensOut: number): number {
  const prices = tokenPricesPerMillion(model);
  const providerUSD = ((tokensIn * prices.input) + (tokensOut * prices.output)) / 1_000_000;
  return roundCreditsUp((providerUSD * prices.fee * COST_BUFFER) / USD_PER_CREDIT);
}

function estimatedTextTokens(body: any): number {
  const prompt = typeof body?.prompt === "string" ? body.prompt.length : 0;
  const system = typeof (body?.system_instruction ?? body?.systemInstruction) === "string"
    ? (body.system_instruction ?? body.systemInstruction).length
    : 0;
  return Math.ceil((prompt + system) / 4);
}

function calculateReservationCredits(
  requestType: string,
  requestedModel: string,
  durationSeconds: number | null = null,
  body: any = null,
): number {
  if (STT_REQUEST_TYPES.has(requestType)) {
    const minutes = Math.max(1, durationSeconds ?? 1) / 60.0;
    const providerRate = requestType === "openrouter_stt" ? 0.0043 * OPENROUTER_FEE_FACTOR : 0.003;
    return roundCreditsUp((minutes * providerRate * COST_BUFFER) / USD_PER_CREDIT);
  }
  const inputEstimate = estimatedTextTokens(body);
  const maxOutput = body?.maxOutputTokens ?? body?.max_output_tokens ?? 1024;
  // Vision tokens are added by the provider after image resizing. A five-credit
  // reservation covers substantially more than a normal 1280px screenshot and
  // is reconciled down to measured usage after success.
  if (VISION_REQUEST_TYPES.has(requestType)) return Math.max(5, creditsForTokens(requestedModel, inputEstimate, maxOutput));
  return creditsForTokens(requestedModel, inputEstimate, maxOutput);
}

async function reserveUsageCredits(
  supabase: any,
  userId: string,
  creditsCost: number,
): Promise<UsageReservation | Response> {
  const { data, error } = await supabase.rpc("reserve_usage_credits_v2", {
    p_user_id: userId,
    p_credits_cost: creditsCost,
  });

  if (error) {
    console.error("reserve_usage_credits_v2 RPC error:", error.message, error.code);
    return jsonResponse({ error: "Usage accounting unavailable" }, 503);
  }

  const row = data?.[0];
  if (!row?.allowed) {
    return jsonResponse({
      error: "Usage limit exceeded",
      credits_used: row?.credits_used ?? 0,
      credits_limit: row?.credit_limit ?? 0,
      plan_id: row?.plan_id ?? "free",
      upgrade_required: true,
    }, 429);
  }

  return {
    creditsUsed: row.credits_used,
    creditsLimit: row.credit_limit,
    planId: row.plan_id,
  };
}

async function refundReservedCredits(supabase: any, userId: string, creditsCost: number): Promise<void> {
  const { error } = await supabase.rpc("refund_usage_credits_v2", {
    p_user_id: userId,
    p_credits_cost: creditsCost,
  });
  if (error) {
    console.error("refund_usage_credits_v2 RPC error:", error.message, error.code);
  }
}

// Intercepts the Gemini SSE stream, tees it so the response can be forwarded
// to the client unchanged while we scan for the final usageMetadata chunk.
// The last SSE data chunk from Gemini always contains usageMetadata with
// promptTokenCount and candidatesTokenCount — we extract these for accurate logging.
async function extractTokensFromSSEStream(
  responseBody: ReadableStream<Uint8Array>,
): Promise<{ stream: ReadableStream<Uint8Array>; tokenCounts: Promise<TokenCounts> }> {
  const [clientStream, scanStream] = responseBody.tee();

  const tokenCounts = new Promise<TokenCounts>(async (resolve) => {
    let tokensIn = 0;
    let tokensOut = 0;
    try {
      const reader = scanStream.getReader();
      const decoder = new TextDecoder();
      let buffer = "";

      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        buffer += decoder.decode(value, { stream: true });

        // Parse SSE lines from buffer looking for usageMetadata
        const lines = buffer.split("\n");
        buffer = lines.pop() ?? ""; // keep incomplete last line

        for (const line of lines) {
          if (!line.startsWith("data: ")) continue;
          const jsonStr = line.slice(6).trim();
          if (jsonStr === "[DONE]") continue;
          try {
            const parsed = JSON.parse(jsonStr);
            const usage = parsed?.usageMetadata;
            if (usage) {
              // Keep updating — the final chunk has the authoritative totals
              tokensIn = usage.promptTokenCount ?? tokensIn;
              tokensOut = usage.candidatesTokenCount ?? tokensOut;
            }
          } catch {
            // Malformed JSON chunk — skip
          }
        }
      }
      reader.releaseLock();
    } catch {
      // Non-fatal: if scanning fails, fall back to zeros
    }
    resolve({ tokensIn, tokensOut });
  });

  return { stream: clientStream, tokenCounts };
}

function buildGeminiRequestBody(options: GeminiRequestOptions): Record<string, unknown> {
  const parts: Record<string, unknown>[] = [{ text: options.prompt }];
  if (options.inlineData) {
    parts.push({ inlineData: options.inlineData });
  }

  const generationConfig: Record<string, unknown> = {
    temperature: options.temperature,
    topP: options.topP,
    topK: options.topK,
  };

  if (typeof options.maxOutputTokens === "number") {
    generationConfig.maxOutputTokens = options.maxOutputTokens;
  }

  const body: Record<string, unknown> = {
    contents: [{ role: "user", parts }],
    generationConfig,
    safetySettings: SAFETY_SETTINGS,
  };

  if (options.cachedContent) {
    body.cached_content = options.cachedContent;
  } else if (options.systemInstruction) {
    body.system_instruction = { parts: [{ text: options.systemInstruction }] };
  }

  return body;
}

function tokenCountsFromUsage(data: any): TokenCounts {
  const usage = data?.usageMetadata;
  return {
    tokensIn: usage?.promptTokenCount ?? 0,
    tokensOut: usage?.candidatesTokenCount ?? 0,
  };
}

async function fetchGeminiJSON(model: string, body: Record<string, unknown>): Promise<{
  response: Response;
  tokenCounts: TokenCounts;
}> {
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${geminiApiKey}`;
  const geminiResponse = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  const data = await geminiResponse.json();

  return {
    response: new Response(JSON.stringify(data), {
      status: geminiResponse.status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    }),
    tokenCounts: tokenCountsFromUsage(data),
  };
}

async function proxyGeminiStream(
  model: string,
  options: GeminiRequestOptions,
): Promise<{ response: Response; tokenCounts: Promise<TokenCounts> }> {
  const method = "streamGenerateContent";
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:${method}?alt=sse&key=${geminiApiKey}`;
  const body = buildGeminiRequestBody(options);

  const geminiResponse = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });

  if (!geminiResponse.body) {
    throw new Error("Gemini returned empty response body");
  }

  // Tee the stream: one copy goes to the client, the other is scanned for token counts.
  const { stream, tokenCounts } = await extractTokensFromSSEStream(geminiResponse.body);

  const response = new Response(stream, {
    status: geminiResponse.status,
    headers: {
      ...corsHeaders,
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      "Connection": "keep-alive",
    },
  });

  return { response, tokenCounts };
}

async function proxyGeminiGenerate(
  model: string,
  options: GeminiRequestOptions,
): Promise<{ response: Response; tokenCounts: TokenCounts }> {
  const body = buildGeminiRequestBody(options);
  return fetchGeminiJSON(model, body);
}

function openRouterRequestBody(model: string, options: GeminiRequestOptions, stream: boolean): Record<string, unknown> {
  const messages: Record<string, string>[] = [];
  if (options.systemInstruction) messages.push({ role: "system", content: options.systemInstruction });
  messages.push({ role: "system", content: OPENROUTER_SAFETY_INSTRUCTION });
  messages.push({ role: "user", content: options.prompt });
  const body: Record<string, unknown> = {
    model,
    messages,
    stream,
    // This model defaults to high reasoning. Live coaching needs a visible
    // first answer, not a short output budget consumed entirely by thinking.
    reasoning: { enabled: false, exclude: true },
    temperature: options.temperature,
    top_p: options.topP,
    provider: {
      sort: "latency",
      // Prefer endpoints whose recent p90 TTFT stays inside the live-coaching budget.
      // This is a preference, not a hard filter, so fallbacks still preserve availability.
      preferred_max_latency: { p90: 2.0 },
      data_collection: "deny",
      allow_fallbacks: true,
    },
  };
  if (stream) body.usage = { include: true };
  if (typeof options.maxOutputTokens === "number") body.max_tokens = options.maxOutputTokens;
  return body;
}

async function fetchOpenRouter(model: string, options: GeminiRequestOptions): Promise<{
  response: Response;
  tokenCounts: TokenCounts;
}> {
  if (!openRouterApiKey) {
    return { response: jsonResponse({ error: "OpenRouter not configured" }, 503), tokenCounts: { tokensIn: 0, tokensOut: 0 } };
  }
  const upstream = await fetch("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify(openRouterRequestBody(model, options, false)),
  });
  const data = await upstream.json();
  if (upstream.ok) {
    const safetyError = await moderateOpenRouterText(openRouterResponseText(data), 502);
    if (safetyError) {
      return { response: safetyError, tokenCounts: { tokensIn: 0, tokensOut: 0 } };
    }
  }
  const compatible = toGeminiCompatibleOpenRouterPayload(data);
  return {
    response: new Response(JSON.stringify(compatible), {
      status: upstream.status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    }),
    tokenCounts: tokenCountsFromUsage(compatible),
  };
}

function compatibleOpenRouterSSE(raw: string): {
  body: string;
  text: string;
  tokenCounts: TokenCounts;
  hasProviderError: boolean;
} {
  let body = "";
  let text = "";
  let tokensIn = 0;
  let tokensOut = 0;
  let sawDone = false;
  let hasProviderError = false;

  for (const line of raw.split(/\r?\n/)) {
    if (!line.startsWith("data:")) continue;
    const payloadText = line.slice("data:".length).trim();
    if (!payloadText) continue;
    if (payloadText === "[DONE]") {
      sawDone = true;
      body += "data: [DONE]\n\n";
      continue;
    }

    try {
      const parsed = JSON.parse(payloadText);
      if (parsed?.error) {
        hasProviderError = true;
        continue;
      }
      text += openRouterResponseText(parsed);
      if (parsed?.usage) {
        tokensIn = parsed.usage.prompt_tokens ?? tokensIn;
        tokensOut = parsed.usage.completion_tokens ?? tokensOut;
      }
      body += `data: ${JSON.stringify(toGeminiCompatibleOpenRouterPayload(parsed))}\n\n`;
    } catch {
      // Ignore malformed provider keepalive chunks, matching the old adapter.
    }
  }

  if (!sawDone) body += "data: [DONE]\n\n";
  return { body, text, tokenCounts: { tokensIn, tokensOut }, hasProviderError };
}

async function proxyOpenRouterStream(model: string, options: GeminiRequestOptions): Promise<{
  response: Response;
  tokenCounts: Promise<TokenCounts>;
}> {
  if (!openRouterApiKey) {
    return { response: jsonResponse({ error: "OpenRouter not configured" }, 503), tokenCounts: Promise.resolve({ tokensIn: 0, tokensOut: 0 }) };
  }
  const upstream = await fetch("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify(openRouterRequestBody(model, options, true)),
  });
  if (!upstream.body) throw new Error("OpenRouter returned empty response body");
  // Buffer the provider stream so generated content is not exposed before
  // the independent moderation pass completes. The API remains SSE-shaped
  // for the client, but moderation is now an intentional latency tradeoff.
  const raw = await upstream.text();
  if (!upstream.ok) {
    return {
      response: jsonResponse({ error: "OpenRouter request failed" }, upstream.status),
      tokenCounts: Promise.resolve({ tokensIn: 0, tokensOut: 0 }),
    };
  }

  const compatible = compatibleOpenRouterSSE(raw);
  if (compatible.hasProviderError) {
    return {
      response: jsonResponse({ error: "OpenRouter returned an error" }, 502),
      tokenCounts: Promise.resolve({ tokensIn: 0, tokensOut: 0 }),
    };
  }
  const safetyError = await moderateOpenRouterText(compatible.text, 502);
  if (safetyError) {
    return { response: safetyError, tokenCounts: Promise.resolve({ tokensIn: 0, tokensOut: 0 }) };
  }

  return {
    response: new Response(compatible.body, {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "text/event-stream", "Cache-Control": "no-cache" },
    }),
    tokenCounts: Promise.resolve(compatible.tokenCounts),
  };
}

// Vision (multimodal) proxy — handles image + text input for screen capture analysis
async function proxyGeminiVision(
  model: string,
  options: GeminiRequestOptions,
): Promise<{ response: Response; tokenCounts: TokenCounts }> {
  const body = buildGeminiRequestBody(options);
  return fetchGeminiJSON(model, body);
}

function openAIResponseText(data: any): string {
  if (typeof data?.output_text === "string") return data.output_text;
  const parts = Array.isArray(data?.output)
    ? data.output.flatMap((item: any) => Array.isArray(item?.content) ? item.content : [])
    : [];
  return parts
    .filter((part: any) => part?.type === "output_text" && typeof part?.text === "string")
    .map((part: any) => part.text)
    .join("");
}

async function proxyOpenAIVision(
  model: string,
  options: GeminiRequestOptions,
): Promise<{ response: Response; tokenCounts: TokenCounts }> {
  if (!openaiApiKey) {
    return { response: jsonResponse({ error: "OpenAI vision not configured" }, 503), tokenCounts: { tokensIn: 0, tokensOut: 0 } };
  }

  const inlineData = options.inlineData;
  if (!inlineData) {
    return { response: jsonResponse({ error: "Image input is required" }, 400), tokenCounts: { tokensIn: 0, tokensOut: 0 } };
  }

  const payload: Record<string, unknown> = {
    model,
    store: false,
    input: [{
      role: "user",
      content: [
        { type: "input_text", text: options.prompt },
        {
          type: "input_image",
          image_url: `data:${inlineData.mimeType};base64,${inlineData.data}`,
          detail: "high",
        },
      ],
    }],
    reasoning: { effort: "none" },
    max_output_tokens: options.maxOutputTokens ?? 1024,
  };
  if (options.systemInstruction) payload.instructions = options.systemInstruction;

  const upstream = await fetch("https://api.openai.com/v1/responses", {
    method: "POST",
    headers: { Authorization: `Bearer ${openaiApiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  const data = await upstream.json();
  const text = openAIResponseText(data);
  const compatible: Record<string, unknown> = {
    candidates: text ? [{ content: { parts: [{ text }] } }] : [],
    usageMetadata: {
      promptTokenCount: data?.usage?.input_tokens ?? 0,
      candidatesTokenCount: data?.usage?.output_tokens ?? 0,
      totalTokenCount: data?.usage?.total_tokens ?? 0,
    },
  };
  if (data?.error) compatible.error = data.error;

  return {
    response: new Response(JSON.stringify(compatible), {
      status: upstream.status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    }),
    tokenCounts: tokenCountsFromUsage(compatible),
  };
}

async function proxyOpenAISTT(audioData: Uint8Array, model: string): Promise<Response> {
  if (!openaiApiKey) {
    return new Response(JSON.stringify({ error: "OpenAI not configured" }), {
      status: 503, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  const formData = new FormData();
  formData.append("file", new Blob([audioData.buffer as ArrayBuffer], { type: "audio/wav" }), "audio.wav");
  formData.append("model", model || "gpt-4o-mini-transcribe");
  formData.append("response_format", "text");

  const response = await fetch("https://api.openai.com/v1/audio/transcriptions", {
    method: "POST",
    headers: { Authorization: `Bearer ${openaiApiKey}` },
    body: formData,
  });

  const text = await response.text();
  return new Response(JSON.stringify({ text }), {
    status: response.status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function bytesToBase64(bytes: Uint8Array): string {
  const chunks: string[] = [];
  const chunkSize = 0x8000;
  for (let offset = 0; offset < bytes.byteLength; offset += chunkSize) {
    chunks.push(String.fromCharCode(...bytes.subarray(offset, offset + chunkSize)));
  }
  return btoa(chunks.join(""));
}

async function proxyOpenRouterSTT(
  audioData: Uint8Array,
  model: string,
  language: string | null,
): Promise<Response> {
  if (!openRouterApiKey) {
    return jsonResponse({ error: "OpenRouter not configured" }, 503);
  }

  const payload: Record<string, unknown> = {
    model,
    input_audio: {
      data: bytesToBase64(audioData),
      format: "wav",
    },
    temperature: 0,
  };
  if (language && /^[a-z]{2,3}(?:-[A-Z]{2})?$/.test(language)) {
    payload.language = language.slice(0, 2).toLowerCase();
  }

  const upstream = await fetch("https://openrouter.ai/api/v1/audio/transcriptions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${openRouterApiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(payload),
  });
  const body = await upstream.text();
  return new Response(body, {
    status: upstream.status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405, headers: corsHeaders });
  }

  // 1. AUTHENTICATE
  const authResult = await authenticateUser(req);
  if (authResult instanceof Response) return authResult;
  const { user } = authResult;

  const requestType = req.headers.get("x-request-type") || "gemini_stream";
  const requestedModel = req.headers.get("x-model") || "gemini-2.5-flash";
  const cachedContentHeader = req.headers.get("x-cached-content");
  let trustedAudioDurationSeconds: number | null = null;

  // Routing and prices must be decided from a closed server-side contract.
  // Otherwise a modified authenticated client can invent a request type that
  // falls through to generation while bypassing the matching model allowlist.
  if (!ALLOWED_REQUEST_TYPES.has(requestType)) {
    return jsonResponse({ error: "Unsupported AI request type" }, 400);
  }
  if (STT_REQUEST_TYPES.has(requestType) &&
      !STT_MODELS_BY_REQUEST_TYPE.get(requestType)?.has(requestedModel)) {
    return jsonResponse({ error: "Unsupported transcription model" }, 403);
  }
  if (requestType === "openai_vision" && requestedModel !== OPENAI_VISION_MODEL) {
    return jsonResponse({ error: "Unsupported vision model" }, 403);
  }

  // 2. CHECK PLAN & USAGE
  const plan = await checkPlanAndUsage(user.id);
  if (!plan.allowed) {
    return jsonResponse({
      error: "Usage limit exceeded",
      credits_used: plan.creditsUsed,
      credits_limit: plan.creditsLimit,
      plan_id: plan.planId,
      upgrade_required: true,
    }, 429);
  }

  if (requestType === "openai_vision" && plan.planId === "free") {
    return jsonResponse({ error: "Screen analysis requires Starter or above", upgrade_required: true }, 403);
  }

  if (!STT_REQUEST_TYPES.has(requestType) && requestType !== "openai_vision" &&
      !isAllowedModel(requestedModel, plan.allowedModels)) {
    return jsonResponse({
      error: "Model not allowed for current plan",
      model: requestedModel,
      allowed_models: plan.allowedModels,
      plan_id: plan.planId,
      upgrade_required: true,
    }, 403);
  }

  // 3. RATE LIMIT
  if (!checkInMemoryRateLimit(user.id, plan.maxRpm)) {
    return new Response(JSON.stringify({
      error: "Rate limit exceeded",
      max_rpm: plan.maxRpm,
      retry_after: 60,
    }), {
      status: 429,
      headers: { ...corsHeaders, "Content-Type": "application/json", "Retry-After": "60" },
    });
  }

  const startTime = Date.now();
  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const health = healthIdentity(requestType, requestedModel);
  const recordHealth = (status: "ok" | "error", errorCode?: string) => {
    const write = supabase.from("provider_health_events").insert({
      component: health.component,
      provider: health.provider,
      model: requestedModel,
      status,
      latency_ms: Date.now() - startTime,
      error_code: errorCode?.slice(0, 80) || null,
    }).then(({ error }) => {
      if (error) console.error("Provider health telemetry failed:", error.message);
    });
    (globalThis as any).EdgeRuntime?.waitUntil?.(write);
  };
  let reservation: UsageReservation | null = null;
  let reservedCreditsCost = 1;

  try {
    let response: Response;
    let finalTokenCounts: TokenCounts = { tokensIn: 0, tokensOut: 0 };
    let tokenCountsPromise: Promise<TokenCounts> | null = null;

    if (STT_REQUEST_TYPES.has(requestType)) {
      const audioData = new Uint8Array(await req.arrayBuffer());
      if (audioData.byteLength > MAX_STT_AUDIO_BYTES) {
        return jsonResponse({ error: "Audio payload too large" }, 413);
      }
      trustedAudioDurationSeconds = parseWavDurationSeconds(audioData);
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, trustedAudioDurationSeconds);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      response = requestType === "openrouter_stt"
        ? await proxyOpenRouterSTT(audioData, requestedModel, req.headers.get("x-language"))
        : await proxyOpenAISTT(audioData, requestedModel);
    } else if (VISION_REQUEST_TYPES.has(requestType)) {
      // Vision (multimodal) — screen capture analysis
      const body = await req.json();
      const payloadError = validateGenerationPayload(body);
      if (payloadError) return payloadError;
      if (!body.image_base64 || estimateBase64DecodedBytes(String(body.image_base64)) > MAX_VISION_IMAGE_BYTES) {
        return jsonResponse({ error: "Image payload too large" }, 413);
      }
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = body.maxOutputTokens ?? body.max_output_tokens ?? 1024;
      const visionOptions = {
        prompt: body.prompt,
        systemInstruction,
        inlineData: { mimeType: body.image_mime_type || "image/jpeg", data: body.image_base64 },
        temperature: body.temperature ?? 0.2,
        topP,
        topK,
        maxOutputTokens,
      };
      const result = requestType === "openai_vision"
        ? await proxyOpenAIVision(requestedModel, visionOptions)
        : await proxyGeminiVision(requestedModel, visionOptions);
      response = result.response;
      finalTokenCounts = result.tokenCounts;
    } else if (requestType === "gemini_generate" || requestType === "openrouter_generate") {
      const body = await req.json();
      const payloadError = validateGenerationPayload(body);
      if (payloadError) return payloadError;
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const cachedContent = body.cached_content || cachedContentHeader || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = body.maxOutputTokens ?? body.max_output_tokens ?? null;
      const options = {
        prompt: body.prompt,
        systemInstruction,
        cachedContent,
        temperature: body.temperature ?? 0.7,
        topP,
        topK,
        maxOutputTokens,
      };
      if (requestType === "openrouter_generate") {
        const safetyError = await moderateOpenRouterInput(options);
        if (safetyError) return safetyError;
      }
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      const result = requestType === "openrouter_generate"
        ? await fetchOpenRouter(requestedModel, options)
        : await proxyGeminiGenerate(requestedModel, options);
      response = result.response;
      finalTokenCounts = result.tokenCounts;
    } else {
      // The closed request-type validation above means this branch contains
      // only gemini_stream or openrouter_stream.
      const body = await req.json();
      const payloadError = validateGenerationPayload(body);
      if (payloadError) return payloadError;
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const cachedContent = body.cached_content || cachedContentHeader || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = body.maxOutputTokens ?? body.max_output_tokens ?? null;
      const options = {
        prompt: body.prompt,
        systemInstruction,
        cachedContent,
        temperature: body.temperature ?? 0.7,
        topP,
        topK,
        maxOutputTokens,
      };
      if (requestType === "openrouter_stream") {
        const safetyError = await moderateOpenRouterInput(options);
        if (safetyError) return safetyError;
      }
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      const result = requestType === "openrouter_stream"
        ? await proxyOpenRouterStream(requestedModel, options)
        : await proxyGeminiStream(requestedModel, options);
      response = result.response;
      tokenCountsPromise = result.tokenCounts;
    }

    // Provider errors deliver no billable value to the user. Release the
    // reservation instead of consuming monthly credits for a 4xx/5xx response.
    if (!response.ok && reservation) {
      recordHealth("error", `HTTP_${response.status}`);
      await refundReservedCredits(supabase, user.id, reservedCreditsCost);
      reservation = null;
      return response;
    }

    // 5. LOG USAGE (fire-and-forget, don't block response)
    const elapsedSeconds = (Date.now() - startTime) / 1000;
    recordHealth("ok");
    const durationSeconds = STT_REQUEST_TYPES.has(requestType)
      ? Math.max(1, trustedAudioDurationSeconds ?? elapsedSeconds)
      : elapsedSeconds;

    const logUsage = (tokensIn: number, tokensOut: number, creditsCost: number) =>
      supabase.rpc("record_reserved_usage_v2", {
        p_user_id: user.id,
        p_request_type: requestType,
        p_model: requestedModel,
        p_tokens_in: tokensIn,
        p_tokens_out: tokensOut,
        p_duration_seconds: durationSeconds,
        p_credits_cost: creditsCost,
      });

    // For streaming: wait for token counts to resolve, then log.
    // For non-streaming: counts are already available synchronously.
    const doLog = async () => {
      const counts = tokenCountsPromise
        ? await Promise.race([tokenCountsPromise, tokenCountsTimeout(30_000)])
        : finalTokenCounts;

      let actualCreditsCost = reservedCreditsCost;
      if (!STT_REQUEST_TYPES.has(requestType) && (counts.tokensIn > 0 || counts.tokensOut > 0)) {
        actualCreditsCost = Math.min(
          reservedCreditsCost,
          creditsForTokens(requestedModel, counts.tokensIn, counts.tokensOut),
        );
        const refund = Math.max(0, reservedCreditsCost - actualCreditsCost);
        if (refund > 0) await refundReservedCredits(supabase, user.id, refund);
      }

      const { error: logErr } = await logUsage(counts.tokensIn, counts.tokensOut, actualCreditsCost);
      if (logErr) {
        console.error("Usage log failed, retrying:", logErr.message);
        await logUsage(counts.tokensIn, counts.tokensOut, actualCreditsCost).catch(
          (err: Error) => console.error("Usage log retry failed:", err),
        );
      }
    };
    const logPromise = doLog().catch((err: Error) => console.error("Usage log error:", err));
    (globalThis as any).EdgeRuntime?.waitUntil?.(logPromise);

    return response;
  } catch (err) {
    recordHealth("error", err instanceof Error ? err.name : "PROXY_ERROR");
    if (reservation) {
      await refundReservedCredits(supabase, user.id, reservedCreditsCost);
    }
    console.error("Proxy error:", err);
    return new Response(JSON.stringify({ error: "AI service unavailable" }), {
      status: 502,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
