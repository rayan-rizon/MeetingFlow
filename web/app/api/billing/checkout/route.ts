import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { absoluteUrl, appConfig } from "@/lib/config";
import { fetchWithDeadline, isFetchDeadlineError } from "@/lib/fetch-with-deadline";
import { guardBillingMutation } from "@/lib/cloudflare/security";

export async function POST(request: Request) {
  const invalidOrigin = await guardBillingMutation(request);
  if (invalidOrigin) return invalidOrigin;
  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();

  if (!user) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  const limited = await guardBillingMutation(request, user.id);
  if (limited) return limited;

  const body = (await request.json().catch(() => ({}))) as {
    planId?: string;
    packId?: string;
    billingInterval?: "monthly" | "annual";
    promoCode?: string;
  };
  const requestId = request.headers.get("idempotency-key") ?? crypto.randomUUID();

  if ((!body.planId && !body.packId) || (body.planId && body.packId)) {
    return NextResponse.json({ error: "Choose one plan or credit pack." }, { status: 400 });
  }

  // Every checkout is global USD; the edge function prices it. Nothing about
  // currency is read from the body (BDT pricing was retired 2026-09-27).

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
        Authorization: `Bearer ${session.access_token}`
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
