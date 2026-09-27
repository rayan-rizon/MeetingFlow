import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { absoluteUrl, appConfig } from "@/lib/config";
import { fetchWithDeadline, isFetchDeadlineError } from "@/lib/fetch-with-deadline";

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

  let response: Response;
  let payload: { error?: string } & Record<string, unknown>;
  try {
    response = await fetchWithDeadline(
      `${appConfig.supabaseUrl}/functions/v1/create-portal`,
      {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${session.access_token}`
      },
      body: JSON.stringify({
        return_url: absoluteUrl("/dashboard/billing?sync=portal")
      })
      },
    );
    payload = await response.json();
  } catch (error) {
    return NextResponse.json(
      { error: isFetchDeadlineError(error) ? "Billing portal timed out. Please try again." : "Billing portal is temporarily unavailable. Please try again." },
      { status: isFetchDeadlineError(error) ? 504 : 502 },
    );
  }

  if (!response.ok) {
    return NextResponse.json(
      { error: payload.error ?? "Portal launch failed" },
      { status: response.status }
    );
  }

  return NextResponse.json(payload);
}
