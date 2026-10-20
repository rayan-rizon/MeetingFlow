import { getCloudflareContext } from "@opennextjs/cloudflare";
import { NextResponse } from "next/server";
import { getReleases } from "@/lib/downloads";
import { downloadEvent } from "@/lib/software-downloads";
import { createAdminClient } from "@/lib/supabase/admin";
import { securityEnv } from "@/lib/cloudflare/security";
import { PRIVATE_CACHE_CONTROL, securityResponse } from "@/lib/cloudflare/edge-policy";

export const dynamic = "force-dynamic";

async function handoff(request: Request, context: { params: Promise<{ platform: string }> }) {
  const { platform } = await context.params;
  const release = getReleases().find(r => r.id === platform && r.status === "live");
  if (!release) return securityResponse("This download is not available yet.", 404);
  // The destination and version always come from our release catalogue.
  const response = NextResponse.redirect(new URL(release.href), 307);
  response.headers.set("Cache-Control", PRIVATE_CACHE_CONTROL);
  response.headers.set("X-Robots-Tag", "noindex, nofollow");
  const event = downloadEvent(request, release);
  if (!event) return response;
  let admin: ReturnType<typeof createAdminClient>;
  try { admin = createAdminClient(); }
  catch { console.warn("Software download tracking unavailable"); return response; }
  if (!admin) { console.warn("Software download tracking is not configured"); return response; }
  const record = async () => {
    try {
      const ip = request.headers.get("cf-connecting-ip");
      if (!ip || !(await securityEnv().AUTH_RATE_LIMITER.limit({ key: `software-download:${ip}` })).success) return;
      const { error } = await admin.from("software_downloads")
        .upsert(event.row, { onConflict: "event_id", ignoreDuplicates: true })
        .abortSignal(AbortSignal.timeout(1500));
      if (error) console.warn("Software download tracking failed", error.code);
    } catch { console.warn("Software download tracking unavailable"); }
  };
  // Keep the handoff immediate. Cloudflare completes the write after returning
  // the redirect, even when the browser leaves the website for the installer.
  try { getCloudflareContext().ctx.waitUntil(record()); }
  catch { console.warn("Software download tracking requires the Cloudflare runtime"); return response; }
  response.cookies.set(event.name, event.value, {
    httpOnly: true, secure: new URL(request.url).protocol === "https:", sameSite: "lax", path: "/api/download", maxAge: 1800,
  });
  // Analytics outages must never prevent the actual download.
  return response;
}
export const GET = handoff;
export const HEAD = handoff;
