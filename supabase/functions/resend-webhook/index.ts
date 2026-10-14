import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Webhook } from "npm:svix@1.76.1";
import { isOwnEmail } from "./ownership.ts";
Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  const secret = Deno.env.get("RESEND_WEBHOOK_SECRET");
  if (!secret) {
    return new Response("Webhook configuration unavailable", { status: 503 });
  }
  const id = req.headers.get("svix-id"),
    timestamp = req.headers.get("svix-timestamp"),
    signature = req.headers.get("svix-signature");
  if (!id || !timestamp || !signature) {
    return new Response("Missing signature", { status: 400 });
  }
  let event;
  try {
    event = new Webhook(secret).verify(await req.text(), {
      "svix-id": id,
      "svix-timestamp": timestamp,
      "svix-signature": signature,
    }) as {
      type: string;
      created_at: string;
      data: { email_id: string; from?: string; to: string[] };
    };
  } catch {
    return new Response("Invalid signature", { status: 400 });
  }
  if (
    !event.type.startsWith("email.") ||
    typeof event.data?.email_id !== "string" ||
    !Number.isFinite(Date.parse(event.created_at))
  ) return new Response("Invalid event", { status: 400 });
  // Not our mail: acknowledge so Resend does not retry, but store nothing.
  if (!isOwnEmail(event.data.from)) return new Response("OK", { status: 200 });
  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );
  const { error } = await db.rpc("record_lifecycle_delivery", {
    p_event_id: id,
    p_email_id: event.data.email_id,
    p_type: event.type,
    p_at: event.created_at,
    p_recipients: [],
  });
  return new Response(error ? "Event processing failed" : "OK", {
    status: error ? 500 : 200,
  });
});
