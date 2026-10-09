import { getCloudflareContext } from "@opennextjs/cloudflare";
import {
  digest,
  isSameOriginMutation,
  securityResponse,
  type SecurityBindings,
} from "./edge-policy";

export function securityEnv(): SecurityBindings {
  return getCloudflareContext().env;
}

export async function guardBillingMutation(request: Request, userId?: string) {
  if (!isSameOriginMutation(request)) return securityResponse("Request origin is not allowed.", 403);
  if (!userId) return null;
  try {
    const { success } = await securityEnv().BILLING_RATE_LIMITER.limit({ key: `billing:user:${userId}` });
    return success ? null : securityResponse("Too many billing requests. Please wait a minute and try again.", 429, 60);
  } catch {
    console.error("Cloudflare billing rate limiter unavailable");
    return securityResponse("Billing is temporarily unavailable. Please try again.", 503);
  }
}

export async function limitAuthEmail(env: SecurityBindings, email: string, action: string) {
  const { success } = await env.AUTH_EMAIL_RATE_LIMITER.limit({
    key: `${action}:${await digest(email.trim().toLowerCase())}`,
  });
  return success ? null : securityResponse("Too many attempts. Please wait a minute and try again.", 429, 60);
}

export async function readAuthBody(request: Request): Promise<Record<string, unknown> | null> {
  if (!request.headers.get("content-type")?.toLowerCase().startsWith("application/json")) return null;
  const reader = request.body?.getReader();
  if (!reader) return null;
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > 16_384) {
        await reader.cancel();
        return null;
      }
      chunks.push(value);
    }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
    const body: unknown = JSON.parse(new TextDecoder().decode(bytes));
    return body && typeof body === "object" && !Array.isArray(body) ? body as Record<string, unknown> : null;
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
}
