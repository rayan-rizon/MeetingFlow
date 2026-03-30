import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { absoluteUrl, appConfig } from "@/lib/config";

export async function POST() {
  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();

  if (!user) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const {
    data: { session },
    error: sessionError
  } = await supabase.auth.getSession();

  if (sessionError || !session?.access_token) {
    return NextResponse.json({ error: "No active session" }, { status: 401 });
  }

  const response = await fetch(
    `${appConfig.supabaseUrl}/functions/v1/create-portal`,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        apikey: appConfig.supabaseAnonKey,
        Authorization: `Bearer ${session.access_token}`
      },
      body: JSON.stringify({
        return_url: absoluteUrl("/app/billing")
      })
    }
  );

  const payload = await response.json();
  if (!response.ok) {
    return NextResponse.json(
      { error: payload.error ?? "Portal launch failed" },
      { status: response.status }
    );
  }

  return NextResponse.json(payload);
}
