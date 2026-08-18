import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { absoluteUrl, appConfig } from "@/lib/config";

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
    currency?: "USD" | "BDT";
    promoCode?: string;
  };

  if ((!body.planId && !body.packId) || (body.planId && body.packId)) {
    return NextResponse.json({ error: "Choose one plan or credit pack." }, { status: 400 });
  }
  if (body.currency !== "USD" && body.currency !== "BDT") {
    return NextResponse.json({ error: "A supported currency is required." }, { status: 400 });
  }

  const {
    data: { session },
    error: sessionError
  } = await supabase.auth.getSession();

  if (sessionError || !session?.access_token) {
    return NextResponse.json({ error: "No active session" }, { status: 401 });
  }

  const response = await fetch(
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
        currency: body.currency,
        billing_interval: body.billingInterval ?? "monthly",
        promo_code: body.promoCode?.trim() || undefined,
        success_url: absoluteUrl("/dashboard/billing"),
        cancel_url: absoluteUrl("/dashboard/billing")
      })
    }
  );

  const payload = await response.json();
  if (!response.ok) {
    return NextResponse.json(
      { error: payload.error ?? "Checkout failed" },
      { status: response.status }
    );
  }

  return NextResponse.json(payload);
}
