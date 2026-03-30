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
    billingInterval?: "monthly" | "annual";
  };

  if (!body.planId) {
    return NextResponse.json({ error: "planId is required" }, { status: 400 });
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
        apikey: appConfig.supabaseAnonKey,
        Authorization: `Bearer ${session.access_token}`
      },
      body: JSON.stringify({
        plan_id: body.planId,
        billing_interval: body.billingInterval ?? "monthly",
        success_url: absoluteUrl("/app/billing"),
        cancel_url: absoluteUrl("/app/billing")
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
