import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import type { JsonResponder } from "./http.ts";

/** Who is asking. Every failure is the `Response` to send back. */

export interface SignedInUser {
  id: string;
  email: string;
}

export interface AuthMessages {
  missing: string;
  invalid: string;
}

const AUTH_MESSAGES: AuthMessages = { missing: "Missing authorization", invalid: "Invalid or expired token" };

/** The user behind the request's bearer token, checked with the service client. */
export async function bearerUser(
  req: Request,
  // deno-lint-ignore no-explicit-any
  db: any,
  json: JsonResponder,
  messages: AuthMessages = AUTH_MESSAGES,
): Promise<SignedInUser | Response> {
  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: messages.missing }, 401);
  const { data: { user }, error } = await db.auth.getUser(authorization.replace(/^Bearer\s+/i, ""));
  if (error || !user) return json({ error: messages.invalid }, 401);
  return { id: user.id, email: user.email || "" };
}

/**
 * A staff user, and the service client to act with. The role is read with the
 * service key so the answer cannot depend on the caller's own RLS view.
 */
export async function requireAdmin(
  req: Request,
  json: JsonResponder,
  deniedMessage: string,
  // deno-lint-ignore no-explicit-any
): Promise<{ user: { id: string }; admin: any } | Response> {
  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: "Unauthorized" }, 401);
  const caller = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authorization } },
  });
  const { data: { user }, error } = await caller.auth.getUser();
  if (error || !user) return json({ error: "Unauthorized" }, 401);
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: role, error: roleError } = await admin.from("user_roles").select("role").eq("user_id", user.id).maybeSingle();
  if (roleError || role?.role !== "admin") return json({ error: deniedMessage }, 403);
  return { user, admin };
}
