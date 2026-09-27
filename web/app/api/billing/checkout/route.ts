import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { absoluteUrl, appConfig } from "@/lib/config";
import { fetchWithDeadline, isFetchDeadlineError } from "@/lib/fetch-with-deadline";
import { geoForwardHeaders, requestRegion } from "@/lib/region";

export async function POST(request: Request) {
  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();

  if (!user) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const body = (await request.json()) as {
    planId?: string;
    packId?: string;
    billingInterval?: "monthly" | "annual";
    promoCode?: string;
  };
  const requestId = request.headers.get("idempotency-key") ?? crypto.randomUUID();

  if ((!body.planId && !body.packId) || (body.planId && body.packId)) {
    return NextResponse.json({ error: "Choose one plan or credit pack." }, { status: 400 });
  }

  // Currency is deliberately NOT read from the request body. It used to be, and
  // the body is whatever the browser sends: posting `currency: "BDT"` bought
  // Starter for ৳499 instead of $9.99, and both Stripe prices are live. It is
  // resolved here from the platform's geo-IP header instead, and the country
  // that produced it is forwarded to the edge function so that function can
  // reach the same conclusion without trusting its own caller either.
  const { country } = await requestRegion();

  const {
    data: { session },
    error: sessionError
  } = await supabase.auth.getSession();

  if (sessionError || !session?.access_token) {
    return NextResponse.json({ error: "No active session" }, { status: 401 });
  }

  let response: Response;
  let payload: { error?: string } & Record<string, unknown>;
  try {
    response = await fetchWithDeadline(
      `${appConfig.supabaseUrl}/functions/v1/create-checkout`,
      {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${session.access_token}`,
        ...geoForwardHeaders(country)
      },
      body: JSON.stringify({
        plan_id: body.planId,
        pack_id: body.packId,
        billing_interval: body.billingInterval ?? "monthly",
        promo_code: body.promoCode?.trim() || undefined,
        request_id: requestId,
        success_url: absoluteUrl("/dashboard/billing?sync=checkout"),
        cancel_url: absoluteUrl("/dashboard/billing")
      })
      },
    );
    payload = await response.json();
  } catch (error) {
    return NextResponse.json(
      { error: isFetchDeadlineError(error) ? "Checkout timed out. Please try again." : "Checkout is temporarily unavailable. Please try again." },
      { status: isFetchDeadlineError(error) ? 504 : 502 },
    );
  }

  if (!response.ok) {
    return NextResponse.json(
      { error: payload.error ?? "Checkout failed" },
      { status: response.status }
    );
  }

  return NextResponse.json(payload);
}
