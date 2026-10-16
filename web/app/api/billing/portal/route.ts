import { billingErrorResponse } from "@/lib/billing-errors";
import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { absoluteUrl, appConfig } from "@/lib/config";
import { fetchWithDeadline, isFetchDeadlineError } from "@/lib/fetch-with-deadline";
import { guardBillingMutation } from "@/lib/cloudflare/security";

export async function POST(request: Request) {
  const invalidOrigin = await guardBillingMutation(request);
  if (invalidOrigin) return invalidOrigin;
  // `{ flow: "cancel" }` opens the cancellation page (with the win-back offer
  // when eligible); anything else opens the general billing portal.
  let flow: "cancel" | undefined;
  try {
    const body = (await request.json()) as { flow?: unknown };
    if (body?.flow === "cancel") flow = "cancel";
  } catch {
    // An empty body is the general portal.
  }

  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();

  if (!user) {
    return NextResponse.json({ error: "Your sign-in has expired. Sign in again to continue." }, { status: 401 });
  }
  const limited = await guardBillingMutation(request, user.id);
  if (limited) return limited;

  const {
    data: { session },
    error: sessionError
  } = await supabase.auth.getSession();

  if (sessionError || !session?.access_token) {
    return NextResponse.json({ error: "Your sign-in has expired. Sign in again to continue." }, { status: 401 });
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
        return_url: absoluteUrl("/dashboard/billing?sync=portal"),
        ...(flow ? { flow } : {})
      })
      },
    );
    payload = await response.json();
  } catch (error) {
    return billingErrorResponse("portal", isFetchDeadlineError(error) ? 504 : 502, error);
  }

  if (!response.ok) {
    return billingErrorResponse("portal", response.status, payload);
  }

  return NextResponse.json(payload);
}
