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

async function proxyGeminiStream(
  prompt: string,
  systemInstruction: string | null,
  cachedContent: string | null,
  model: string,
  temperature: number,
  topP: number,
  topK: number,
  maxOutputTokens: number | null,
): Promise<Response> {
  const method = "streamGenerateContent";
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:${method}?alt=sse&key=${geminiApiKey}`;

  const body: any = {
    contents: [{ role: "user", parts: [{ text: prompt }] }],
    generationConfig: {
      temperature,
      topP,
      topK,
    },
  };

  if (typeof maxOutputTokens === "number") {
    body.generationConfig.maxOutputTokens = maxOutputTokens;
  }

  if (cachedContent) {
    body.cached_content = cachedContent;
  } else if (systemInstruction) {
    body.system_instruction = { parts: [{ text: systemInstruction }] };
  }

  const response = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });

  // Stream the response back
  return new Response(response.body, {
    status: response.status,
    headers: {
      ...corsHeaders,
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      "Connection": "keep-alive",
    },
  });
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
): Promise<Response> {
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${geminiApiKey}`;

  const body: any = {
    contents: [{ role: "user", parts: [{ text: prompt }] }],
    generationConfig: {
      temperature,
      topP,
      topK,
    },
  };

  if (typeof maxOutputTokens === "number") {
    body.generationConfig.maxOutputTokens = maxOutputTokens;
  }

  if (cachedContent) {
    body.cached_content = cachedContent;
  } else if (systemInstruction) {
    body.system_instruction = { parts: [{ text: systemInstruction }] };
  }

  const response = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });

  const data = await response.json();
  return new Response(JSON.stringify(data), {
    status: response.status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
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
): Promise<Response> {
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
  };

  if (typeof maxOutputTokens === "number") {
    body.generationConfig.maxOutputTokens = maxOutputTokens;
  }

  if (systemInstruction) {
    body.system_instruction = { parts: [{ text: systemInstruction }] };
  }

  const response = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });

  const data = await response.json();
  return new Response(JSON.stringify(data), {
    status: response.status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function proxyOpenAISTT(audioData: Uint8Array, model: string): Promise<Response> {
  if (!openaiApiKey) {
    return new Response(JSON.stringify({ error: "OpenAI not configured" }), {
      status: 503, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  const formData = new FormData();
  formData.append("file", new Blob([audioData], { type: "audio/wav" }), "audio.wav");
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

  // 1. AUTHENTICATE
  const authResult = await authenticateUser(req);
  if (authResult instanceof Response) return authResult;
  const { user } = authResult;

  // 2. CHECK PLAN & USAGE
  const plan = await checkPlanAndUsage(user.id);
  if (!plan.allowed) {
    return new Response(JSON.stringify({
      error: "Usage limit exceeded",
      credits_used: plan.creditsUsed,
      credits_limit: plan.creditsLimit,
      plan_id: plan.planId,
      upgrade_required: true,
    }), {
      status: 429,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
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

  const requestType = req.headers.get("x-request-type") || "gemini_stream";
  const requestedModel = req.headers.get("x-model") || "gemini-2.5-flash";
  const cachedContentHeader = req.headers.get("x-cached-content");

  const startTime = Date.now();

  try {
    let response: Response;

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
      response = await proxyGeminiVision(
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
    } else if (requestType === "gemini_generate") {
      const body = await req.json();
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const cachedContent = body.cached_content || cachedContentHeader || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = body.maxOutputTokens ?? body.max_output_tokens ?? null;
      response = await proxyGeminiGenerate(
        body.prompt,
        systemInstruction,
        cachedContent,
        requestedModel,
        body.temperature ?? 0.7,
        topP,
        topK,
        maxOutputTokens,
      );
    } else {
      // Default: gemini_stream
      const body = await req.json();
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const cachedContent = body.cached_content || cachedContentHeader || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = body.maxOutputTokens ?? body.max_output_tokens ?? null;
      response = await proxyGeminiStream(
        body.prompt,
        systemInstruction,
        cachedContent,
        requestedModel,
        body.temperature ?? 0.7,
        topP,
        topK,
        maxOutputTokens,
      );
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

    const logUsage = () => supabase.rpc("increment_usage_v2", {
      p_user_id: user.id,
      p_request_type: requestType,
      p_model: requestedModel,
      p_tokens_in: 0,
      p_tokens_out: 0,
      p_duration_seconds: durationSeconds,
      p_credits_cost: creditsCost,
    });
    logUsage()
      .then(({ error: logErr }) => {
        if (logErr) {
          console.error("Usage log failed, retrying:", logErr.message);
          return logUsage();
        }
      })
      .catch((err: Error) => console.error("Usage log retry failed:", err));

    return response;
  } catch (err) {
    console.error("Proxy error:", err);
    return new Response(JSON.stringify({ error: "AI service unavailable" }), {
      status: 502,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});