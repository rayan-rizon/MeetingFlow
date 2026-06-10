import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const geminiApiKey = Deno.env.get("GEMINI_API_KEY")!;
const openaiApiKey = Deno.env.get("OPENAI_API_KEY") || "";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-request-type, x-model, x-streaming, x-audio-duration, x-cached-content",
};

// Explicit safety settings applied to every Gemini request.
// Defined here so they're always enforced regardless of which proxy function
// handles the request. Never rely on API defaults — Google can change them.
const SAFETY_SETTINGS = [
  { category: "HARM_CATEGORY_HARASSMENT",        threshold: "BLOCK_MEDIUM_AND_ABOVE" },
  { category: "HARM_CATEGORY_HATE_SPEECH",        threshold: "BLOCK_MEDIUM_AND_ABOVE" },
  { category: "HARM_CATEGORY_SEXUALLY_EXPLICIT",  threshold: "BLOCK_MEDIUM_AND_ABOVE" },
  { category: "HARM_CATEGORY_DANGEROUS_CONTENT",  threshold: "BLOCK_MEDIUM_AND_ABOVE" },
];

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

function isAllowedGeminiModel(model: string, allowedModels: string[]): boolean {
  const normalized = model.trim().toLowerCase();
  return allowedModels.some((allowed) => allowed.trim().toLowerCase() === normalized);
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

// Token counts extracted from the final SSE usageMetadata chunk.
interface TokenCounts {
  tokensIn: number;
  tokensOut: number;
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

async function proxyGeminiStream(
  prompt: string,
  systemInstruction: string | null,
  cachedContent: string | null,
  model: string,
  temperature: number,
  topP: number,
  topK: number,
  maxOutputTokens: number | null,
): Promise<{ response: Response; tokenCounts: Promise<TokenCounts> }> {
  const method = "streamGenerateContent";
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:${method}?alt=sse&key=${geminiApiKey}`;

  const body: any = {
    contents: [{ role: "user", parts: [{ text: prompt }] }],
    generationConfig: {
      temperature,
      topP,
      topK,
    },
    safetySettings: SAFETY_SETTINGS,
  };

  if (typeof maxOutputTokens === "number") {
    body.generationConfig.maxOutputTokens = maxOutputTokens;
  }

  if (cachedContent) {
    body.cached_content = cachedContent;
  } else if (systemInstruction) {
    body.system_instruction = { parts: [{ text: systemInstruction }] };
  }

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
  prompt: string,
  systemInstruction: string | null,
  cachedContent: string | null,
  model: string,
  temperature: number,
  topP: number,
  topK: number,
  maxOutputTokens: number | null,
): Promise<{ response: Response; tokenCounts: TokenCounts }> {
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${geminiApiKey}`;

  const body: any = {
    contents: [{ role: "user", parts: [{ text: prompt }] }],
    generationConfig: {
      temperature,
      topP,
      topK,
    },
    safetySettings: SAFETY_SETTINGS,
  };

  if (typeof maxOutputTokens === "number") {
    body.generationConfig.maxOutputTokens = maxOutputTokens;
  }

  if (cachedContent) {
    body.cached_content = cachedContent;
  } else if (systemInstruction) {
    body.system_instruction = { parts: [{ text: systemInstruction }] };
  }

  const geminiResponse = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });

  const data = await geminiResponse.json();

  // Extract token counts from the non-streaming response
  const usage = data?.usageMetadata;
  const tokenCounts: TokenCounts = {
    tokensIn: usage?.promptTokenCount ?? 0,
    tokensOut: usage?.candidatesTokenCount ?? 0,
  };

  return {
    response: new Response(JSON.stringify(data), {
      status: geminiResponse.status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    }),
    tokenCounts,
  };
}

// Vision (multimodal) proxy — handles image + text input for screen capture analysis
async function proxyGeminiVision(
  prompt: string,
  imageBase64: string,
  imageMimeType: string,
  systemInstruction: string | null,
  model: string,
  temperature: number,
  topP: number,
  topK: number,
  maxOutputTokens: number | null,
): Promise<{ response: Response; tokenCounts: TokenCounts }> {
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${geminiApiKey}`;

  const parts: any[] = [
    { text: prompt },
    { inlineData: { mimeType: imageMimeType || "image/jpeg", data: imageBase64 } },
  ];

  const body: any = {
    contents: [{ role: "user", parts }],
    generationConfig: {
      temperature,
      topP,
      topK,
    },
    safetySettings: SAFETY_SETTINGS,
  };

  if (typeof maxOutputTokens === "number") {
    body.generationConfig.maxOutputTokens = maxOutputTokens;
  }

  if (systemInstruction) {
    body.system_instruction = { parts: [{ text: systemInstruction }] };
  }

  const geminiResponse = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });

  const data = await geminiResponse.json();

  const usage = data?.usageMetadata;
  const tokenCounts: TokenCounts = {
    tokensIn: usage?.promptTokenCount ?? 0,
    tokensOut: usage?.candidatesTokenCount ?? 0,
  };

  return {
    response: new Response(JSON.stringify(data), {
      status: geminiResponse.status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    }),
    tokenCounts,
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

  if (requestType.startsWith("gemini_") && !isAllowedGeminiModel(requestedModel, plan.allowedModels)) {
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

  try {
    let response: Response;
    let finalTokenCounts: TokenCounts = { tokensIn: 0, tokensOut: 0 };
    let tokenCountsPromise: Promise<TokenCounts> | null = null;

    if (requestType === "openai_stt") {
      const audioData = new Uint8Array(await req.arrayBuffer());
      response = await proxyOpenAISTT(audioData, requestedModel);
    } else if (requestType === "gemini_vision") {
      // Vision (multimodal) — screen capture analysis
      const body = await req.json();
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = body.maxOutputTokens ?? body.max_output_tokens ?? 1024;
      const result = await proxyGeminiVision(
        body.prompt,
        body.image_base64,
        body.image_mime_type || "image/jpeg",
        systemInstruction,
        requestedModel,
        body.temperature ?? 0.2,
        topP,
        topK,
        maxOutputTokens,
      );
      response = result.response;
      finalTokenCounts = result.tokenCounts;
    } else if (requestType === "gemini_generate") {
      const body = await req.json();
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const cachedContent = body.cached_content || cachedContentHeader || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = body.maxOutputTokens ?? body.max_output_tokens ?? null;
      const result = await proxyGeminiGenerate(
        body.prompt,
        systemInstruction,
        cachedContent,
        requestedModel,
        body.temperature ?? 0.7,
        topP,
        topK,
        maxOutputTokens,
      );
      response = result.response;
      finalTokenCounts = result.tokenCounts;
    } else {
      // Default: gemini_stream
      const body = await req.json();
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const cachedContent = body.cached_content || cachedContentHeader || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = body.maxOutputTokens ?? body.max_output_tokens ?? null;
      const result = await proxyGeminiStream(
        body.prompt,
        systemInstruction,
        cachedContent,
        requestedModel,
        body.temperature ?? 0.7,
        topP,
        topK,
        maxOutputTokens,
      );
      response = result.response;
      tokenCountsPromise = result.tokenCounts;
    }

    // 5. LOG USAGE (fire-and-forget, don't block response)
    let durationSeconds = (Date.now() - startTime) / 1000;
    const providedDuration = req.headers.get("x-audio-duration");
    if (providedDuration) {
      const parsed = parseFloat(providedDuration);
      if (!isNaN(parsed) && parsed > 0) {
        durationSeconds = parsed;
      }
    }

    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    // Calculate credit cost logic to match client
    let creditsCost = 1; // Default
    if (requestType === "openai_stt") {
      creditsCost = Math.max(1, Math.ceil(durationSeconds / 60.0));
    } else if (requestType === "gemini_vision") {
      creditsCost = 3;
    } else {
      if (requestedModel.includes("pro")) {
        creditsCost = 5;
      } else if (requestedModel.includes("flash-lite")) {
        creditsCost = 1;
      } else {
        creditsCost = 2; // e.g. gemini-2.5-flash
      }
    }

    const logUsage = (tokensIn: number, tokensOut: number) =>
      supabase.rpc("increment_usage_v2", {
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

      const { error: logErr } = await logUsage(counts.tokensIn, counts.tokensOut);
      if (logErr) {
        console.error("Usage log failed, retrying:", logErr.message);
        await logUsage(counts.tokensIn, counts.tokensOut).catch(
          (err: Error) => console.error("Usage log retry failed:", err),
        );
      }
    };
    const logPromise = doLog().catch((err: Error) => console.error("Usage log error:", err));
    (globalThis as any).EdgeRuntime?.waitUntil?.(logPromise);

    return response;
  } catch (err) {
    console.error("Proxy error:", err);
    return new Response(JSON.stringify({ error: "AI service unavailable" }), {
      status: 502,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
