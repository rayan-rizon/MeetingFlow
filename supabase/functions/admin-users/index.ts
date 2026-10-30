import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { requireAdmin } from "../_shared/edge-auth.ts";
import { JSON_HEADERS, jsonResponder } from "../_shared/http.ts";

const siteUrl = (Deno.env.get("SITE_URL") || "").replace(/\/$/, "");

const json = jsonResponder(JSON_HEADERS);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: JSON_HEADERS });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const staff = await requireAdmin(req, json, "Admin access required");
  if (staff instanceof Response) return staff;
  const { user, admin } = staff;

  const body = await req.json().catch(() => null) as { action?: string; email?: string } | null;
  if (body?.action !== "invite") return json({ error: "Unsupported action" }, 400);

  const email = body.email?.trim().toLowerCase() ?? "";
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) {
    return json({ error: "Enter a valid email address" }, 400);
  }

  const options: { data: Record<string, string>; redirectTo?: string } = {
    data: { invited_by: user.id },
  };
  if (siteUrl) options.redirectTo = `${siteUrl}/auth/callback?next=/dashboard/setup`;

  const { data, error } = await admin.auth.admin.inviteUserByEmail(email, options);
  if (error) return json({ error: error.message }, error.status || 400);

  return json({ user_id: data.user?.id ?? null, email });
});
