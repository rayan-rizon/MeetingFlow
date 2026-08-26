import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  fetchWithDeadline,
  isOutboundRequestTimeout,
} from "../_shared/outbound-fetch.ts";

// ─── Environment ────────────────────────────────────────────
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY")!;
const stripeApiVersion = Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover";
const STRIPE_API_DEADLINE_MS = 15_000;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

// ─── Stripe API Helper ──────────────────────────────────────
async function stripePost(
  path: string,
  params: Record<string, string>,
): Promise<any> {
  const body = new URLSearchParams(params);
  const res = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${stripeSecretKey}`,
      "Content-Type": "application/x-www-form-urlencoded",
      "Stripe-Version": stripeApiVersion,
    },
    body: body.toString(),
  }, STRIPE_API_DEADLINE_MS);
  const data = await res.json();
  if (!res.ok) {
    throw new Error(
      `Stripe API error (${res.status}): ${data.error?.message || JSON.stringify(data)}`,
    );
  }
  return data;
}

// ─── Authenticate user via Supabase JWT ─────────────────────
async function authenticateUser(
  req: Request,
): Promise<{ userId: string; email: string } | Response> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return new Response(JSON.stringify({ error: "Missing authorization" }), {
      status: 401,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const token = authHeader.replace("Bearer ", "");
  const {
    data: { user },
    error,
  } = await supabase.auth.getUser(token);

  if (error || !user) {
    return new Response(
      JSON.stringify({ error: "Invalid or expired token" }),
      {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }

  return { userId: user.id, email: user.email || "" };
}

function isAllowedReturnUrl(value: string): boolean {
  try {
    const url = new URL(value);
    if (url.protocol === "meetingflow:" && url.hostname === "settings" && url.pathname === "") {
      return true;
    }
    if (
      url.protocol === "http:" &&
      (url.hostname === "localhost" || url.hostname === "127.0.0.1")
    ) {
      return true;
    }
    const configuredOrigins = [
      Deno.env.get("SITE_URL") || "",
      ...(Deno.env.get("CHECKOUT_RETURN_ORIGINS") || "").split(","),
    ].flatMap((entry) => {
      try {
        return entry.trim() ? [new URL(entry.trim()).origin] : [];
      } catch {
        return [];
      }
    });
    return url.protocol === "https:" && configuredOrigins.includes(url.origin);
  } catch {
    return false;
  }
}

// ─── Main Handler ───────────────────────────────────────────
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405, headers: corsHeaders });
  }

  try {
    // 1. Authenticate
    const authResult = await authenticateUser(req);
    if (authResult instanceof Response) return authResult;
    const { userId } = authResult;

    // 2. Parse request body
    const { return_url = "meetingflow://settings" } = await req.json();
    if (!isAllowedReturnUrl(return_url)) {
      return new Response(JSON.stringify({ error: "Invalid portal return URL" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // 3. Look up existing Stripe customer ID
    const supabase = createClient(supabaseUrl, supabaseServiceKey);
    const { data: existingSub, error } = await supabase
      .from("user_subscriptions")
      .select("stripe_customer_id")
      .eq("user_id", userId)
      .limit(1)
      .single();

    if (error || !existingSub?.stripe_customer_id) {
      return new Response(
        JSON.stringify({
          error: "No active subscription found. Please subscribe first.",
        }),
        {
          status: 404,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // 4. Create Stripe Customer Portal Session
    const portalSession = await stripePost(
      "/billing_portal/sessions",
      {
        customer: existingSub.stripe_customer_id,
        return_url: return_url,
      },
    );

    // 5. Return portal URL
    return new Response(JSON.stringify({ url: portalSession.url }), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err) {
    const errMsg = err instanceof Error ? err.message : String(err);
    console.error("Portal creation error:", errMsg);
    return new Response(
      JSON.stringify({
        error: "Portal creation failed",
      }),
      {
        status: isOutboundRequestTimeout(err) ? 504 : 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }
});
